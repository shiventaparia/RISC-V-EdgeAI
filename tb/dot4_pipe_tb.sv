`timescale 1ns/1ps
module dot4_pipe_tb;
    logic clk=0, reset=1, valid=0;
    logic [31:0] a, b;
    wire lut_valid, dsp_valid;
    wire signed [31:0] lut_y, dsp_y;
    always #5 clk=~clk;
    dot4_pipe #(.USE_DSP(0)) lut(clk,reset,valid,a,b,lut_valid,lut_y);
    dot4_pipe #(.USE_DSP(1)) dsp(clk,reset,valid,a,b,dsp_valid,dsp_y);

    function automatic integer lane(input integer word);
        lane = (word & 255) - ((word & 128) ? 256 : 0);
    endfunction

    integer expected, checked=0;
    logic pending=0;
    task automatic step(input logic rst, en, input logic [31:0] x, w);
        begin
            reset=rst; valid=en; a=x; b=w;
            @(negedge clk);
            if (lut_valid !== (pending && !rst) || dsp_valid !== lut_valid)
                $fatal(1,"valid mismatch at %t",$time);
            if (lut_valid) begin
                if (lut_y !== expected || dsp_y !== expected)
                    $fatal(1,"expected %d, got %d and %d",expected,lut_y,dsp_y);
                checked=checked+1;
            end
            pending=en && !rst;
            expected=0;
            for (integer k=0; k<4; k=k+1)
                expected=expected+lane(x>>(8*k))*lane(w>>(8*k));
        end
    endtask

    initial begin
        step(1,0,0,0);
        step(0,1,1,1);
        step(1,1,2,2); // flush previous and reject current input
        step(0,0,'x,'x);
        step(0,1,32'h80808080,32'h80808080);
        step(0,1,32'h80808080,32'h7f7f7f7f);
        for (integer i=0; i<4096; i=i+1) begin
            if (i%13==0) step(0,0,'x,'x);
            step(0,1,$urandom,$urandom);
        end
        step(0,0,0,0);
        step(0,0,0,0);
        if (checked != 4098) $fatal(1,"dropped or duplicated result");
        $display("PIPE PASS: %0d signed results per configuration",checked);
        $finish;
    end
endmodule
