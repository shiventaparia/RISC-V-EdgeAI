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
    if (LANES == 1) assign y = {{16{product[0][15]}},product[0]};
    else if (LANES == 2) assign y = {{15{lo[16]}},lo};
    else assign y = {{14{sum[17]}}, sum};
endmodule
