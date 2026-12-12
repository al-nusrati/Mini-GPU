# Mini GPU on the ALINX AX7Z020 — Vivado + Vitis guide (GUI)

Board: **ALINX AX7Z020** (core board AC7Z020, chip **XC7Z020-2CLG400I**).
Result: the ARM measures the GPU and prints numbers on the serial terminal, then
the monitor shows a turning teapot and the room over **HDMI** (640×480 @ 60 Hz).

```
ARM (main.c) --AXI-Lite--> gpu_axil.v --> gpu_core (rasterizer, depth_unit)
                                    \--> hdmi_out --> tmds_phy --> HDMI port
Clocking Wizard (from FCLK_CLK0): 100 MHz GPU+AXI, 25 MHz pixel, 125 MHz serial
```

Board facts used below (ALINX AX7Z020 / AC7Z020 user manuals):

| Item | Value |
|---|---|
| HDMI | straight to BANK34 (3.3 V): CLK U13/V13, D0 W14/Y14, D1 Y18/Y19, D2 Y16/Y17 |
| DDR3 | 2 × Micron MT41K256M16 (512 MB each), 32-bit bus, 533 MHz |
| PS clock | 33.333 MHz |
| USB-UART | PS UART1 on MIO 48 (TX) / 49 (RX) |

---

## A. Vivado project

1. **Create Project** → name `mini_gpu_zynq`, location `D:\Projects\Mini GPU` → RTL Project, *Do not specify sources at this time*.
2. **Part**: `xc7z020clg400-2`.
3. **Add Sources → design sources → Add Files** (from `lite`), and **untick "Copy sources into project"**:
   `rtl\sdp_ram.sv, rasterizer.sv, depth_unit.sv, gpu_core.sv, hdmi_out.sv, tmds_encoder.sv, tmds_phy.sv` and `zynq\gpu_axil.v`.
4. **Add Sources → constraints**: `constraints\ax7z020.xdc` (untick copy).
5. Set the number of lanes in `rtl\gpu_core.sv`: `parameter int LANES = 8` (all of 1/2/4/8 meet 100 MHz on this chip).

## B. Block design

6. **IP Integrator → Create Block Design** → name `system`.
7. **Add IP → ZYNQ7 Processing System**, double-click it:
   - *PS-PL Configuration → AXI Non Secure Enablement → GP Master AXI Interface*: **M AXI GP0** ✔
   - *Peripheral I/O Pins*: tick **UART 1** → **MIO 48 .. 49**. Untick everything else (Ethernet, USB, SD, QSPI, I2C...).
     Bank 0 I/O voltage **LVCMOS 3.3V**, Bank 1 **LVCMOS 1.8V**.
   - *Clock Configuration*: Input Frequency **33.333333** MHz, CPU **666.666** MHz, PL Fabric Clocks **FCLK_CLK0 = 100** MHz.
   - *DDR Configuration*: Memory Type **DDR 3**, Memory Part **MT41K256M16 RE-125**, Effective DRAM Bus Width **32 Bit**, DDR frequency **533.333333** MHz.
   - OK. Click the green **Run Block Automation** banner → untick *Apply Board Preset* → OK (makes `DDR` and `FIXED_IO` external).
8. **Add IP → Clocking Wizard** (`clk_wiz_0`), double-click:
   - *Clocking Options*: input frequency **100** MHz, source **Global buffer**.
   - *Output Clocks*: clk_out1 **100**, clk_out2 **25**, clk_out3 **125** MHz. Reset Type **Active Low**. Keep *locked*.
   - Wire: `clk_in1` ← `FCLK_CLK0`, `resetn` ← `FCLK_RESET0_N`.
9. Right-click the canvas → **Add Module** → `gpu_axil`. Wire `pix_clk` ← `clk_out2`, `ser_clk` ← `clk_out3`.
10. Click **Run Connection Automation** → tick `gpu_axil_0/s_axi` → *Clock source for Master and Slave interfaces*: **/clk_wiz_0/clk_out1** → OK.
    It adds an AXI interconnect and a *Processor System Reset*, and clocks `M_AXI_GP0_ACLK` from clk_out1.
    Then wire `clk_wiz_0/locked` → `proc_sys_reset/dcm_locked`.
