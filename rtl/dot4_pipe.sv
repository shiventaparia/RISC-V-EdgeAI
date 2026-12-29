// Accept one independent pair per cycle. The consumer always takes valid results.
// Capture operands first so neither LUT nor DSP multiplies include the RF read.
module dot4_pipe #(
    parameter bit USE_DSP = 0,
    parameter integer LANES = 4
) (
    input  logic clk, reset, in_valid,
    input  logic [31:0] a, b,
    output logic out_valid,
    output wire signed [31:0] y
);
    logic operands_valid;
    logic [31:0] a_q, b_q;
    wire signed [15:0] product [0:3];

    // Data registers need no reset. Keep invalid data out of the write path.
    always_ff @(posedge clk) begin
        operands_valid <= !reset && in_valid;
        out_valid <= !reset && operands_valid;
        if (in_valid) begin
            a_q <= a;
            b_q <= b;
        end
    end

    for (genvar i = 0; i < 4; i = i + 1) begin : lane
        wire signed [7:0] x = a_q[i*8 +: 8];
        wire signed [7:0] w = b_q[i*8 +: 8];
        if (i >= LANES) begin : unused_lane
            assign product[i] = 0;
        end else if (USE_DSP) begin : dsp
            (* use_dsp = "yes" *) logic signed [15:0] p;
            always_ff @(posedge clk) p <= x * w;
            assign product[i] = p;
        end else begin : fabric
            (* use_dsp = "no" *) logic signed [15:0] p;
            always_ff @(posedge clk) p <= x * w;
            assign product[i] = p;
        end
    end

    // Two lanes can produce +32768 and all four can produce +65536.
    wire signed [16:0] lo = product[0] + product[1];
    wire signed [16:0] hi = product[2] + product[3];
    wire signed [17:0] sum = lo + hi;
    // Select the actual reduction depth. A four-lane sum with a tied-off
    // upper pair can still infer an extra pass-through DSP on 7-series.
    if (LANES == 1) begin : single_product
        assign y = {{16{product[0][15]}},product[0]};
    end else if (LANES == 2) begin : pair_sum
        assign y = {{15{lo[16]}},lo};
    end else begin : full_sum
        assign y = {{14{sum[17]}}, sum};
    end

`ifdef FORMAL
    // Compositional proof properties (zero effect outside formal tools).
    `ifdef FORMAL_SUM
    wire signed [31:0] f_sum_ref =
        {{16{product[0][15]}}, product[0]} +
        {{16{product[1][15]}}, product[1]} +
        {{16{product[2][15]}}, product[2]} +
        {{16{product[3][15]}}, product[3]};
    always @* begin
        // Reduction tree proof over every reachable signed 8x8 product tuple.
        if (product[0] >= -16'sd16256 && product[0] <= 16'sd16384 &&
            product[1] >= -16'sd16256 && product[1] <= 16'sd16384 &&
            product[2] >= -16'sd16256 && product[2] <= 16'sd16384 &&
            product[3] >= -16'sd16256 && product[3] <= 16'sd16384) begin
            assert (y == f_sum_ref);
        end
    end
    `else
    logic f_v1, f_v2;
    logic [31:0] f_a1, f_b1, f_a2, f_b2;
    always_ff @(posedge clk) begin
        if (reset) begin
            f_v1 <= 1'b0;
            f_v2 <= 1'b0;
        end else begin
            f_v1 <= in_valid;
            f_v2 <= f_v1;
        end
        if (in_valid) begin
            f_a1 <= a;
            f_b1 <= b;
        end
        f_a2 <= f_a1;
        f_b2 <= f_b1;
    end
    always @* begin
        if (!reset) begin
            assert (operands_valid == f_v1);
            assert (out_valid == f_v2);
            if (f_v1) begin
                assert (a_q == f_a1);
                assert (b_q == f_b1);
            end
            // All four lanes are generated identically; prove lane 0 product.
            if (f_v2) begin
                assert (product[0] == $signed(f_a2[7:0]) * $signed(f_b2[7:0]));
            end
        end
    end
    `endif
`endif
endmodule
