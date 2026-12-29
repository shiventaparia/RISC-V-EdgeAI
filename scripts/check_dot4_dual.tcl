# Formally prove the WP486 2-MACs-per-DSP48E1 packing identity is exact
# for ALL 2^24 signed triples (x, wa, wb) in [-128, +127]^3.
set has_lower [expr {[string first "-lower" [exec yosys -Q -T -p "help chformal"]] >= 0}]
yosys read_verilog -formal -sv rtl/dot4_dual_dsp.sv
yosys prep -flatten -top dot4_dual_dsp
if {$has_lower} {
    yosys async2sync
    yosys chformal -lower
}
yosys opt_clean
yosys select -assert-any {t:$assert}
yosys sat -verify -prove-asserts -seq 1
