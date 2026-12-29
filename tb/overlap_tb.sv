`timescale 1ns/1ps
// Exercise consecutive DOT4 issues, writeback bypass and cancellation with
// multiple in-flight arithmetic instructions. Compute expectations at fetch.
module overlap_tb #(parameter USE_DSP=1, DOT_ACC=0);
    logic clk=0, reset=1, ready=0;
    always #5 clk=~clk;
    wire [31:0] pc;
    wire fetch, valid, halted, fault;
    logic [31:0] word;
    rv32_pipe5 #(.USE_DSP(USE_DSP), .OVERLAP_DOT4(1), .DOT_ACC(DOT_ACC)) dut(
        .clk(clk), .reset(reset), .pc(pc), .fetch(fetch), .i_ready(ready),
        .i_data(word), .d_valid(valid), .d_ready(1'b0), .d_rdata(32'b0),
        .d_wdata(), .d_wstrb(), .d_addr(), .halted(halted), .fault(fault));

    localparam N = 4096;
    logic [31:0] rom[0:N], regs[0:31], values[0:N-1];
    logic [4:0] dest[0:N-1];
    integer sent, retired, issued, streak, longest, expected_issues;
    logic [31:0] lhs, rhs, result, running_sum;
    integer seed=6050;
    function automatic integer lane(input integer x);
        lane = (x & 255) - ((x & 128) ? 256 : 0);
    endfunction

    always @(posedge clk) begin
        if (reset) begin
            sent=0; retired=0; issued=0; streak=0; longest=0; expected_issues=0;
            regs[0]=0;
            running_sum=0;
            if (dut.wb_write !== 0 || dut.issue !== 0) $fatal(1,"side effect on reset");
        end else begin
            if (valid !== 0 || fault !== 0) $fatal(1,"unexpected transaction or fault");
            if (dut.dot_valid !== (dut.mem_v && dut.mem_dot))
                $fatal(1,"result out of phase with MEM");
            if (dut.issue) begin
                issued=issued+1;
                streak=streak+1;
                if (streak>longest) longest=streak;
            end else streak=0;
            if (dut.wb_v) begin
                if (retired>=sent || dut.wb_write !== (dest[retired]!=0) ||
                    (dest[retired]!=0 && (dut.wb_rd !== dest[retired] ||
                                          dut.wb_result !== values[retired])))
                    $fatal(1,"retire %0d insn=%h got x%0d=%h expected x%0d=%h",
                           retired,rom[retired],dut.wb_rd,dut.wb_result,dest[retired],values[retired]);
                retired=retired+1;
            end
            if (fetch && ready) begin
                if (pc !== 4*sent || word !== rom[sent]) $fatal(1,"fetch order");
                if (sent<N) begin
                    lhs=regs[word[19:15]];
                    rhs=regs[word[24:20]];
                    case (word[6:0])
                        7'h37: result={word[31:12],12'b0};
                        7'h33: result=lhs+rhs;
                        7'h0b: begin
                            result=word[12] ? running_sum : 0;
                            for (integer k=0;k<4;k=k+1)
                                result=result+lane(lhs>>(8*k))*lane(rhs>>(8*k));
                            running_sum=result;
                            expected_issues=expected_issues+1;
                        end
                        default: $fatal(1,"unsupported test instruction");
                    endcase
                    dest[sent]=word[11:7];
                    values[sent]=result;
                    if (dest[sent]!=0) regs[dest[sent]]=result;
                end
                sent=sent+1;
            end
        end
    end

    initial begin
        for (integer i=0;i<31;i=i+1)
            rom[i]=($random(seed) & 32'hfffff000) | ((i+1)<<7) | 7'h37;
        // Reserve x1 and x2 for sixteen independent leading products.
        for (integer i=31;i<47;i=i+1)
            rom[i]=32'h0020800b | ((i-28)<<7);
        for (integer i=47;i<N;i=i+1) begin
            rom[i]=($random(seed) & 32'h01ff8f80) | (i%3==0 ? 7'h33 : 7'h0b);
            if (i%4==0) rom[i][19:15]=rom[i-1][11:7];
            if (i%5==0) rom[i][24:20]=rom[i-2][11:7];
            if (i%7==0) rom[i][11:7]=rom[i-1][11:7];
            if (i%16==0) rom[i][11:7]=0;
            if (i%13==0) rom[i]=($random(seed) & 32'hfffff000) | 32'hb7;
        end
        if (DOT_ACC) begin
            for (integer i=31;i<N;i=i+1)
                if (rom[i][6:0]==7'h0b) rom[i][12]=i%17!=0;
        end
        rom[N]=32'h00100073;
        repeat(2) @(negedge clk);
        reset=0;
        for (integer pass=0;pass<2;pass=pass+1) begin
            while (!halted && (pass==1 || streak<5)) begin
                ready = sent<48 || ($random(seed)&3)!=0;
                word = ready ? rom[sent] : 'x;
                @(negedge clk);
            end
            if (pass==0) begin
                if (streak!=5) $fatal(1,"did not fill pipeline before reset");
                reset=1;
                @(negedge clk);
                reset=0;
            end
        end
        if (sent!=N+1 || retired!=N || issued!=expected_issues || longest<16 ||
            fault!==0 || pc!==4*N) $fatal(1,"stream count or final state");
        $display("OVERLAP PASS: DSP=%0d retired=%0d dots=%0d longest burst=%0d",
                 USE_DSP,retired,issued,longest);
        $finish;
    end
    initial #400000 $fatal(1,"overlap timeout");
endmodule
