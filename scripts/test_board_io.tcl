# Run only against a disposable in-memory copy. No output checkpoint or bitstream.
set here [file dirname [file normalize [info script]]]
source [file join $here check_board_io.tcl]
set checkpoint [file join $here .. build pynq-imu sensor.dcp]
open_checkpoint $checkpoint
puts [board_io::check bandx imu]

proc require_rejection {prefix} {
    if {![catch {board_io::check bandx imu} reason]} {error "accepted fault: $prefix"}
    if {[string first $prefix $reason] != 0} {error "unexpected failure: $reason"}
    puts "REJECTED $reason"
}

# Disabling hold analysis must fail even if setup is met.
set d [get_pins {sensor/bus/sda_sync_reg[1]/D}]
set_false_path -hold -to $d
require_rejection "missing min path sensor/bus/sda_sync_reg"
close_design
open_checkpoint $checkpoint
board_io::check bandx imu

# Feed raw SCL to the second SDA flip-flop. This bypasses the synchronizer.
set raw [get_nets -of_objects [get_pins {sensor/bus/scl_sync_reg[0]/D}]]
set d [get_pins {sensor/bus/sda_sync_reg[1]/D}]
disconnect_net -net [get_nets -of_objects $d] -objects $d
connect_net -net $raw -objects $d
require_rejection "fanout of scl"
puts "BOARD IO NEGATIVE CONTROLS PASS"
