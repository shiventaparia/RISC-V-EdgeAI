# PYNQ-Z2, AMD XUP lab 5 pin assignments. LD3 is done, LD[2:0] the class.
set_property -dict {PACKAGE_PIN H16 IOSTANDARD LVCMOS33} [get_ports clk125]
set_property -dict {PACKAGE_PIN D19 IOSTANDARD LVCMOS33} [get_ports btn0]
set_property -dict {PACKAGE_PIN R14 IOSTANDARD LVCMOS33} [get_ports {led[0]}]
set_property -dict {PACKAGE_PIN P14 IOSTANDARD LVCMOS33} [get_ports {led[1]}]
set_property -dict {PACKAGE_PIN N16 IOSTANDARD LVCMOS33} [get_ports {led[2]}]
set_property -dict {PACKAGE_PIN M14 IOSTANDARD LVCMOS33} [get_ports {led[3]}]
create_clock -period 8.000 -name ref125 [get_ports clk125]
# Asynchronous human input goes only to the synchronizer. LEDs have no receiver clock.
set_false_path -from [get_ports btn0]
set_false_path -to [get_ports {led[*]}]
