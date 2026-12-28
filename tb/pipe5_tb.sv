`timescale 1ns/1ps
// Supply instructions in program order. Check the fetch address independently
// of the WB stream since multiple instructions can be in flight.
module pipe5_tb #(parameter OVERLAP_DOT4=0);
    logic clk=0, reset=1, ready=0, accept=0;
    always #5 clk=~clk;
    logic [31:0] word;
    wire [31:0] pc, addr, wd;
    wire [3:0] strb;
    wire fetch, valid, halted, fault;
    rv32_pipe5 #(.OVERLAP_DOT4(OVERLAP_DOT4))
        dut(clk,reset,pc,fetch,ready,word,valid,addr,wd,strb,accept,
                   32'hffffffff,halted,fault);

    localparam N=4128;
    logic [31:0] insn[0:N], next_pc[0:N], value[0:N];
    logic writes[0:N];
    logic [4:0] dest[0:N];
    integer fd, sent=0, retired=0, cycles=0, stores=0;
    logic tracing=1, stalled=0;
    logic [31:0] stalled_pc;

    always @(posedge clk) begin
        cycles <= cycles+1;
        if (cycles > 30000) $fatal(1,"pipe5 timeout");
        if (OVERLAP_DOT4 && !reset && dut.dot_valid !== (dut.mem_v && dut.mem_dot))
            $fatal(1,"result out of phase with stalled MEM");
        if (!reset && stalled && (fetch !== 1 || pc !== stalled_pc))
            $fatal(1,"fetch withdrawn under backpressure");
        stalled <= fetch && !ready;
        stalled_pc <= pc;
        if (valid && accept && |strb) stores <= stores+1;
        if (tracing && !reset) begin
            if (valid !== 0 || fault !== 0) $fatal(1,"unexpected bus request or trap");
            if (fetch && ready) begin
                if (sent>N || pc !== (sent==0 ? 0 : next_pc[sent-1]))
                    $fatal(1,"bad fetch step=%d pc=%h",sent,pc);
                sent <= sent+1;
            end
            if (dut.wb_v) begin
                if (retired>=N || dut.wb_write !== writes[retired] ||
                    (writes[retired] && (dut.wb_rd !== dest[retired] ||
                                         dut.wb_result !== value[retired])))
                    $fatal(1,"bad retirement step=%d insn=%h rd=%d data=%h",
                           retired,insn[retired],dut.wb_rd,dut.wb_result);
                retired <= retired+1;
            end
        end
    end

    initial begin
        fd=$fopen("build/trace.txt","r");
        if (!fd) $fatal(1,"missing trace");
        for (integer i=0; i<N; i=i+1)
            if ($fscanf(fd,"%h %h %h %h %h\n",insn[i],next_pc[i],writes[i],dest[i],value[i]) != 5)
                $fatal(1,"bad trace row");
        $fclose(fd);
        insn[N]=32'h00100073;
        repeat (2) @(negedge clk);
        reset=0;
        while (halted !== 1) begin
            ready=(cycles%5 != 0 && cycles%7 != 0);
            word=ready ? insn[sent] : 'x;
            @(negedge clk);
        end
        if (sent != N+1 || retired != N || pc !== next_pc[N-1] || fault !== 0)
            $fatal(1,"trace did not drain");
        tracing=0;
        $display("PIPE5 TRACE PASS: %0d steps",retired);

        // Cancel a pending store with a dependent DOT4 right behind it.
        for (integer cancel=1; cancel>=0; cancel=cancel-1) begin
            reset=1;
            @(negedge clk);
            reset=0;
            ready=1;
            accept=0;
            while (valid !== 1) begin
                case (pc)
                    0: word=32'hfff00093; // li x1,-1
                    4: word=32'h00102423; // sw x1,8(x0)
                    8: word=32'h0010808b; // dot4 x1,x1,x1
                    12: word=32'h0010808b;
                    default: word=32'h00100073;
                endcase
                @(negedge clk);
            end
            repeat (12) begin
                word=(pc==8 || pc==12) ? 32'h0010808b : 32'h00100073;
                if (valid !== 1 || addr !== 8 || wd !== 32'hffffffff || strb !== 15)
                    $fatal(1,"unstable store");
                @(negedge clk);
            end
            accept=1;
            reset=cancel;
            @(negedge clk);
            if (cancel) begin
                if (stores != 0 || valid !== 0 || pc !== 0 || dut.wb_write !== 0)
                    $fatal(1,"store survived reset");
            end else begin
                while (halted !== 1) begin
                    word=pc==12 ? 32'h0010808b : 32'h00100073;
                    @(negedge clk);
                end
                if (fault !== 0 || stores != 1 || pc !== 16 || dut.rf.regs[1] !== 16)
                    $fatal(1,"store or DOT4 interlock failed");
            end
        end
        $display("PIPE5 BUS PASS: fetch stability, stalled store, reset and dependent DOT4");
        $finish;
    end
endmodule
