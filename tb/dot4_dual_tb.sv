`timescale 1ns/1ps
module dot4_dual_tb;
    logic clk=0, reset=1, valid=0;
    logic [31:0] x, wa, wb;
    wire out_valid;
    wire signed [31:0] ya, yb;
    always #5 clk = ~clk;
    dot4_dual_dsp #(.USE_DSP(1)) dut(clk, reset, valid, x, wa, wb, out_valid, ya, yb);

    function automatic integer s8(input integer w);
        s8 = (w & 255) - ((w & 128) ? 256 : 0);
    endfunction

    integer exp_a, exp_b, checked=0;
    logic pend=0;
    task automatic step(input logic rst, en, input logic [31:0] vx, vwa, vwb);
        begin
            reset=rst; valid=en; x=vx; wa=vwa; wb=vwb;
            @(negedge clk);
            if (out_valid !== (pend && !rst)) $fatal(1,"dual valid mismatch");
            if (out_valid) begin
                if (ya !== exp_a || yb !== exp_b)
                    $fatal(1,"dual mismatch: got (%0d,%0d) exp (%0d,%0d)",ya,yb,exp_a,exp_b);
                checked = checked + 1;
            end
            pend = en && !rst;
            exp_a = 0; exp_b = 0;
            for (integer k=0; k<4; k=k+1) begin
                exp_a = exp_a + s8(vx>>(8*k)) * s8(vwa>>(8*k));
                exp_b = exp_b + s8(vx>>(8*k)) * s8(vwb>>(8*k));
            end
        end
    endtask

    initial begin
        step(1,0,0,0,0);
        // Signed extremes causing borrow from low lane into high lane!
        step(0,1,32'h80808080,32'h7f7f7f7f,32'h80808080); // a=-65024, b=+65536
        step(0,1,32'h80808080,32'h80808080,32'h7f7f7f7f); // a=+65536, b=-65024
        step(0,1,32'h7f7f7f7f,32'h80808080,32'h7f7f7f7f); // a=-65024, b=+64516
        step(0,1,32'h0102fffe,32'hff807f01,32'h807f01ff);
        for (integer i=0; i<4096; i=i+1)
            step(0,1,$urandom,$urandom,$urandom);
        step(0,0,0,0,0);
        step(0,0,0,0,0);
        if (checked != 4100) $fatal(1,"dual count mismatch %0d",checked);
        $display("DOT4 DUAL DSP PASS: %0d dual-neuron (8-MAC/4-DSP) results verified",checked);
        $finish;
    end
endmodule
