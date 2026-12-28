# Arbitrary instructions, reset and handshakes after a single reset edge.
# Only control and destination alignment are asserted. The datapath is simulated.
yosys read_verilog -formal -sv rtl/rv32_alu.sv rtl/rv32_decode.sv rtl/rv32_regfile.sv rtl/dot4_pipe.sv rtl/rv32_pipe5.sv
yosys chparam -set USE_DSP 0 -set OVERLAP_DOT4 1 rv32_pipe5
yosys prep -flatten -top rv32_pipe5
# Newer frontends may emit $check cells. Older builds emit $assert directly
# and have no -lower option. Never accept a proof with no assertions.
if {[string first "-lower" [exec yosys -Q -T -p "help chformal"]] >= 0} {
    yosys chformal -lower
}
yosys memory_map
yosys opt_clean
yosys select -assert-any {t:$assert}
yosys sat -verify -prove-asserts -tempinduct -seq 2 -maxsteps 6 -set-at 1 reset 1 -show-ports
