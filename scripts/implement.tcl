set root [file normalize [file join [file dirname [info script]] ..]]
set out [file join $root build impl]
file mkdir $out
set_param general.maxThreads 2
read_verilog -sv [glob [file join $root rtl *.sv]]
synth_design -top rv32_core -part xc7z020clg400-1 -mode out_of_context
create_clock -name cpu -period 10.000 [get_ports clk]
set_input_delay 2 -clock cpu [get_ports {reset i_ready i_data* d_ready d_rdata*}]
set_output_delay 2 -clock cpu [all_outputs]
report_utilization -file [file join $out synth.rpt]
opt_design
place_design
route_design
report_route_status -file [file join $out route.rpt]
report_utilization -file [file join $out utilization.rpt]
report_timing_summary -delay_type min_max -report_unconstrained -file [file join $out timing.rpt]
report_drc -file [file join $out drc.rpt]
puts "POST_ROUTE WNS=[get_property SLACK [get_timing_paths -delay_type max]] WHS=[get_property SLACK [get_timing_paths -delay_type min]]"
# Re-analyze the same placement at the fallback frequency, retaining I/O budgets.
create_clock -name cpu -period 20.000 [get_ports clk]
set_input_delay 2 -clock cpu [get_ports {reset i_ready i_data* d_ready d_rdata*}]
set_output_delay 2 -clock cpu [all_outputs]
report_timing_summary -delay_type min_max -report_unconstrained -file [file join $out timing_50.rpt]
set setup [get_property SLACK [get_timing_paths -delay_type max]]
set hold [get_property SLACK [get_timing_paths -delay_type min]]
puts "FALLBACK_50 WNS=$setup WHS=$hold"
if {$setup < 0 || $hold < 0} {error "50 MHz timing failed"}
