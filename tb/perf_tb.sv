`timescale 1ns/1ps
module perf_tb;
    logic clk=0, reset=1, i_ready=0, d_ready=0;
    always #5 clk=~clk;
    wire [31:0] pc;
    wire fetch, valid, halted, fault;
    logic [31:0] rom [0:15];
    rv32_core #(.PIPELINED_DOT4(1), .USE_DSP(1), .PERF_COUNTERS(1)) dut(
        .clk(clk), .reset(reset), .pc(pc), .fetch(fetch),
        .i_ready(i_ready), .i_data(rom[pc[5:2]]), .d_valid(valid),
        .d_addr(), .d_wdata(), .d_wstrb(), .d_ready(d_ready),
        .d_rdata(32'h01010101), .halted(halted), .fault(fault));

    task automatic illegal(input logic [31:0] word);
        begin
            reset=1;
            rom[0]=word;
            @(negedge clk);
            if (dut.perf.counters.retired !== 0 || dut.perf.counters.cycles !== 0 ||
                dut.perf.counters.dots !== 0 || dut.perf.counters.fetch_stalls !== 0 ||
                dut.perf.counters.data_stalls !== 0 || dut.perf.counters.dot_stalls !== 0)
                $fatal(1,"reset left live counters");
            reset=0;
            repeat (2) @(negedge clk);
            if (halted !== 1 || fault !== 1 || dut.perf.counters.retired !== 0)
                $fatal(1,"unexpected CSR access %h",word);
        end
    endtask

    initial begin
        rom[0]=32'h00002083; // lw x1,0(x0)
        rom[1]=32'h0010810b; // dot4 x2,x1,x1
        for (integer k=0; k<6; k=k+1)
            rom[2+k]=32'hcc002073 | (k<<20) | ((3+k)<<7);
        rom[8]=32'h00202023; // sw x2,0(x0)
        rom[9]=32'h0ff0000f; // fence
        rom[10]=32'h00100073;
        repeat (2) @(negedge clk);
        reset=0;
        repeat (3) @(negedge clk);
        i_ready=1;
        @(negedge clk);
        repeat (5) begin
            if (valid !== 1) $fatal(1,"missing load");
            @(negedge clk);
        end
        d_ready=1;
        repeat (25) @(negedge clk); // includes two halted clocks
        if (halted !== 1 || fault !== 0 || pc !== 40 ||
            dut.rf.regs[2] !== 4 || dut.rf.regs[3] !== 15 ||
            dut.rf.regs[4] !== 3 || dut.rf.regs[5] !== 1 ||
            dut.rf.regs[6] !== 3 || dut.rf.regs[7] !== 5 || dut.rf.regs[8] !== 2 ||
            dut.perf.counters.cycles !== 32 || dut.perf.counters.retired !== 10)
            $fatal(1,"incorrect performance counts");
        illegal(32'hcc0010f3); // CSRRW
        illegal(32'hcc00a0f3); // CSRRS with nonzero rs1
        illegal(32'hcc6020f3); // undefined counter
        $display("PERF PASS: six CSR reads, stalls, freeze, reset and access faults");
        $finish;
    end
endmodule
