# =============================================================================
#  vivado/zynq_lane_sweep.tcl  -  gpu_core on the Zynq-7020 (ALINX AX7020),
#  320x240, for LANES = 1, 2, 4, 8. Out of context (no board pins needed),
#  100 MHz. rtl/ is NOT changed: each N gets a copy in results/zsweep_L<N>/.
#
#  Run from lite/ (Vivado GUI closed):
#    & "D:\Xillinx\Vivado\2024.1\bin\vivado.bat" -mode batch -source vivado\zynq_lane_sweep.tcl
#  Then:  python pc\collect_sweep.py zynq
#  Paths are relative on purpose: the folder "Mini GPU" has a space.
# =============================================================================
cd [file normalize [file join [file dirname [info script]] ..]]
set part xc7z020clg400-2

foreach N {1 2 4 8} {
    puts "===================== ZYNQ LANES = $N ====================="
    set tmp results/zsweep_L$N
    file delete -force $tmp
    file mkdir $tmp
    foreach f {sdp_ram.sv rasterizer.sv depth_unit.sv gpu_core.sv} { file copy -force rtl/$f $tmp }
    set g $tmp/gpu_core.sv
    set fp [open $g r]; set txt [read $fp]; close $fp
    if {![regsub {parameter int LANES\s*=\s*[0-9]+} $txt "parameter int LANES    = $N" txt]} {
        error "could not find the LANES line in gpu_core.sv"
    }
    set fp [open $g w]; puts -nonewline $fp $txt; close $fp

    close_project -quiet
    create_project -in_memory -part $part
    read_verilog -sv [list $tmp/sdp_ram.sv $tmp/rasterizer.sv $tmp/depth_unit.sv $tmp/gpu_core.sv]
    read_xdc -mode out_of_context constraints/core_ooc.xdc
    synth_design -top gpu_core -part $part -mode out_of_context
    opt_design
    place_design
    route_design
    report_utilization    -file $tmp/util.rpt
    report_timing_summary -file $tmp/timing.rpt
    report_power          -file $tmp/power.rpt
    puts "DONE ZYNQ LANES = $N -> $tmp"
}
puts "ALL DONE - now run: python pc\\collect_sweep.py zynq"