11. HDMI pins: right-click each of `hdmi_clk_p`, `hdmi_clk_n`, `hdmi_d_p`, `hdmi_d_n` on `gpu_axil_0` → **Make External**.
    Click each new port and rename it (External Port Properties → Name) to exactly **`hdmi_clk_p`, `hdmi_clk_n`, `hdmi_d_p`, `hdmi_d_n`** (remove the `_0`), so `ax7z020.xdc` matches.
12. **Address Editor** tab: `gpu_axil_0 / s_axi` should be at **0x43C0_0000** (if unassigned: right-click → Assign).
13. **Validate Design** (F6) → no errors.
14. *Sources* → right-click `system.bd` → **Create HDL Wrapper** → *Let Vivado manage*.
15. **Generate Bitstream**. When done: *Open Implemented Design* → *Report Timing Summary*: WNS must be ≥ 0.
16. **File → Export → Export Hardware** → *Include bitstream* → save `mini_gpu.xsa`.

## C. Vitis (2024.1 unified IDE)

17. Open Vitis, workspace `D:\Projects\Mini GPU\vitis_ws`.
18. **File → New Component → Platform**: name `gpu_platform`, hardware design = `mini_gpu.xsa`, OS **standalone**, processor **ps7_cortexa9_0** → Finish → **Build** the platform.
19. **File → New Component → Application**: name `gpu_app`, platform `gpu_platform`, domain standalone → Finish.
20. In `gpu_app/src`: delete any example `.c` file, then add `lite\zynq\main.c`, `scene_teapot.h`, `scene_room.h`, `anim_teapot.h`.
21. **Build** `gpu_app`.

## D. Run on the board

22. Boot-mode switch → **JTAG**. Connect the JTAG cable, the **USB-UART** cable and the **HDMI monitor**, then power on.
23. Serial terminal on the USB-UART COM port, **115200** baud (Vitis *Serial Monitor*, or PuTTY / Tera Term).
24. Vitis → `gpu_app` → **Run** (it programs the FPGA, runs ps7_init, loads the program).
25. Terminal shows, per scene: `cycles`, `crc32`, `arm_crc32`, `fpga_draw_us`, `arm_sw_us`, `speedup`, `upload_us`, `readback_us`.
    Then `DEMO:` and the monitor shows the turning teapot, then the room, in a loop, with a `frames/s` line each loop.
26. Copy the terminal text into `lite\results\zynq_log.txt` and run:
    ```
    python pc\zynq_log.py results\zynq_log.txt
    ```
    `RESULT: PASS` = picture bit-exact with the golden model, cycles = predicted. Table → `results\zynq_results.csv`.

## E. If something goes wrong

| Symptom | Fix |
|---|---|
| `ID = 00000000` / `GPU not found` | Bitstream not programmed, or the address differs: check the Address Editor / `xparameters.h` and set `GPU_BASE` in main.c |
| Hangs after the ID line | AXI clock/reset: `M_AXI_GP0_ACLK` and `s_axi_aclk` must both be clk_out1; `locked` → `dcm_locked` |
| Error during ps7_init / program won't load | DDR settings in step 7 (part, 32-bit, 533 MHz) |
| `crc32` ≠ golden but `arm_crc32` = golden | GPU issue: send the log |
| No picture | port names in step 11; try another monitor/cable; the monitor must accept 640×480 |
| `DROPPED BYTES!` in the demo line | tell me: the fast upload needs a ready check |
| Timing fails (WNS < 0) | set `LANES = 4` and rebuild |

## F. Files

| File | Role |
|---|---|
| `zynq/gpu_axil.v` | top for the block design: AXI-Lite registers + GPU + HDMI |
| `rtl/hdmi_out.sv` | 640×480 timing, reads the colour buffer (2×2 per pixel), TMDS encoding |
| `rtl/tmds_encoder.sv` | DVI 8b/10b encoder |
| `rtl/tmds_phy.sv` | OSERDESE2 10:1 serialisers + OBUFDS (TMDS_33) |
| `constraints/ax7z020.xdc` | HDMI pins |
| `zynq/main.c` | measurements + HDMI demo loop |
| `zynq/scene_teapot.h`, `scene_room.h` | scenes (`pc/make_scene.py`) |
| `zynq/anim_teapot.h` | 24 angles of the teapot (`pc/make_anim.py`) |
| `pc/zynq_log.py` | checks the terminal log against the golden model |
| `sim/tb_hdmi.sv` + `pc/check_hdmi.py` | simulation: decodes a full HDMI frame and compares it with the golden image |
