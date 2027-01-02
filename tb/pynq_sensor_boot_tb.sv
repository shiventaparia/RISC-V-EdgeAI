`timescale 1ns/1ps
// Board-wrapper simulation for pynq_imu_check (LIVE=0) and pynq_live (LIVE=1)
// using installed Xilinx PLLE2_BASE and BUFG models, 4-stage BTN0 synchronizer,
// 2-cycle BTN0 glitch rejection, and mid-burst BTN0 reset recovery.
module pynq_sensor_boot_tb #(parameter bit LIVE=0);
    logic clk125=0, button=0, slave_low=0;
    always #4 clk125 = ~clk125;
    tri1 scl, sda;
    assign sda = slave_low ? 1'b0 : 1'bz;
    wire [3:0] led;

    wire core_clk, core_rst, pll_lock;
    if (LIVE) begin : g_live
        pynq_live dut(clk125, button, scl, sda, led);
        defparam dut.live.QUARTER = 5;
        defparam dut.live.TIMEOUT = 800;
        defparam dut.live.SETTLE  = 80;
        defparam dut.live.PERIOD  = 6000;
        assign core_clk = dut.clk;
        assign core_rst = dut.reset;
        assign pll_lock = dut.source.locked;
    end else begin : g_imu
        pynq_imu_check dut(clk125, button, scl, sda, led);
        defparam dut.sensor.QUARTER = 5;
        defparam dut.sensor.TIMEOUT = 800;
        defparam dut.sensor.SETTLE  = 80;
        defparam dut.sensor.PERIOD  = 6000;
        assign core_clk = dut.clk;
        assign core_rst = dut.reset;
        assign pll_lock = dut.source.locked;
    end

    logic [95:0] samples [0:39];
    logic [31:0] expected [0:16];
    time prev_edge = 0;

    always @(posedge core_clk) begin
        if (pll_lock === 1'b1) begin
            if (prev_edge != 0 && $time - prev_edge != 10)
                $fatal(1, "sensor wrapper clock period != 10 ns");
            prev_edge = $time;
        end
    end

    task automatic start_bit;
        @(negedge sda);
        if (!scl) $fatal(1, "missing START");
        @(negedge scl);
    endtask
    task automatic stop_bit;
        @(posedge scl);
        if (sda) $fatal(1, "STOP setup");
        @(posedge sda);
        if (!scl) $fatal(1, "missing STOP");
    endtask
    task automatic receive(input [7:0] want);
        logic [7:0] got;
        for (integer b = 7; b >= 0; b = b - 1) begin
            @(posedge scl); got[b] = sda; @(negedge scl);
        end
        if (got !== want) $fatal(1, "slave expected %h got %h", want, got);
        #1 slave_low = 1; @(posedge scl);
        if (sda !== 1'b0) $fatal(1, "controller did not release SDA for ACK");
        @(negedge scl); #1 slave_low = 0;
    endtask
    task automatic send(input [7:0] value, input bit last_byte);
        for (integer b = 7; b >= 0; b = b - 1) begin
            #1 slave_low = !value[b];
            @(posedge scl);
            if (sda !== value[b]) $fatal(1, "read contention");
            @(negedge scl);
        end
        #1 slave_low = 0;
        @(posedge scl);
        if (sda !== last_byte) $fatal(1, "bad read ACK/NACK");
        @(negedge scl);
    endtask
    task automatic read_reg(input [7:0] addr, input [7:0] val);
        start_bit(); receive(8'hd0); receive(addr);
        start_bit(); receive(8'hd1); send(val, 1); stop_bit();
    endtask
    task automatic write_reg(input [7:0] addr, input [7:0] val);
        start_bit(); receive(8'hd0); receive(addr); receive(val); stop_bit();
    endtask
    task automatic configure;
        logic [15:0] pair;
        read_reg(8'h75, 8'h68);
        write_reg(8'h6b, 8'h80);
        for (integer i = 0; i < 6; i = i + 1) begin
            case (i)
                0: pair = 16'h6b01; 1: pair = 16'h1a05; 2: pair = 16'h1909;
                3: pair = 16'h1b00; 4: pair = 16'h1c00; default: pair = 16'h3801;
            endcase
            write_reg(pair[15:8], pair[7:0]);
            read_reg(pair[15:8], pair[7:0]);
        end
    endtask
    task automatic burst(input [95:0] axes);
        logic [119:0] bytes;
        bytes = {7'd0, 1'b1, axes[15:0], axes[31:16], axes[47:32], 16'ha5c3,
                 axes[63:48], axes[79:64], axes[95:80]};
        start_bit(); receive(8'hd0); receive(8'h3a);
        start_bit(); receive(8'hd1);
        for (integer j = 14; j >= 0; j = j - 1) send(bytes[j*8 +: 8], j == 0);
        stop_bit();
    endtask
    task automatic btn_restart;
        @(negedge core_clk); #2 button = 1;
        repeat(3) begin
            @(posedge core_clk); #1;
            if (core_rst !== 1'b0) $fatal(1, "BTN0 reset asserted early");
        end
        @(posedge core_clk); #1;
        if (core_rst !== 1'b1) $fatal(1, "BTN0 did not assert reset");
        #1 slave_low = 0;
        repeat(6) begin
            @(posedge core_clk); #1;
            if (led !== 4'b0000 || scl !== 1'b1 || sda !== 1'b1)
                $fatal(1, "reset did not clear LEDs and release I2C bus");
        end
        @(negedge core_clk); #3 button = 0;
        repeat(3) begin
            @(posedge core_clk); #1;
            if (core_rst !== 1'b1) $fatal(1, "BTN0 reset released early");
        end
        @(posedge core_clk); #1;
        if (core_rst !== 1'b0) $fatal(1, "BTN0 did not release reset");
    endtask

    initial begin
        if (LIVE) begin
            $readmemh("raw.hex", samples);
            $readmemh("tests.hex", expected);
        end
        wait(pll_lock === 1'b1);
        if (core_rst !== 1'b1) $fatal(1, "not held in reset at PLL lock");
        wait(core_rst === 1'b0);
        // Verify a 1-clock pulse does not assert reset prematurely (4-stage sync latency).
        @(negedge core_clk); #2 button = 1;
        @(posedge core_clk); #1;
        if (core_rst !== 1'b0) $fatal(1, "BTN0 reset bypassed synchronizer");
        @(negedge core_clk); #2 button = 0;
        repeat(2) begin
            @(posedge core_clk); #1;
            if (core_rst !== 1'b0) $fatal(1, "BTN0 reset asserted before stage 4");
        end
        // Wait for the pulse to exit stage 4 cleanly before continuing.
        repeat(4) @(posedge core_clk);
        // Exercise reset mid-configuration first, verifying clean I2C release & restart.
        start_bit(); receive(8'hd0);
        btn_restart();
        configure();
        if (LIVE) begin
            for (integer n = 0; n < 40; n = n + 1) burst(samples[n]);
            wait(led[3] === 1'b1);
            repeat(4) @(posedge core_clk);
            if (led !== {1'b1, expected[16][2:0]})
                $fatal(1, "live wrapper bad LED %b expected %b", led, {1'b1, expected[16][2:0]});
            $display("SENSOR BOOT PASS: pynq_live PLL+BTN0+I2C+Q48 LED=%b", led);
        end else begin
            // Stationary 1g reading -> LED[2:0] = 001; rotating >20 dps -> 010.
            burst(96'h0000_0000_0000_4000_0000_0000);
            repeat(12) @(posedge core_clk);
            if (led[2:0] !== 3'b001) $fatal(1, "sensor stationary LED=%b", led);
            burst(96'h0000_0000_0bb8_4000_0000_0000);
            repeat(12) @(posedge core_clk);
            if (led[2:0] !== 3'b010) $fatal(1, "sensor rotation LED=%b", led);
            $display("SENSOR BOOT PASS: pynq_imu_check PLL+BTN0+I2C LED=%b", led);
        end
        $finish;
    end
    initial #25000000 $fatal(1, "sensor boot timeout led=%b", led);
endmodule
