# Prove reset, pin release and bounded completion independently of SDA/SCL.
yosys read_verilog -formal -sv rtl/imu_i2c.sv
yosys prep -flatten -top imu_i2c
if {[string first "-lower" [exec yosys -Q -T -p "help chformal"]] >= 0} {
    yosys chformal -lower
}
yosys opt_clean
yosys select -assert-any {t:$assert}
yosys sat -verify -prove-asserts -tempinduct -seq 2 -maxsteps 8 -set-at 1 reset 1 -show-ports
