`timescale 1ns/1ps
module imu_features_tb #(parameter VECTORS=48);
    logic clk=0, reset=1, valid=0, take=0;
    always #5 clk=~clk;
    wire ready, done;
    wire [191:0] features;
    logic [95:0] samples [0:40*VECTORS-1], row;
    logic [31:0] expected [0:17*VECTORS-1];
    imu_features dut(clk,reset,valid,ready,row,done,take,features);
    integer cycles=0, last;
    always @(posedge clk) begin
        cycles <= cycles + 1;
        if (cycles > (VECTORS+5)*1600) $fatal(1,"feature timeout");
    end
    task automatic feed(input integer base, input integer n);
        for (integer i=0;i<n;i=i+1) begin
            repeat (i%3) @(negedge clk);
            valid=1;
            row=samples[base+i];
            while (!ready) begin
                if (done) $fatal(1,"early output");
                @(negedge clk);
            end
            last=cycles;
            @(negedge clk);
            valid=0;
            row='x;
        end
    endtask

    task automatic clear;
        reset=1;
        repeat (3) @(negedge clk);
        if (done || ready) $fatal(1,"transfer during reset");
        reset=0;
        @(negedge clk);
    endtask

    initial begin
        $readmemh("raw.hex",samples);
        $readmemh("tests.hex",expected);
        clear();
        feed(40,39);
        clear();
        feed(40,40);
        repeat(93) @(negedge clk);
        clear();
        feed(40,40);
        wait(done);
        clear();
        for (integer k=0;k<VECTORS;k=k+1) begin
            feed(k*40,40);
            while (!done) @(negedge clk);
            if (cycles-last != 469) $fatal(1,"unexpected latency %d",cycles-last);
            repeat (1+k%7) begin
                @(negedge clk);
                if (!done || ready) $fatal(1,"output not held");
                for (integer j=0;j<6;j=j+1)
                    if (features[32*j +: 32] !== expected[k*17+j])
                        $fatal(1,"window %0d word %0d got %h want %h",
                               k,j,features[32*j +: 32],expected[k*17+j]);
            end
            take=1;
            @(negedge clk);
            take=0;
            if (done || !ready) $fatal(1,"handshake");
        end
        $display("FEATURE PASS: %0d windows, %0d bytes, 469 clocks including last sample edge",
                 VECTORS,VECTORS*24);
        $finish;
    end
endmodule
