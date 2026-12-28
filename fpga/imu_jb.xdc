# PYNQ-Z2 manual section 16, Pmod B pins 1 and 2. External 3.3 V pull-ups.
set_property -dict {PACKAGE_PIN W14 IOSTANDARD LVCMOS33 DRIVE 8 SLEW SLOW} [get_ports scl]
set_property -dict {PACKAGE_PIN Y14 IOSTANDARD LVCMOS33 DRIVE 8 SLEW SLOW} [get_ports sda]
# Open-drain asynchronous bus. Input samples are synchronized to clk.
set_false_path -from [get_ports {scl sda}]
set_false_path -to [get_ports {scl sda}]
