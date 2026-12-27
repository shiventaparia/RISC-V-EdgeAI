// Four signed byte products. The largest sum is 65536, requiring 18 signed bits.
module dot4(input logic [31:0] a, b, output logic signed [31:0] y);
    wire signed [15:0] p [0:3];
    for (genvar i = 0; i < 4; i = i + 1) begin : lane
        assign p[i] = $signed(a[i*8 +: 8]) * $signed(b[i*8 +: 8]);
    end
    assign y = (p[0] + p[1]) + (p[2] + p[3]);
endmodule
