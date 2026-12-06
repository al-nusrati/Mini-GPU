# Phase B: N parallel pixel lanes

The rasterizer now tests LANES pixels per clock (1, 2, 4 or 8).
Change ONE line to pick N: `rtl/gpu_core.sv`

    parameter int LANES    = 1             // <<< 1, 2, 4 or 8

Everything else (basys3_top, testbenches, Zynq wrapper) follows it.

## How it works
- The box is walked in groups of N pixels whose x starts at a multiple of N.
- Lane i always writes memory bank i (bank = x mod N), so lanes never collide.
- Depth and color memories are split into N banks (depth_unit.sv).
- Cycles per drawn triangle: 6 + box_height * ((maxx >> log2 N) - (minx >> log2 N) + 1)
- The image is identical for every N; only the cycle count changes.
- PING's 4th byte is now 0x2N (version 2, N lanes); run_board.py reads N from it.

## Verified here (Verilator)
N = 1, 2, 4, 8 x 5 scenes x 3 testbenches (core, Basys3 + UART, Zynq AXI): 60 / 60 PASS,
0 pixels different, cycle model error 0.

| Scene | N=1 | N=2 | N=4 | N=8 | Speedup N=8 |
|---|---|---|---|---|---|
| cube | 14,959 | 7,614 | 3,978 | 2,176 | 6.9x |
| sphere | 19,027 | 11,739 | 8,146 | 6,232 | 3.1x |
| random | 59,501 | 33,920 | 20,934 | 14,707 | 4.0x |
| grid | 42,329 | 22,329 | 12,329 | 7,329 | 5.8x |
| overlap | 30,789 | 15,524 | 7,894 | 4,026 | 7.6x |

## Steps (Windows)
1. Rebuild the golden model: `golden\build.bat`, then run it on the 5 scenes.
2. Vivado: set LANES, Relaunch Simulation (cube), then
   `python pc\compare.py cube results\cube_sim.hex --tag sim_L4 --lanes 4`
3. Generate Bitstream -> WNS >= 0 -> Program Device.
4. `python pc\run_board.py cube --port COM3` (prints the compare command to run next).
5. Repeat for N = 1, 2, 4 on Basys3; then `python pc\make_report.py`.
