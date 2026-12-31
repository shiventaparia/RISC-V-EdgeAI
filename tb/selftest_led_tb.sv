`timescale 1ns/1ps
// Black-box boot check. Both the RTL and the synthesized top get the same
// program and data at elaboration, with no hierarchical writes or probes.
module selftest_led_tb;
    logic clk=0, reset=1;
    always #5 clk=~clk;
    wire [3:0] led;
    integer cycles=0, expected;
    har_system
`ifndef POST_SYNTH
        #(.FAST_FETCH(1),.OVERLAP_DOT4(1),.SELFTEST(1))
`endif
        dut(clk,reset,led,1'b0,3'd0,32'd0);

    initial begin
        if (!$value$plusargs("LED=%d",expected)) $fatal(1,"missing expected LED");
        repeat(3) @(negedge clk);
        if (led !== 0) $fatal(1,"bad reset");
        reset=0;
        while (led===0 && cycles<32768) begin
            @(negedge clk);
            cycles=cycles+1;
        end
        if (led!==expected[3:0]) $fatal(1,"unexpected LED %b after %0d clocks",led,cycles);
        repeat(4) begin
            @(negedge clk);
            if (led!==expected[3:0]) $fatal(1,"unstable LED");
        end
        $display("LED=%b clocks=%0d",led,cycles);
        $finish;
    end
endmodule
