`timescale 1ns/1ps
// Single parameter-free instance for chipflow RTL and gate-level simulation.
module macro_tb;
    reg clk=0, reset=1, in_valid=0;
    reg [31:0] a=0, b=0;
    wire out_valid;
    wire signed [31:0] y;
    dot4_pipe dut(.clk(clk), .reset(reset), .in_valid(in_valid),
                  .a(a), .b(b), .out_valid(out_valid), .y(y));
    always #5 clk = ~clk;
    task check;
        input valid;
        input signed [31:0] expected;
        begin
            @(negedge clk);
            if (out_valid !== valid || (valid && y !== expected)) begin
                $display("FAIL: expected %b %d, received %b %d",valid,expected,out_valid,y);
                $fatal(1);
            end
            $display("PASS: valid=%b expected=%d",valid,expected);
        end
    endtask
    initial begin
        @(negedge clk);
        check(0,0);
        reset=0; in_valid=1; a=32'h80808080; b=32'h80808080;
        check(0,0);
        b=32'h7f7f7f7f;
        check(1,65536);
        a=32'h04fd02ff; b=32'h01010101;
        check(1,-65024);
        in_valid=0;
        check(1,2);
        check(0,0);
        $finish;
    end
endmodule
