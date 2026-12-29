# Vivado simulation-based SAIF/VCD power estimation (no physical board needed).
# Run after implementing a design checkpoint (e.g. build/impl-overlap or pynq-bandx-fast).
# Usage: vivado -mode batch -source scripts/vivado_power.tcl -tclargs <dcp_path> <saif_or_vcd> <out_rpt>
set dcp [lindex $argv 0]
set act [lindex $argv 1]
set out [lindex $argv 2]
if {$dcp eq "" || $out eq ""} {
    error "Usage: vivado_power.tcl <routed.dcp> <activity.saif|none> <power.rpt>"
}
open_checkpoint $dcp
if {$act ne "" && $act ne "none"} {
    read_saif $act
}
report_power -file $out
puts "POWER REPORT WRITTEN: $out"
