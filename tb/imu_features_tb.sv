`timescale 1ns/1ps
module imu_features_tb #(parameter VECTORS=48, parameter bit USE_CUT_ROM=0);
    logic clk=0, reset=1, valid=0, take=0;
    always #5 clk=~clk;
    wire ready, done;
    wire [191:0] features;
    logic [95:0] samples [0:40*VECTORS-1], row;
    logic [31:0] expected [0:17*VECTORS-1];
    // A synthesized netlist has already elaborated the Q48 default.
`ifdef POST_SYNTH
    imu_features
`else
    imu_features #(.USE_CUT_ROM(USE_CUT_ROM))
`endif
        dut(clk,reset,valid,ready,row,done,take,features);
    integer cycles=0, last, lat, exp_lat;
    always @(posedge clk) begin
        cycles <= cycles + 1;
        if (cycles > (VECTORS+5)*4000) $fatal(1,"feature timeout");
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
        exp_lat = 0;
        for (integer k=0;k<VECTORS;k=k+1) begin
            feed(k*40,40);
            while (!done) @(negedge clk);
            lat = cycles - last;
            if (USE_CUT_ROM && lat != 469) $fatal(1,"unexpected ROM latency %d",lat);
            if (k == 0) exp_lat = lat;
            else if (lat != exp_lat) $fatal(1,"variable latency %d vs %d",lat,exp_lat);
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
        $display("FEATURE PASS: %0d windows, %0d bytes, USE_CUT_ROM=%0d, %0d clocks including last sample edge",
                 VECTORS,VECTORS*24,USE_CUT_ROM,exp_lat);
        $finish;
    end
endmodule
