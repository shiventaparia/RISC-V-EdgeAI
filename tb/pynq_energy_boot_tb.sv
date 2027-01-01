`timescale 1ns/1ps
// Board-wrapper simulation for pynq_energy using Xilinx PLLE2_BASE and BUFG
// models with shortened BATCH/IDLE_CLOCKS so the active marker (T11) and LEDs
// are verified end-to-end through the real 125->100 MHz clock & BTN0 reset.
module pynq_energy_boot_tb;
    logic clk125 = 0, button = 0;
    always #4 clk125 = ~clk125;
    wire active;
    wire [3:0] led;
    pynq_energy dut(clk125, button, active, led);
    defparam dut.batch.BATCH = 4;
    defparam dut.batch.IDLE_CLOCKS = 32;

    integer active_ticks = 0, idle_before = 0, idle_after = 0;
    time prev_edge = 0;
    always @(posedge dut.clk) begin
        if (dut.source.locked === 1'b1) begin
            if (prev_edge != 0 && $time - prev_edge != 10)
                $fatal(1, "energy wrapper clock period != 10 ns");
            prev_edge = $time;
        end
        if (!dut.reset) begin
            if (active) active_ticks <= active_ticks + 1;
            else if (active_ticks == 0) idle_before <= idle_before + 1;
            else if (led == 4'd0) idle_after <= idle_after + 1;
        end
    end

    initial begin
        wait(dut.source.locked === 1'b1);
        wait(dut.reset === 1'b0);
        wait(led != 4'd0);
        @(negedge dut.clk);
        if (led !== 4'he || active !== 1'b0 || idle_before != 32 || idle_after != 32 ||
            active_ticks != 4 * 1289)
            $fatal(1, "energy wrapper bad state led=%h active=%b before=%0d ticks=%0d after=%0d",
                   led, active, idle_before, active_ticks, idle_after);
        // Check BTN0 restart clears LEDs and active marker cleanly.
        button = 1;
        repeat(6) @(posedge dut.clk); #1;
        if (dut.reset !== 1'b1 || led !== 4'd0 || active !== 1'b0)
            $fatal(1, "energy wrapper BTN0 reset failed");
        $display("ENERGY BOOT PASS: pynq_energy PLL+BTN0 T11 active=%0d clocks LED=%b",
                 active_ticks, led);
        $finish;
    end
    initial #500000 $fatal(1, "energy boot timeout");
endmodule
