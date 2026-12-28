`timescale 1ns/1ps
// Feed one instruction per trace row. The Python model supplies the next PC
// and architectural write. The existing program bench covers memory traffic.
module trace_tb #(parameter PIPELINED_DOT4=0, USE_DSP=0, PERF_COUNTERS=0);
    logic clk=0, reset=1, ready=0;
    always #5 clk = ~clk;
    logic [31:0] word, expected_pc, expected_data;
    logic [4:0] rd;
    logic writes;
    wire [31:0] pc;
    wire fetch, mem, halted, fault;
    integer fd, count=0, fields;
    rv32_core #(.PIPELINED_DOT4(PIPELINED_DOT4), .USE_DSP(USE_DSP), .PERF_COUNTERS(PERF_COUNTERS))
        dut(.clk(clk), .reset(reset), .pc(pc), .fetch(fetch),
        .i_ready(ready), .i_data(word), .d_valid(mem), .d_ready(1'b0),
        .d_rdata(32'd0), .halted(halted), .fault(fault),
        .d_addr(), .d_wdata(), .d_wstrb());

    initial begin
        fd = $fopen("build/trace.txt","r");
        if (!fd) $fatal(1,"Missing trace");
        repeat (2) @(negedge clk);
        reset=0;
        #1;
        if (pc !== 0) $fatal(1,"reset PC");
        while (!$feof(fd)) begin
            fields=$fscanf(fd,"%h %h %h %h %h\n",word,expected_pc,writes,rd,expected_data);
            if (fields != 5) $fatal(1,"bad trace row %0d",count);
            if (fetch !== 1) $fatal(1,"fetch missing at %0d",count);
            ready=1;
            @(negedge clk);
            ready=0;
            if (mem !== 0 || fetch !== 0 || (dut.we && dut.ir[11:7]!=0) !== writes ||
                (writes && (dut.ir[11:7] !== rd || dut.result !== expected_data)))
                $fatal(1,"step=%0d instruction=%h expected x%0d=%h got %h",count,word,rd,expected_data,dut.result);
            @(negedge clk);
            if (halted !== 0 || fault !== 0 || pc !== expected_pc ||
                (writes && dut.rf.regs[rd] !== expected_data))
                $fatal(1,"step=%0d instruction=%h expected pc=%h got %h",count,word,expected_pc,pc);
            count=count+1;
        end
        $fclose(fd);
        if (count != 4128) $fatal(1,"incomplete trace");
        $display("TRACE PASS: %0d steps",count);
        $finish;
    end
endmodule
