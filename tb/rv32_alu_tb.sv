// Directed self-checking tests. Explicit expected values make failures readable.
`timescale 1ns/1ps
module rv32_alu_tb;
    logic [31:0] a, b, result;
    logic [3:0] op;
    logic valid;
    integer checks = 0;
    integer failures = 0;

    rv32_alu dut (.a(a), .b(b), .op(op), .result(result), .valid(valid));

    task automatic check(
        input logic [3:0] test_op,
        input logic [31:0] lhs, rhs, expected,
        input logic expected_valid
    );
        begin
            a = lhs;
            b = rhs;
            op = test_op;
            #10;
            checks = checks + 1;
            if (result !== expected || valid !== expected_valid) begin
                failures = failures + 1;
                $display("FAIL op=%h a=%h b=%h expected=%h/%b actual=%h/%b",
                         op, a, b, expected, expected_valid, result, valid);
            end
        end
    endtask

    initial begin
        // ADD and SUB: normal operands and modulo-32-bit boundaries.
        check(4'h0, 32'd7, 32'd5, 32'd12, 1);
        check(4'h0, 32'hFFFFFFFF, 32'd1, 32'd0, 1);
        check(4'h0, 32'h7FFFFFFF, 32'd1, 32'h80000000, 1);
        check(4'h0, 32'h80000000, 32'h80000000, 32'd0, 1);
        check(4'h8, 32'd9, 32'd4, 32'd5, 1);
        check(4'h8, 32'd0, 32'd1, 32'hFFFFFFFF, 1);
        check(4'h8, 32'h80000000, 32'd1, 32'h7FFFFFFF, 1);
        check(4'h8, 32'hDEADBEEF, 32'hDEADBEEF, 32'd0, 1);

        // Shifts: zero, max (31), ignored high bits, and sign extension.
        check(4'h1, 32'd1, 32'd31, 32'h80000000, 1);
        check(4'h1, 32'h12345678, 32'd32, 32'h12345678, 1);
        check(4'h1, 32'h80000000, 32'd1, 32'd0, 1);
        check(4'h5, 32'h80000000, 32'd31, 32'd1, 1);
        check(4'h5, 32'hFFFFFFFF, 32'd1, 32'h7FFFFFFF, 1);
        check(4'h5, 32'h12345678, 32'd0, 32'h12345678, 1);
        check(4'hD, 32'h80000000, 32'd31, 32'hFFFFFFFF, 1);
        check(4'hD, 32'h80000000, 32'd1, 32'hC0000000, 1);
        check(4'hD, 32'h7FFFFFFF, 32'd1, 32'h3FFFFFFF, 1);
        check(4'hD, 32'h87654321, 32'd32, 32'h87654321, 1);

        // Signed versus unsigned ordering.
        check(4'h2, 32'hFFFFFFFF, 32'd1, 32'd1, 1);
        check(4'h3, 32'hFFFFFFFF, 32'd1, 32'd0, 1);
        check(4'h2, 32'd0, 32'h80000000, 32'd0, 1);
        check(4'h3, 32'd0, 32'h80000000, 32'd1, 1);
        check(4'h2, 32'h80000000, 32'hFFFFFFFF, 32'd1, 1);
        check(4'h2, 32'd42, 32'd42, 32'd0, 1);
        check(4'h3, 32'd42, 32'd42, 32'd0, 1);

        // Bitwise arithmetic.
        check(4'h4, 32'hA5A5A5A5, 32'hFFFFFFFF, 32'h5A5A5A5A, 1);
        check(4'h4, 32'h12345678, 32'h12345678, 32'd0, 1);
        check(4'h6, 32'h00FF0000, 32'h000000FF, 32'h00FF00FF, 1);
        check(4'h6, 32'd0, 32'hCAFEBABE, 32'hCAFEBABE, 1);
        check(4'h7, 32'hF0F0F0F0, 32'hAAAAAAAA, 32'hA0A0A0A0, 1);
        check(4'h7, 32'hFFFFFFFF, 32'd0, 32'd0, 1);

        // Every unsupported selector. Invalid operations must not retain the previous result.
        check(4'h9, 32'd123, 32'd456, 32'd0, 0);
        check(4'hA, 32'd123, 32'd456, 32'd0, 0);
        check(4'hB, 32'd123, 32'd456, 32'd0, 0);
        check(4'hC, 32'd123, 32'd456, 32'd0, 0);
        check(4'hE, 32'd123, 32'd456, 32'd0, 0);
        check(4'hF, 32'd123, 32'd456, 32'd0, 0);
        check(4'h0, 32'd123, 32'd1, 32'd124, 1);

        if (failures != 0)
            $fatal(1, "ALU FAIL: %0d/%0d checks failed", failures, checks);
        $display("ALU PASS: %0d checks", checks);
        $finish;
    end
endmodule
