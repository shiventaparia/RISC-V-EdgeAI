// Dual-neuron signed INT8 dot product using 2-MACs-per-DSP48E1 packing (AMD WP486).
// Given one shared packed activation vector x and two independent packed weight
// vectors wa and wb, computes BOTH dot4(x, wa) and dot4(x, wb) simultaneously in
// 4 multipliers (4 DSP48E1s instead of 8 on Xilinx 7-series).
//
// Per-lane identity (signed 8-bit x, wa, wb):
//   P = ((wb <<< 16) + wa) * x = (wb * x) * 2^16 + (wa * x)
//   Since |wa * x| <= 16384 < 32768:
//     p_lo = $signed(P[15:0])
//     p_hi = $signed(P[31:16]) + {15'd0, P[15]}  (borrow correction when p_lo < 0)
module dot4_dual_dsp #(
    parameter bit USE_DSP = 1
) (
    input  logic        clk,
    input  logic        reset,
    input  logic        in_valid,
    input  logic [31:0] x,
    input  logic [31:0] wa,
    input  logic [31:0] wb,
    output logic        out_valid,
    output wire signed [31:0] ya,
    output wire signed [31:0] yb
);
    logic v1;
    logic [31:0] x_q, wa_q, wb_q;
    logic signed [15:0] p_lo [0:3];
    logic signed [15:0] p_hi [0:3];

    always_ff @(posedge clk) begin
        v1 <= !reset && in_valid;
        out_valid <= !reset && v1;
        if (in_valid) begin
            x_q <= x;
            wa_q <= wa;
            wb_q <= wb;
        end
    end

    for (genvar i = 0; i < 4; i = i + 1) begin : lane
        wire signed [7:0]  xi  = x_q[i*8 +: 8];
        wire signed [7:0]  wai = wa_q[i*8 +: 8];
        wire signed [7:0]  wbi = wb_q[i*8 +: 8];
        // 25-bit pre-add (D + A): maps cleanly onto DSP48E1 pre-adder + 25x18 mult.
        wire signed [24:0] packed_w = {wbi[7], wbi, 16'd0} + {{17{wai[7]}}, wai};
        wire signed [17:0] x_ext = {{10{xi[7]}}, xi};
        wire signed [32:0] prod_comb = packed_w * x_ext;
        wire signed [15:0] lo_chk = prod_comb[15:0];
        wire signed [15:0] hi_chk = prod_comb[31:16] + {15'd0, prod_comb[15]};
        if (USE_DSP) begin : dsp
            (* use_dsp = "yes" *) logic signed [32:0] p_q;
            always_ff @(posedge clk) p_q <= prod_comb;
            assign p_lo[i] = p_q[15:0];
            assign p_hi[i] = p_q[31:16] + {15'd0, p_q[15]};
            wire _unused_msb = p_q[32];
        end else begin : fabric
            (* use_dsp = "no" *) logic signed [32:0] p_q;
            always_ff @(posedge clk) p_q <= prod_comb;
            assign p_lo[i] = p_q[15:0];
            assign p_hi[i] = p_q[31:16] + {15'd0, p_q[15]};
            wire _unused_msb = p_q[32];
        end
`ifdef FORMAL
        if (i == 0) begin : f_lane0
            // Proves the WP486 borrow-correction packing identity across ALL
            // reachable signed 8x8 product pairs (pa, pb) in [-16256, +16384]^2
            // This abstraction proves extraction independently of multiplication.
            (* anyconst *) logic signed [15:0] f_pa, f_pb;
            wire signed [32:0] f_packed = ({{17{f_pb[15]}}, f_pb} <<< 16) + {{17{f_pa[15]}}, f_pa};
            wire signed [15:0] f_lo = f_packed[15:0];
            wire signed [15:0] f_hi = f_packed[31:16] + {15'd0, f_packed[15]};
            always @* begin
                if (f_pa >= -16'sd16256 && f_pa <= 16'sd16384 &&
                    f_pb >= -16'sd16256 && f_pb <= 16'sd16384) begin
                    assert (f_lo == f_pa);
                    assert (f_hi == f_pb);
                end
            end
        end
`else
        wire _unused_chk = ^{lo_chk, hi_chk};
`endif
    end

    // Vivado can otherwise spend two extra DSP48E1s on the low-half
    // pair reductions. Reserve DSPs for the four packed multipliers.
    (* use_dsp = "no" *) wire signed [16:0] lo_a, hi_a, lo_b, hi_b;
    (* use_dsp = "no" *) wire signed [17:0] sum_a, sum_b;
    assign lo_a = p_lo[0] + p_lo[1];
    assign hi_a = p_lo[2] + p_lo[3];
    assign sum_a = lo_a + hi_a;
    assign lo_b = p_hi[0] + p_hi[1];
    assign hi_b = p_hi[2] + p_hi[3];
    assign sum_b = lo_b + hi_b;
    assign ya = {{14{sum_a[17]}}, sum_a};
    assign yb = {{14{sum_b[17]}}, sum_b};
endmodule
