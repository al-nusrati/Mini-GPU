cd [file normalize [file join [file dirname [info script]] ..]]
set part xc7a35tcpg236-1
foreach N {1 2 4 8} {
    puts "===================== LANES = $N ====================="
    set tmp results/sweep_L$N
    file delete -force $tmp
    file mkdir $tmp
    foreach f [glob rtl/*.sv] { file copy -force $f $tmp }
    set g $tmp/gpu_core.sv
    set fp [open $g r]; set txt [read $fp]; close $fp
    if {![regsub {parameter int LANES\s*=\s*[0-9]+} $txt "parameter int LANES    = $N" txt]} {
        error "could not find the LANES line in gpu_core.sv"
    }
    set fp [open $g w]; puts -nonewline $fp $txt; close $fp
    close_project -quiet
    create_project -in_memory -part $part
    read_verilog -sv [glob $tmp/*.sv]
    read_xdc constraints/basys3.xdc
    synth_design -top basys3_top -part $part
    opt_design
    place_design
    route_design
    report_utilization    -file $tmp/util.rpt
    report_timing_summary -file $tmp/timing.rpt
    report_power          -file $tmp/power.rpt
    write_bitstream -force $tmp/basys3_top.bit
    puts "DONE LANES = $N -> $tmp"
}
puts "ALL DONE"
