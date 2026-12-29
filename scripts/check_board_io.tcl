# Run against the implemented design. False paths from asynchronous pins
# are safe here only if their complete fanout stops at the first stage.
namespace eval board_io {}

proc board_io::expect {label actual expected} {
    if {$actual ne $expected} {error "$label expected $expected, found $actual"}
}

proc board_io::only_sink {driver sink} {
    set ends [all_fanout -flat -endpoints_only -trace_arcs all -from $driver]
    expect "fanout of $driver" [get_property NAME $ends] $sink
}

proc board_io::chain {name sources prefix depth} {
    set rows {}
    for {set i 0} {$i < $depth} {incr i} {
        set cell [get_cells -quiet [format {%s[%d]} $prefix $i]]
        if {[llength $cell] != 1 || ![string match FD* [get_property REF_NAME $cell]] ||
            ![get_property ASYNC_REG $cell]} {
            error "$name stage $i must be one ASYNC_REG flip-flop"
        }
        expect "$cell clock" [get_clocks -of_objects [get_pins $cell/C]] raw_clk
        set d [get_pins $cell/D]
        if {$i == 0} {
            foreach source $sources {only_sink $source $d}
            # Use enabled input arcs here. Including disabled IOBUF arcs
            # would also trace the local output-enable register on I2C.
            set starts [all_fanin -flat -startpoints_only -to $d]
            expect "$name inputs" [lsort [get_property NAME $starts]] [lsort $sources]
        } else {
            only_sink $q $d
            # In particular, reject exceptions that hide even one hold check.
            set row "LINK $name $i"
            foreach delay {max min} {
                set path [get_timing_paths -quiet -delay_type $delay -from $q -to $d]
                if {[llength $path] != 1} {error "missing $delay path $q -> $d"}
                expect "$q -> $d logic levels" [get_property LOGIC_LEVELS $path] 0
                set slack [get_property SLACK $path]
                if {![regexp {^-?[0-9]+\.[0-9]+$} $slack]} {
                    error "missing $delay path $q -> $d"
                }
                if {$slack < 0} {
                    error "$delay slack $slack on $q -> $d"
                }
                append row " $slack"
            }
            lappend rows $row
        }
        set q [get_pins $cell/Q]
    }
    return $rows
}

proc board_io::check {image mode} {
    set pins {
        clk125 {H16 IN} btn0 {D19 IN}
        led[0] {R14 OUT} led[1] {P14 OUT} led[2] {N16 OUT} led[3] {M14 OUT}
    }
    if {$mode in {imu live}} {
        dict set pins scl {W14 INOUT 8}
        dict set pins sda {Y14 INOUT 8}
    } elseif {$mode eq "energy"} {
        dict set pins active {T11 OUT 4}
    } elseif {$mode ni {original fast selftest}} {
        error "Unknown board mode $mode"
    }
    expect "board ports" [lsort [get_property NAME [get_ports *]]] [lsort [dict keys $pins]]
    dict for {name spec} $pins {
        lassign $spec pin direction drive
        set port [get_ports $name]
        expect "$name pin" [get_property PACKAGE_PIN $port] $pin
        expect "$name direction" [get_property DIRECTION $port] $direction
        expect "$name standard" [get_property IOSTANDARD $port] LVCMOS33
        if {$drive ne ""} {
            expect "$name drive" [get_property DRIVE $port] $drive
            expect "$name slew" [get_property SLEW $port] SLOW
        }
    }
    expect "reference clock" [get_clocks -of_objects [get_ports clk125]] ref125
    expect "core master" [get_property MASTER_CLOCK [get_clocks raw_clk]] ref125
    foreach {clock period} {ref125 8.000 raw_clk 10.000} {
        expect "$clock period" [get_property PERIOD [get_clocks $clock]] $period
    }

    set rows [list "BOARD_IO $image $mode"]
    set sources [list [get_ports btn0] [get_pins source/pll/LOCKED]]
    lappend rows {*}[chain startup $sources source/startup_reg 4]
    if {$mode in {imu live}} {
        set bus [expr {$mode eq "imu" ? "sensor/bus" : "live/sensor/bus"}]
        foreach name {scl sda} {
            lappend rows {*}[chain $name [list [get_ports $name]] $bus/${name}_sync_reg 2]
        }
    }
    lappend rows PASS
    return [join $rows "\n"]
}
