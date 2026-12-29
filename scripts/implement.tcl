set root [file normalize [file join [file dirname [info script]] ..]]
set config [lindex $argv 0]
if {$config eq ""} {set config baseline}
set options {}
set top rv32_core
set expected_dsp 0
switch -- $config {
    scalar - mul8 - dot2 - dot4 - dot4acc {
        set out [file join $root build impl-$config]
        set top rv32_pipe5
        set expected_dsp [dict get {scalar 0 mul8 1 dot2 2 dot4 4 dot4acc 4} $config]
        set options [list -generic OVERLAP_DOT4=1 -generic DOT_LANES=$expected_dsp -generic DOT_ACC=[expr {$config eq "dot4acc"}]]
    }
    baseline {set out [file join $root build impl]}
    lut - dsp - perf {
        set out [file join $root build impl-$config]
        set dsp [expr {$config ne "lut"}]
        set expected_dsp [expr {4 * $dsp}]
        set options [list -generic PIPELINED_DOT4=1 -generic USE_DSP=$dsp]
        if {$config eq "perf"} {lappend options -generic PERF_COUNTERS=1}
    }
    pipe5 - overlap {
        set out [file join $root build impl-$config]
        set top rv32_pipe5
        set expected_dsp 4
        if {$config eq "overlap"} {set options [list -generic OVERLAP_DOT4=1]}
    }
    default {error "Expected baseline, lut, dsp, perf, pipe5 or overlap"}
}
file mkdir $out
set_param general.maxThreads 2
read_verilog -sv [glob [file join $root rtl *.sv]]
synth_design -top $top -part xc7z020clg400-1 -mode out_of_context {*}$options
create_clock -name cpu -period 10.000 [get_ports clk]
set_input_delay 2 -clock cpu [get_ports {reset i_ready i_data* d_ready d_rdata*}]
set_output_delay 2 -clock cpu [all_outputs]
report_utilization -file [file join $out synth.rpt]
opt_design
place_design
if {$config eq "lut"} {phys_opt_design -directive AggressiveExplore}
route_design
if {$config eq "lut" && [get_property SLACK [get_timing_paths -delay_type max]] < 0} {
    phys_opt_design -directive AggressiveExplore
}
report_route_status -file [file join $out route.rpt]
report_utilization -file [file join $out utilization.rpt]
report_timing_summary -delay_type min_max -report_unconstrained -file [file join $out timing.rpt]
report_drc -file [file join $out drc.rpt]
set wns [get_property SLACK [get_timing_paths -delay_type max]]
set whs [get_property SLACK [get_timing_paths -delay_type min]]
set dsps [llength [get_cells -hierarchical -quiet -filter {REF_NAME == DSP48E1}]]
puts "POST_ROUTE config=$config WNS=$wns WHS=$whs DSP48E1=$dsps"
report_timing -max_paths 10 -file [file join $out paths.rpt]
# Re-analyze the same placement at the fallback frequency, retaining I/O budgets.
create_clock -name cpu -period 20.000 [get_ports clk]
set_input_delay 2 -clock cpu [get_ports {reset i_ready i_data* d_ready d_rdata*}]
set_output_delay 2 -clock cpu [all_outputs]
report_timing_summary -delay_type min_max -report_unconstrained -file [file join $out timing_50.rpt]
set setup [get_property SLACK [get_timing_paths -delay_type max]]
set hold [get_property SLACK [get_timing_paths -delay_type min]]
puts "FALLBACK_50 WNS=$setup WHS=$hold"
if {$setup < 0 || $hold < 0} {error "50 MHz timing failed"}
if {$dsps != $expected_dsp} {error "Expected $expected_dsp DSP48E1 cells, found $dsps"}
if {$config ne "baseline" && ($wns < 0 || $whs < 0)} {error "100 MHz timing failed"}

# Optional binary-search post-route Fmax sweep (set FMAX_SWEEP=1 in environment).
if {[info exists env(FMAX_SWEEP)] && $env(FMAX_SWEEP) eq "1"} {
    set lo 50.0
    set hi 250.0
    for {set i 0} {$i < 12} {incr i} {
        set mid [expr {($lo + $hi) / 2.0}]
        set per [expr {1000.0 / $mid}]
        create_clock -name cpu -period $per [get_ports clk]
        set_input_delay 2 -clock cpu [get_ports {reset i_ready i_data* d_ready d_rdata*}]
        set_output_delay 2 -clock cpu [all_outputs]
        set s [get_property SLACK [get_timing_paths -delay_type max]]
        if {$s >= 0.0} {set lo $mid} else {set hi $mid}
    }
    puts "FMAX_EST config=$config fmax_mhz=[format %.2f $lo]"
}
