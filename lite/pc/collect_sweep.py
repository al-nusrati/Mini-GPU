#!/usr/bin/env python3
"""
==============================================================================
 File    : pc/collect_sweep.py
 Purpose : Reads results/sweep_L<N>/{util,timing,power}.rpt written by
           vivado/lane_sweep.tcl and makes one table for the paper:
             results/lane_sweep.csv  (+ printed)
 Usage   : python pc/collect_sweep.py            (Basys3 sweep: results/sweep_L<N>)
           python pc/collect_sweep.py zynq       (Zynq sweep:   results/zsweep_L<N>)
==============================================================================
"""
import csv
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from collect_vivado import util, wns, power   # noqa: E402

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


def main():
    zynq = len(sys.argv) > 1 and sys.argv[1].lower().startswith("z")
    pre, csvname = ("zsweep_L", "zynq_lane_sweep.csv") if zynq else ("sweep_L", "lane_sweep.csv")
    rows = []
    for n in (1, 2, 4, 8):
        d = os.path.join(ROOT, "results", f"{pre}{n}")
        if not os.path.exists(os.path.join(d, "util.rpt")):
            print(f"(no reports for LANES={n})")
            continue
        u = util(os.path.join(d, "util.rpt"))
        w = wns(os.path.join(d, "timing.rpt"))
        p = power(os.path.join(d, "power.rpt"))
        row = {"lanes": n, "WNS_ns": w,
               "Fmax_MHz": round(1000 / (10 - w), 1) if w is not None else None,
               "timing_met": (w is not None and w >= 0)}
        for k in ("LUT", "FF", "BRAM36", "DSP"):
            used, avail = u.get(k, (None, None))
            row[k] = used
            row[k + "_pct"] = round(100 * used / avail, 2) if used is not None and avail else None
        row["power_total_W"] = p.get("Total On-Chip Power")
        row["power_dynamic_W"] = p.get("Dynamic")
        rows.append(row)
    if not rows:
        sys.exit("run vivado/zynq_lane_sweep.tcl (or lane_sweep.tcl) first")
    out = os.path.join(ROOT, "results", csvname)
    with open(out, "w", newline="") as f:
        w = csv.DictWriter(f, fieldnames=list(rows[0].keys()))
        w.writeheader()
        w.writerows(rows)
    print(f"{'N':>2} {'WNS ns':>7} {'Fmax':>6} {'LUT':>6} {'FF':>6} {'BRAM':>5} {'DSP':>4} {'Power W':>8}")
    for r in rows:
        print(f"{r['lanes']:>2} {r['WNS_ns']:>7} {r['Fmax_MHz']:>6} {r['LUT']:>6.0f} {r['FF']:>6.0f} "
              f"{r['BRAM36']:>5} {r['DSP']:>4.0f} {r['power_total_W']:>8}  {'met' if r['timing_met'] else 'FAILED'}")
    print("wrote", out)


if __name__ == "__main__":
    main()
