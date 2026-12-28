// PL-only PYNQ-Z2 demo. The Ethernet PHY supplies the 125 MHz reference.
module pynq_clock (
    input wire clk125, btn0, output wire clk, reset
);
    wire feedback, fb, raw_clk, locked;
    PLLE2_BASE #(
        .CLKIN1_PERIOD(8.0), .DIVCLK_DIVIDE(1),
        .CLKFBOUT_MULT(8), .CLKOUT0_DIVIDE(10)
    ) pll(
        .CLKIN1(clk125), .CLKFBIN(fb), .CLKFBOUT(feedback),
        .CLKOUT0(raw_clk), .LOCKED(locked), .PWRDWN(1'b0), .RST(1'b0)
    );
    BUFG fb_buffer(.I(feedback), .O(fb));
    BUFG core_buffer(.I(raw_clk), .O(clk));
    (* ASYNC_REG = "TRUE" *) logic [3:0] startup = 4'hf;
    always_ff @(posedge clk)
        startup <= {startup[2:0], btn0 || !locked};
    assign reset = startup[3];
endmodule

module pynq_z2 #(parameter bit FAST = 0, SELFTEST = 0) (
    input wire clk125, btn0, output wire [3:0] led
);
    wire clk, reset;
    pynq_clock source(clk125,btn0,clk,reset);
    har_system #(.OVERLAP_DOT4(FAST), .FAST_FETCH(FAST), .SELFTEST(SELFTEST))
        demo(.clk(clk), .reset(reset), .led(led),
             .load_input(1'b0), .input_word(3'd0), .input_data(32'd0));
endmodule
