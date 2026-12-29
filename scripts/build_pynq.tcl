# Build a volatile PL image only. Never connect to a hardware target here.
set root [file normalize [file join [file dirname [info script]] ..]]
set image [lindex $argv 0]
if {$image eq ""} {set image bandx}
if {$image ni {fixture bandx stairs}} {error "Expected bandx, stairs or fixture"}
set mode [lindex $argv 1]
if {$image eq "stairs" && $mode ne "live"} {error "stairs is a separate live image"}
if {$mode eq ""} {set mode original}
set options {}
set top pynq_z2
set files {program.hex data.hex}
if {$mode eq "energy"} {
    if {$image ne "bandx"} {error "energy expects the BandX fast replay image"}
    set top pynq_energy
    set src [file join $root build profile bandx fast]
    set out [file join $root build pynq-energy]
} elseif {$mode eq "imu"} {
    set out [file join $root build pynq-imu]
    set top pynq_imu_check
    set files {}
} elseif {$mode eq "live"} {
    set src [file join $root build live $image]
    set out [file join $root build pynq-$image-live-q48]
    set top pynq_live
    # The default live extractor reads 24 packed Q48 parameter pairs.
    # An uninitialized parameter ROM can otherwise still meet timing.
    lappend files params.hex
} elseif {$mode in {fast selftest}} {
    set src [file join $root build profile $image $mode]
    set out [file join $root build pynq-$image-$mode]
    set options [list -generic FAST=1]
    if {$mode eq "selftest"} {lappend options -generic SELFTEST=1}
} elseif {$mode eq "original"} {
    set src [file join $root build $image]
    set out [file join $root build pynq-$image]
} else {error "Expected original, fast, selftest, imu, energy or live"}
file mkdir $out
foreach item $files {
    if {![file exists [file join $src $item]]} {error "Generate $src/$item first"}
    if {$item eq "params.hex"} {
        set fd [open [file join $src $item] r]
        set rows [split [string trim [read $fd]] "\n"]
        close $fd
        if {[llength $rows] != 24} {error "Expected 24 Q48 pairs"}
        foreach row $rows {
            if {![regexp {^[[:xdigit:]]{28}$} $row]} {error "Invalid 112-bit Q48 parameter"}
        }
    }
    file copy -force [file join $src $item] [file join $out $item]
}
cd $out
set_param general.maxThreads 4
read_verilog -sv [glob [file join $root rtl *.sv]]
read_verilog -sv [glob [file join $root fpga *.sv]]
read_xdc [file join $root fpga pynq_z2.xdc]
if {$mode in {imu live}} {read_xdc [file join $root fpga imu_jb.xdc]}
if {$mode eq "energy"} {read_xdc [file join $root fpga energy.xdc]}
synth_design -top $top -part xc7z020clg400-1 {*}$options
opt_design
place_design
phys_opt_design
route_design
report_route_status -file route.rpt
report_utilization -file utilization.rpt
report_timing_summary -delay_type min_max -report_unconstrained -file timing.rpt
report_drc -file drc.rpt
report_clocks -file clocks.rpt
report_io -file pins.rpt
set setup [get_property SLACK [get_timing_paths -delay_type max]]
set hold [get_property SLACK [get_timing_paths -delay_type min]]
puts "PYNQ $image $mode WNS=$setup WHS=$hold"
if {$setup eq "" || $hold eq "" || $setup < 0 || $hold < 0} {error "PYNQ timing failed"}
source [file join $root scripts check_board_io.tcl]
set audit [board_io::check $image $mode]
set fd [open board_io.rpt w]
puts $fd $audit
close $fd
puts $audit
if {$mode eq "imu"} {write_checkpoint -force sensor.dcp}
write_bitstream -force [file join $out har.bit]
