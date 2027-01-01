`timescale 1ns/1ps
// Board wrapper simulation with the installed Xilinx PLLE2 and BUFG models.
// Drive only the board inputs. Internal probes check clock and reset timing.
module pynq_boot_tb #(parameter bit SELFTEST=0);
    logic clk125=0, button=0;
    always #4 clk125=~clk125;
    wire [3:0] led;
    wire btn0 = button && !$test$plusargs("OPEN_BTN");
    pynq_z2 #(.FAST(1),.SELFTEST(SELFTEST)) dut(clk125,btn0,led);
    time prev_edge=0;
    integer expected_cycles;
    logic [3:0] expected_led;

    always @(posedge dut.clk) begin
        if (dut.source.locked===1) begin
            if (prev_edge!=0 && $time-prev_edge!=10) $fatal(1,"core clock period");
            prev_edge=$time;
        end else if (prev_edge!=0) $fatal(1,"lost PLL lock");
    end

    task automatic restart;
        // Deliberately offset both button transitions from the active edge.
        @(negedge dut.clk);
        #2 button=1;
        repeat(3) begin
            @(posedge dut.clk); #1;
            if (dut.reset!==0) $fatal(1,"BTN0 reset asserted early");
        end
        @(posedge dut.clk); #1;
        if (dut.reset!==1) $fatal(1,"BTN0 did not assert reset");
        repeat(6) begin
            @(posedge dut.clk); #1;
            if (dut.reset!==1 || led!==0) $fatal(1,"reset did not clear LEDs");
        end
        @(negedge dut.clk);
        #3 button=0;
        repeat(3) begin
            @(posedge dut.clk); #1;
            if (dut.reset!==1 || led!==0) $fatal(1,"BTN0 reset released early");
        end
        @(posedge dut.clk); #1;
        if (dut.reset!==0) $fatal(1,"BTN0 did not release reset");
    endtask

    task automatic check_display;
        for (integer cycle=1; cycle<=expected_cycles; cycle=cycle+1) begin
            @(posedge dut.clk); #1;
            if (dut.reset!==0 || led!==(cycle==expected_cycles ? expected_led : 4'b0000))
                $fatal(1,"unexpected display %b at clock %0d",led,cycle);
        end
        repeat(8) begin
            @(posedge dut.clk); #1;
            if (led!==expected_led) $fatal(1,"unstable result");
        end
    endtask

    initial begin
        expected_cycles=SELFTEST ? 17687 : 1287;
        expected_led=SELFTEST ? 4'he : 4'h8;
        if ($test$plusargs("SHORT_PROGRAM")) begin
            expected_cycles=1480;
            expected_led=4'hf;
        end else if ($test$plusargs("HUNG_PROGRAM")) begin
            expected_cycles=32768;
            expected_led=4'hf;
        end
        wait(dut.source.locked===1);
        if (dut.reset!==1) $fatal(1,"not held in reset at PLL lock");
        wait(dut.reset===0);
        check_display();
        restart();
        repeat(300) @(posedge dut.clk);
        restart();
        check_display();
        $display("BOOT PASS: 125 to 100 MHz, LED=%b clocks=%0d, two BTN0 resets",
                 expected_led,expected_cycles);
        $finish;
    end
    // Two full watchdog intervals plus an interrupted third run.
    initial #700000 $fatal(1,"board boot timeout");
endmodule
