`timescale 1ns/1ps
module bus_tb;
    logic clk=0, reset=1, ready=0, accept=0;
    logic [31:0] insn=0, data=0;
    wire [31:0] pc, addr, wd;
    wire [3:0] strobe;
    wire fetch, valid, halted, fault;
    integer stores=0;
    always #5 clk=~clk;
    rv32_core dut(clk,reset,pc,fetch,ready,insn,valid,addr,wd,strobe,accept,data,halted,fault);
    always @(posedge clk) if (valid && accept && |strobe) stores <= stores+1;

    task automatic issue(input logic [31:0] word);
        begin
            if (fetch !== 1) $fatal(1,"expected fetch at %h",pc);
            insn=word;
            ready=1;
            @(negedge clk);
            ready=0;
            insn='x;
        end
    endtask

    initial begin
        repeat(2) @(negedge clk);
        reset=0;
        repeat(8) begin
            insn=$urandom;
            @(negedge clk);
            if (pc !== 0 || fetch !== 1 || valid !== 0) $fatal(1,"fetch stall");
        end
        issue(32'h00402083); // lw x1,4(x0)
        repeat(13) begin
            data=$urandom;
            if (valid !== 1 || addr !== 4 || strobe !== 0 || pc !== 0 || dut.we !== 0)
                $fatal(1,"load changed or wrote early");
            @(negedge clk);
        end
        data=32'h89abcdef;
        accept=1;
        @(negedge clk);
        accept=0;
        if (dut.rf.regs[1] !== data || pc !== 4) $fatal(1,"load writeback");
        issue(32'h00102423); // sw x1,8(x0)
        repeat(17) begin
            if (valid !== 1 || addr !== 8 || wd !== 32'h89abcdef || strobe !== 15 || pc !== 4)
                $fatal(1,"store changed under backpressure");
            @(negedge clk);
        end
        accept=1;
        @(negedge clk);
        accept=0;
        if (stores != 1 || pc !== 8) $fatal(1,"store count");
        issue(32'h00102423);
        reset=1;
        accept=1;
        #1;
        if (valid !== 0 || strobe !== 0) $fatal(1,"store survived reset");
        @(negedge clk);
        reset=0;
        #1;
        if (pc !== 0 || stores != 1) $fatal(1,"reset side effect");
        issue(32'h0000100b); // reserved custom funct3
        @(negedge clk);
        if (halted !== 1 || fault !== 1 || pc !== 0) $fatal(1,"reserved DOT4 accepted");
        $display("BUS PASS: fetch/load/store stalls, reset cancellation, reserved encoding");
        $finish;
    end
    initial #2000 $fatal(1,"timeout");
endmodule
