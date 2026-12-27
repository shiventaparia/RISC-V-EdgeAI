// RV32 integer execution unit. The selector is internal, not a full decoder.
module rv32_alu (
    input  logic [31:0] a,
    input  logic [31:0] b,
    input  logic [3:0]  op,
    output logic [31:0] result,
    output logic        valid
);
    always_comb begin
        result = 32'd0;
        valid = 1'b1;

        case (op)
            4'h0: result = a + b;
            4'h1: result = a << b[4:0];
            4'h2: result = {31'd0, ($signed(a) < $signed(b))};
            4'h3: result = {31'd0, (a < b)};
            4'h4: result = a ^ b;
            4'h5: result = a >> b[4:0];
            4'h6: result = a | b;
            4'h7: result = a & b;
            4'h8: result = a - b;
            4'hD: result = $signed(a) >>> b[4:0];
            default: begin
                result = 32'd0;
                valid = 1'b0;
            end
        endcase
    end
endmodule
