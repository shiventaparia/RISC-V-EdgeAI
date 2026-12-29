# Compositional formal proof of dot4_pipe (USE_DSP=0 and USE_DSP=1) over all
# 2^64 signed operand pairs:
#  1) FORMAL_SUM (sat -seq 1): reduction tree + sign extension over every
#     reachable product tuple in [-16256, +16384]^4 (unconstrained FF states).
#  2) Control + operand capture + lane 0 multiplication (sat -seq 4); all four
#     lanes are instantiated identically by the generate loop.
set has_lower [expr {[string first "-lower" [exec yosys -Q -T -p "help chformal"]] >= 0}]

foreach dsp {0 1} {
    # Lemma 1: reduction tree + sign extension
    yosys design -reset
    yosys read_verilog -formal -DFORMAL_SUM -sv rtl/dot4_pipe.sv
    yosys chparam -set USE_DSP $dsp dot4_pipe
    yosys prep -flatten -top dot4_pipe
    if {$has_lower} {
        yosys async2sync
        yosys chformal -lower
    }
    yosys opt_clean
    yosys select -assert-any {t:$assert}
    yosys sat -verify -prove-asserts -seq 1

    # Lemma 2: control alignment, operand capture & lane 0 multiply
    yosys design -reset
    yosys read_verilog -formal -sv rtl/dot4_pipe.sv
    yosys chparam -set USE_DSP $dsp dot4_pipe
    yosys prep -flatten -top dot4_pipe
    if {$has_lower} {
        yosys async2sync
        yosys chformal -lower
    }
    yosys opt_clean
    yosys select -assert-any {t:$assert}
    yosys sat -verify -prove-asserts -seq 4 -set-at 1 reset 1 -set-at 2 reset 0 -set-at 3 reset 0 -set-at 4 reset 0
}
