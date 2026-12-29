# Control and writeback subset only. This does not prove RV32I compliance.
yosys read_verilog -formal -DRVFI -sv rtl/rv32_alu.sv rtl/rv32_decode.sv rtl/rv32_regfile.sv rtl/dot4_pipe.sv rtl/rv32_pipe5.sv tb/rvfi_rv32_pipe5.sv
yosys prep -flatten -top rvfi_rv32_pipe5
if {[string first "-lower" [exec yosys -Q -T -p "help chformal"]] >= 0} {
    yosys async2sync
    yosys chformal -lower
}
yosys memory_map
yosys opt_clean
yosys select -assert-any {t:$assert}
yosys sat -verify -prove-asserts -tempinduct -seq 2 -maxsteps 8 -set-at 1 reset 1 -show-ports
