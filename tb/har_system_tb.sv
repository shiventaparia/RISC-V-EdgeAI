`timescale 1ns/1ps
module har_system_tb #(parameter FAST=0);
    logic clk=0, reset=1;
    always #5 clk=~clk;
    wire [3:0] led;
    logic [31:0] expected[0:203];
    har_system #(.OVERLAP_DOT4(FAST), .FAST_FETCH(FAST)) dut(clk,reset,led,1'b0,3'd0,32'd0);
    integer cycles;
    initial begin
        $readmemh("tests.hex",expected);
        repeat (2) @(negedge clk);
        reset=0;
        repeat (250) @(negedge clk);
        // Restart mid-inference, then restart again after EBREAK.
        repeat (2) begin
            reset=1;
            repeat (4) @(negedge clk);
            if (led !== 0) $fatal(1,"reset LED");
            reset=0;
            cycles=0;
            while (led === 0 && cycles<10000) begin
                @(negedge clk);
                cycles=cycles+1;
            end
            if (led !== {1'b1,expected[16][2:0]} || dut.fault !== 0 || dut.halted !== 1)
                $fatal(1,"bad demo LED %b",led);
            for (integer i=6; i<=16; i=i+1)
                if (dut.ram[i] !== expected[i]) $fatal(1,"system output mismatch at %d",i);
            repeat (10) @(negedge clk);
            if (led !== {1'b1,expected[16][2:0]}) $fatal(1,"unstable LED");
        end
        $display("DEMO PASS: LED=%b reset-to-display=%0d cycles",led,cycles);
        $finish;
    end
endmodule
