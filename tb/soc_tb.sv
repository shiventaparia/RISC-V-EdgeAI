`timescale 1ns/1ps
// Two synthetic feature windows without CPU reset. Tests the interface,
// not the full trained classifier.
// external IRQ + MRET, MMIO feature reads, DOT4, Zicntr CSRs, LED + UART TX.
module soc_tb #(parameter bit ACK_PUSH = 0);
    localparam integer CPBIT = 8;
    logic clk = 0, reset = 1, push = 0;
    logic [191:0] feats = 192'd0;
    wire [3:0] led;
    wire tx, halted, fault;
    always #5 clk = ~clk;

    edgeai_soc #(
`ifdef C_FIRMWARE
        .ROM_FILE("build/soc_c/soc_prog.hex"),
        .RAM_FILE("build/soc_c/soc_data.hex"),
`else
        .ROM_FILE("build/soc/soc_prog.hex"),
        .RAM_FILE("build/soc/soc_data.hex"),
`endif
        .UART_CLKS_PER_BIT(CPBIT)
    ) dut(clk, reset, push, feats, led, tx, halted, fault);

    // Decode 8N1 UART frames independently from uart_tx_pin.
    logic [7:0] rx_bytes [0:7];
    integer rx_cnt = 0;
    initial begin
        forever begin
            @(negedge tx);
            if (!reset) begin
                repeat (CPBIT / 2) @(posedge clk);
                if (tx !== 1'b0) $fatal(1, "UART false start bit");
                for (integer b = 0; b < 8; b = b + 1) begin
                    repeat (CPBIT) @(posedge clk);
                    rx_bytes[rx_cnt][b] = tx;
                end
                repeat (CPBIT) @(posedge clk);
                if (tx !== 1'b1) $fatal(1, "UART missing stop bit");
                rx_cnt = rx_cnt + 1;
            end
        end
    end

    initial begin
        repeat (3) @(negedge clk);
        reset = 0;
        repeat (40) @(negedge clk);
        // Window 0: byte sum = (1+2+3+4) + (-1+0+0+0) = 9 -> cls 1 ('1', LED 1001)
        feats = {128'd0, 32'h0000_00ff, 32'h0403_0201};
        push = 1; @(negedge clk); push = 0;
        if (ACK_PUSH) begin
            // Replace the input on exactly the edge that clears the old IRQ.
            do @(negedge clk); while (!(dut.is_write && dut.d_addr == 32'h1000_0008));
        end else begin
            wait (led == 4'b1001 && rx_cnt == 1);
            repeat (40) @(negedge clk);
        end
        // Window 1 WITHOUT resetting the CPU: byte sum = (2+2+1+0)+(0+0+0+0)=5 -> cls 5 ('5', LED 1101)
        feats = {128'd0, 32'h0000_0000, 32'h0001_0202};
        push = 1; @(negedge clk); push = 0;
        wait (halted === 1'b1);
        wait (rx_cnt == 2);
        if (rx_bytes[0] !== 8'h31) $fatal(1, "UART win0 got %h exp 31", rx_bytes[0]);
        if (fault !== 1'b0 || led !== 4'b1101) $fatal(1, "SoC bad finish fault=%b led=%b", fault, led);
        if (rx_bytes[1] !== 8'h35) $fatal(1, "UART win1 got %h exp 35", rx_bytes[1]);
        if ((^dut.ram[0]) === 1'bx || (^dut.ram[1]) === 1'bx ||
            dut.ram[0] == 0 || dut.ram[1] == 0 || dut.ram[0] < dut.ram[1])
            $fatal(1, "Missing or invalid mcycle/minstret");
        $display("SOC PASS: 2 windows zero-reset IRQ/MRET, UART='%c%c', mcycle=%0d minstret=%0d",
                 rx_bytes[0], rx_bytes[1], dut.ram[0], dut.ram[1]);
        $finish;
    end
    initial #50000 $fatal(1, "soc_tb timeout led=%b rx_cnt=%0d pc=%h", led, rx_cnt, dut.pc);
endmodule
