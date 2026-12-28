`timescale 1ns/1ps
module live_classifier_tb #(parameter VECTORS=48, parameter bit USE_CUT_ROM=0);
    logic clk=0, reset=1, window_clear=0, valid=0;
    always #5 clk=~clk;
    wire ready, done, fault;
    wire [2:0] prediction;
    logic [95:0] samples [0:40*VECTORS-1], row;
    logic [31:0] expected [0:17*VECTORS-1];
    live_classifier #(.USE_CUT_ROM(USE_CUT_ROM))
        dut(clk,reset,window_clear,valid,ready,row,done,prediction,fault);
    integer cycles=0, last, latency, shortest=99999, longest=0;
    always @(posedge clk) begin
        cycles <= cycles + 1;
        if (cycles > (VECTORS+5)*8000) $fatal(1,"classifier timeout");
    end
    task automatic feed(input integer base);
        for (integer i=0;i<40;i=i+1) begin
            while (!ready) @(negedge clk);
            valid=1;
            row=samples[base+i];
            last=cycles;
            @(negedge clk);
            valid=0;
        end
    endtask

    task automatic clear;
        reset=1;
        window_clear=0;
        repeat(3) @(negedge clk);
        if (done || fault) $fatal(1,"unexpected response during reset");
        reset=0;
        @(negedge clk);
    endtask

    initial begin
        $readmemh("raw.hex",samples);
        $readmemh("tests.hex",expected);
        clear();
        feed(40);
        wait(dut.word_index == 3);
        @(negedge clk);
        clear();
        feed(40);
        wait(dut.elapsed == 300);
        @(negedge clk);
        clear();
        for (integer k=0;k<VECTORS;k=k+1) begin
            feed(k*40);
            while (!done && !fault) @(negedge clk);
            if (fault || prediction !== expected[k*17+16][2:0])
                $fatal(1,"classification failed at %d",k);
            for (integer j=0;j<17;j=j+1)
                if (dut.system_i.ram[j] !== expected[k*17+j])
                    $fatal(1,"window %0d word %0d mismatch",k,j);
            latency=cycles-last;
            if (latency<shortest) shortest=latency;
            if (latency>longest) longest=latency;
            @(negedge clk);
            if (done) $fatal(1,"duplicate result");
        end
        // Suppress instruction responses to check the local watchdog.
        force dut.system_i.i_ready=0;
        feed(0);
        wait(fault || done);
        if (done) $fatal(1,"watchdog failed");
        release dut.system_i.i_ready;
        // Verify sensor window_clear does NOT silently clear a latched CPU fault.
        window_clear=1;
        repeat(4) @(negedge clk);
        window_clear=0;
        repeat(4) @(negedge clk);
        if (!fault) $fatal(1,"window_clear erroneously cleared latched CPU fault");
        clear();
        $display("LIVE CPU PASS: %0d windows, USE_CUT_ROM=%0d, %0d..%0d clocks including final sample edge",
                 VECTORS,USE_CUT_ROM,shortest,longest);
        $finish;
    end
endmodule
