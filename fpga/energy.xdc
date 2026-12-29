# High-impedance measurement input only. Pmod B pin 3 marks the active batch.
set_property -dict {PACKAGE_PIN T11 IOSTANDARD LVCMOS33 DRIVE 4 SLEW SLOW} [get_ports active]
set_false_path -to [get_ports active]
