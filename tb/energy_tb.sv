`timescale 1ns/1ps
module energy_tb #(parameter EXPECTED=8, parameter PER_RUN=1289);
    logic clk=0, reset=1;
    always #5 clk=~clk;
    wire active;
    wire [3:0] led;
    energy_batch #(.BATCH(6),.IDLE_CLOCKS(32),.EXPECTED(EXPECTED[3:0]))
        dut(clk,reset,active,led);
    integer ticks=0, runs=0, idle_before=0, idle_after=0;
    always @(posedge clk) if (!reset) begin
        if (active) begin
            ticks=ticks+1;
            if (dut.replay.cpu.issue) runs=runs+1;
        end else if (!ticks) idle_before=idle_before+1;
        else if (!led) idle_after=idle_after+1;
    end
    initial begin
        repeat(4) @(negedge clk);
        reset=0;
        wait(led!=0);
        @(negedge clk);
        if (active || led!==14 || dut.completed!==6 || ticks!=6*PER_RUN || runs!=720 ||
            idle_before!=32 || idle_after!=32)
            $fatal(1,"energy mismatch LED=%h ticks=%0d runs=%0d idle=%0d %0d",
                   led,ticks,runs,idle_before,idle_after);
        $display("BATCH PASS: 6 inferences %0d active clocks, %0d DOT4",ticks,runs);
        reset=1;
        repeat(3) @(negedge clk);
        reset=0;
        wait(active);
        force dut.result=4'hf;
        repeat(3) @(negedge clk);
        if (led!==15 || active) $fatal(1,"failed batch not marked invalid");
        release dut.result;
        $finish;
    end
    initial #200000 $fatal(1,"batch timeout");
endmodule
