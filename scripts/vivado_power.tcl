# Estimate power using a SAIF, or Vivado default activity with "none".
# Example checkpoint: build/probe-dual/routed.dcp from scripts/probe.tcl.
# These are model estimates. No board energy measurement is implied.
set dcp [lindex $argv 0]
set act [lindex $argv 1]
set out [lindex $argv 2]
if {[llength $argv] != 3 || ![file isfile $dcp] || $out eq ""} {
    error "Usage: vivado_power.tcl <routed.dcp> <activity.saif|none> <power.rpt>"
}
if {$act ne "none" && (![file isfile $act] || [string tolower [file extension $act]] ne ".saif")} {
    error "Expected an existing SAIF activity file or none"
}
open_checkpoint $dcp
if {$act ne "none"} {
    read_saif $act
} else {
    puts "VECTORLESS ESTIMATE: no simulation activity supplied"
}
report_power -file $out
puts "POWER REPORT WRITTEN: $out"
