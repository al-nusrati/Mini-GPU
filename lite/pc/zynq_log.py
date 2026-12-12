#!/usr/bin/env python3
"""
==============================================================================
 File    : pc/zynq_log.py
 Purpose : Checks the serial-terminal log of zynq/main.c against the golden
           model and makes the results table for the paper.
             - FPGA picture CRC   == golden CRC      (bit-exact)
             - ARM software CRC   == golden CRC
             - FPGA cycles        == predicted cycles for this many lanes
 Usage   : save the terminal text (from "=== Mini GPU" to the first
           "teapot: ... frames/s" line) as log.txt, then
             python pc/zynq_log.py log.txt
 Output  : results/zynq_results.csv  (+ printed table)
==============================================================================
"""
import csv
import json
import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


def main():
    if len(sys.argv) < 2:
        sys.exit(__doc__)
    text = open(sys.argv[1], errors="ignore").read()
    m = re.search(r"lanes\s*=\s*(\d+)", text)
    lanes = int(m.group(1)) if m else None
    fps = re.search(r"teapot:\s*([\d.]+)\s*frames/s", text)

    rows, all_ok = [], True
    for name, body in re.findall(r"SCENE (\w+)\s*(.*?)\bEND\b", text, re.S):
        kv = dict(re.findall(r"(\w+)\s*=\s*([0-9a-fA-F.]+)", body))
        gold_path = os.path.join(ROOT, "results", f"{name}_golden.json")
        if not os.path.exists(gold_path):
            print(f"{name}: no {gold_path} (run golden first)"); all_ok = False; continue
        g = json.load(open(gold_path))
        pred = g.get("predicted_cycles_by_lanes", {}).get(str(lanes), g["predicted_cycles"])
        cyc = int(kv["cycles"])
        ok_img = kv["crc32"].lower() == g["crc32"].lower()
        ok_arm = kv["arm_crc32"].lower() == g["crc32"].lower()
        ok_cnt = (int(kv["tested"]), int(kv["inside"]), int(kv["written"])) == (g["tested"], g["inside"], g["written"])
        ok_cyc = cyc == pred
        ok = ok_img and ok_arm and ok_cnt and ok_cyc
        all_ok &= ok
        rows.append({
            "scene": name, "lanes": lanes, "triangles": int(kv["triangles"]),
            "fpga_cycles": cyc, "predicted_cycles": pred, "cycle_error": cyc - pred,
            "fpga_draw_us": float(kv["fpga_draw_us"]), "arm_sw_us": float(kv["arm_sw_us"]),
            "speedup_vs_arm": float(kv["speedup"]),
            "upload_us": float(kv["upload_us"]), "readback_us": float(kv["readback_us"]),
            "draw_roundtrip_us": float(kv["draw_roundtrip_us"]),
            "crc_fpga": kv["crc32"], "crc_golden": g["crc32"], "pass": ok,
        })
        print(f"{name:8s} N={lanes}  image {'OK ' if ok_img else 'BAD'}  arm {'OK ' if ok_arm else 'BAD'}  "
              f"counters {'OK ' if ok_cnt else 'BAD'}  cycles {cyc} vs {pred} {'OK' if ok_cyc else 'BAD'}  | "
              f"FPGA {float(kv['fpga_draw_us']):.1f} us  ARM {float(kv['arm_sw_us']):.1f} us  "
              f"x{float(kv['speedup']):.2f}  upload {float(kv['upload_us']):.0f} us  "
              f"readback {float(kv['readback_us']):.0f} us")
    if not rows:
        sys.exit("no 'SCENE ... END' blocks found in the log")
    if fps:
        print(f"demo     turning teapot: {fps.group(1)} frames/s (upload + draw over AXI)")
    out = os.path.join(ROOT, "results", "zynq_results.csv")
    with open(out, "w", newline="") as f:
        w = csv.DictWriter(f, fieldnames=list(rows[0].keys()))
        w.writeheader()
        w.writerows(rows)
    print("wrote", out)
    print("RESULT:", "PASS" if all_ok else "FAIL")
    return 0 if all_ok else 1


if __name__ == "__main__":
    sys.exit(main())
