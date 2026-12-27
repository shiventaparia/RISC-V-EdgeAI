`timescale 1ns/1ps
module core_tb;
    logic clk = 0, reset = 1;
    always #5 clk = ~clk;
    integer cycles = 0, writes = 0, i, j, refsum;
    logic [31:0] rom [0:31], ram [0:31];
    wire [31:0] pc, addr, wd;
    wire fetch, valid, halted, fault;
    wire [3:0] strobe;
    wire ir_ready = cycles % 3 != 0;
    wire ready = cycles % 4 == 0;
    rv32_core dut(clk, reset, pc, fetch, ir_ready, rom[pc[6:2]],
        valid, addr, wd, strobe, ready, ram[addr[6:2]], halted, fault);

    always @(posedge clk) begin
        cycles <= cycles + 1;
        if (cycles > 1000) $fatal(1,"timeout pc=%h",pc);
        if (valid && ready && |strobe) begin
            writes <= writes + 1;
            for (integer k=0; k<4; k=k+1)
                if (strobe[k]) ram[addr[6:2]][k*8 +: 8] <= wd[k*8 +: 8];
        end
    end

    logic [31:0] x, y;
    wire signed [31:0] dot;
    dot4 unit_dot(x,y,dot);
    function automatic integer byte_value(input integer n);
        byte_value = (n & 255) - ((n & 128) ? 256 : 0);
    endfunction

    task automatic run_program(input logic expect_fault, input integer end_pc);
        begin
            reset = 1;
            repeat (2) @(negedge clk);
            reset = 0;
            while (halted !== 1) @(negedge clk);
            if (fault !== expect_fault || pc !== end_pc || valid !== 0 || fetch !== 0)
                $fatal(1,"unexpected halt pc=%h fault=%b",pc,fault);
        end
    endtask

    initial begin
        for (i=0; i<1024; i=i+1) begin
            x = $urandom;
            y = $urandom;
            if (i==0) begin x=32'h80808080; y=x; end
            if (i==1) begin x=32'h80808080; y=32'h7f7f7f7f; end
            refsum = 0;
            for (j=0; j<4; j=j+1)
                refsum = refsum + byte_value(x >> (8*j)) * byte_value(y >> (8*j));
            #1;
            if (dot !== refsum) $fatal(1,"dot4 %h %h got %d expected %d",x,y,dot,refsum);
        end
        // Two packed inputs and two packed weight words. Accumulate into x31.
        ram[0]=32'h04fd02fe; ram[1]=32'h80808080;
        ram[2]=32'h01020304; ram[3]=32'h80808080;
        rom[0]=32'h00100013; // addi x0,x0,1
        rom[1]=32'h00000f93; // li x31,0
        rom[2]=32'h00000093; // li x1,0
        rom[3]=32'h00800313; // li x6,8
        rom[4]=32'h0000a103; // lw x2,0(x1)
        rom[5]=32'h0080a183; // lw x3,8(x1)
        rom[6]=32'h0031020b; // dot4 x4,x2,x3
        rom[7]=32'h004f8fb3; // add x31,x31,x4
        rom[8]=32'h00408093; // addi x1,x1,4
        rom[9]=32'hfe60c6e3; // blt x1,x6,-20
        rom[10]=32'h01f02823; // sw x31,16(x0)
        rom[11]=32'hfff00293; // li x5,-1
        rom[12]=32'h00500aa3; // sb x5,21(x0)
        rom[13]=32'h00501b23; // sh x5,22(x0)
        rom[14]=32'h01504383; // lbu x7,21(x0)
        rom[15]=32'h01601403; // lh x8,22(x0)
        rom[16]=32'h008384b3; // add x9,x7,x8
        rom[17]=32'h00902c23; // sw x9,24(x0)
        rom[18]=32'h00100073;
        ram[5]=0;
        run_program(0,72);
        if (ram[4] !== 65532 || ram[5] !== 32'hffffff00 || ram[6] !== 254 || writes != 4)
            $fatal(1,"signature %h %h %h writes=%d",ram[4],ram[5],ram[6],writes);
        rom[0]=32'h00202123; // misaligned sw
        run_program(1,0);
        rom[0]=32'h02000033; // MUL is unsupported
        run_program(1,0);
        rom[0]=32'h0020006f; // misaligned JAL
        run_program(1,0);
        rom[0]=32'h00000073; // ECALL
        run_program(1,0);
        if (writes != 4) $fatal(1,"unexpected store");
        $display("PASS: DOT4 vectors, packed program, four fault cases");
        $finish;
    end
endmodule
