# Isolated experiments. No PYNQ pins or full-classifier throughput claims.
set root [file normalize [file join [file dirname [info script]] ..]]
set mode [lindex $argv 0]
set out [file join $root build probe-$mode]
file mkdir $out
cd $out
switch -- $mode {
    dual {
        set top dot4_dual_dsp
        set inputs {reset in_valid x* wa* wb*}
    }
    soc {
        set top edgeai_soc
        set inputs {reset window_push window_features*}
        foreach f {soc_prog.hex soc_data.hex} {
            set file [file join $root build soc_c $f]
            if {![file exists $file]} {error "Run make firmware first"}
            file copy -force $file .
        }
        read_verilog -sv [file join $root fpga edgeai_soc.sv]
    }
    default {error "Expected dual or soc"}
}
set_param general.maxThreads 2
read_verilog -sv [glob [file join $root rtl *.sv]]
synth_design -top $top -part xc7z020clg400-1 -mode out_of_context
create_clock -name cpu -period 10.000 [get_ports clk]
set_input_delay 2 -clock cpu [get_ports $inputs]
set_output_delay 2 -clock cpu [all_outputs]
opt_design
place_design
phys_opt_design
route_design
set initial_slack [get_property SLACK [get_timing_paths -delay_type max]]
if {$initial_slack ne "" && $initial_slack < 0} {
    # Preserve an independently inspectable pre-optimization route. Reopening
    # the checkpoint also reproduces the isolated post-route timing experiment.
    puts "PRE_PHYS config=$mode WNS=$initial_slack"
    write_checkpoint -force pre_phys.dcp
    close_design
    open_checkpoint pre_phys.dcp
    phys_opt_design -directive AggressiveExplore
}
report_route_status -file route.rpt
report_utilization -file utilization.rpt
report_timing_summary -delay_type min_max -report_unconstrained -file timing.rpt
report_drc -file drc.rpt
write_checkpoint -force routed.dcp
set wns [get_property SLACK [get_timing_paths -delay_type max]]
set whs [get_property SLACK [get_timing_paths -delay_type min]]
set dsps [llength [get_cells -hierarchical -quiet -filter {REF_NAME == DSP48E1}]]
puts "PROBE config=$mode WNS=$wns WHS=$whs DSP48E1=$dsps"
if {$wns eq "" || $whs eq ""} {error "Missing timing paths"}
if {$dsps != 4} {error "Expected four DSP48E1s, got $dsps"}
if {$wns < 0 || $whs < 0} {
    create_clock -name cpu -period 20.000 [get_ports clk]
    set_input_delay 2 -clock cpu [get_ports $inputs]
    set_output_delay 2 -clock cpu [all_outputs]
    report_timing_summary -delay_type min_max -report_unconstrained -file timing_50.rpt
    error "Target missed at 100 MHz. See timing_50.rpt for fallback analysis."
}
