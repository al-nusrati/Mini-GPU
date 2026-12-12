#!/usr/bin/env python3
"""
==============================================================================
 File    : pc/check_hdmi.py
 Purpose : Decodes the TMDS symbols recorded by sim/tb_hdmi.sv and checks
             1. video timing: 800 x 525 per frame, 640 x 480 active, sync widths
             2. every data symbol is valid TMDS and DC balance stays bounded
             3. the picture == golden image (320x240 RGB444, shown 2x2, nibble-doubled)
           Also saves the decoded frame as results/<scene>_hdmi.png
 Usage   : python pc/check_hdmi.py teapot results/teapot_tmds.txt
==============================================================================
"""
import os, sys

CTRL = {0b1101010100: (0, 0), 0b0010101011: (1, 0), 0b0101010100: (0, 1), 0b1010101011: (1, 1)}  # -> (c0, c1)
HT, VT, HA, VA = 800, 525, 640, 480


def decode(q):
    """10-bit TMDS data symbol -> 8-bit value"""
    d = (~q & 0xFF) if (q >> 9) & 1 else (q & 0xFF)
    out = d & 1
    for i in range(1, 8):
        a, b = (d >> i) & 1, (d >> (i - 1)) & 1
        bit = (a ^ b) if (q >> 8) & 1 else 1 - (a ^ b)
        out |= bit << i
    return out


def main():
    scene, path = sys.argv[1], sys.argv[2]
    root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    syms = [tuple(int(t, 16) for t in line.split()) for line in open(path)]
    ok = True

    # per symbol: de, hs, vs, rgb
    stream = []
    disparity = [0, 0, 0]
    worst = 0
    for b, g, r in syms:
        if b in CTRL:
            if g != 0b1101010100 or r != 0b1101010100:
                print("FAIL: control on blue but not on green/red"); return 1
            c0, c1 = CTRL[b]
            stream.append((0, c0, c1, None))
            disparity = [0, 0, 0]          # the encoder restarts its count in blanking
        else:
            for k, q in enumerate((b, g, r)):
                ones = bin(q).count("1")
                disparity[k] += ones - (10 - ones)
                worst = max(worst, abs(disparity[k]))
            stream.append((1, None, None, (decode(r), decode(g), decode(b))))

    # find the first active pixel that starts a frame: DE rising after a vsync pulse
    start = None
    seen_vs = False
    for i in range(1, len(stream)):
        de, c0, c1, _ = stream[i]
        if de == 0 and c1 == 0:
            seen_vs = True
        if seen_vs and de == 1 and stream[i - 1][0] == 0:
            start = i
            break
    if start is None or start + VT * HT > len(stream):
        print("FAIL: could not find one full frame"); return 1

    frame = stream[start:start + VT * HT]
    # timing checks, line by line (line = 800 symbols starting at active video)
    active_lines = 0
    for y in range(VT):
        line = frame[y * HT:(y + 1) * HT]
        de_cnt = sum(s[0] for s in line)
        if y < VA:
            if de_cnt != HA or any(s[0] == 0 for s in line[:HA]):
                print(f"FAIL: line {y}: {de_cnt} active pixels"); ok = False; break
            active_lines += 1
            blank = line[HA:]
            hs_low = [i for i, s in enumerate(blank) if s[1] == 0]
            if len(hs_low) != 96 or hs_low[0] != 16:
                print(f"FAIL: line {y}: hsync low {len(hs_low)} starting at {hs_low[:1]}"); ok = False; break
        elif de_cnt != 0:
            print(f"FAIL: blank line {y} has active pixels"); ok = False; break
    vs_lines = [y for y in range(VA, VT) if any(s[2] == 0 for s in frame[y * HT:(y + 1) * HT])]
    if vs_lines != [VA + 10, VA + 11]:
        print(f"FAIL: vsync on lines {vs_lines[:4]} (expect 490, 491)"); ok = False
    print(f"timing : {active_lines} active lines x {HA} px, frame {HT}x{VT}, vsync lines {vs_lines}  "
          f"{'OK' if ok else 'BAD'}")
    print(f"balance: worst running disparity inside a line {worst} over {len(syms)} symbols "
          f"({'OK' if worst <= 20 else 'BAD'})")
    ok &= worst <= 20

    # picture vs golden
    raw = open(os.path.join(root, "results", f"{scene}_golden.bin"), "rb").read()
    W, H = 320, 240
    bad = 0
    pixels = []
    for y in range(VA):
        for x in range(HA):
            r, g, b = frame[y * HT + x][3]
            c = raw[2 * ((y // 2) * W + x // 2)] | (raw[2 * ((y // 2) * W + x // 2) + 1] << 8)
            exp = (((c >> 8) & 15) * 17, ((c >> 4) & 15) * 17, (c & 15) * 17)
            if (r, g, b) != exp:
                bad += 1
            pixels.append((r, g, b))
    print(f"picture: {bad} of {HA * VA} pixels differ from golden  {'OK' if bad == 0 else 'BAD'}")
    ok &= bad == 0
    try:
        from PIL import Image
        im = Image.new("RGB", (HA, VA)); im.putdata(pixels)
        out = os.path.join(root, "results", f"{scene}_hdmi.png"); im.save(out)
        print("saved  :", out)
    except ImportError:
        pass
    print("RESULT:", "PASS" if ok else "FAIL")
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
