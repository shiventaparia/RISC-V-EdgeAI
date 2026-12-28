`timescale 1ns/1ps
module har_tb #(parameter PIPE5=1, VECTORS=12);
    logic clk=0, reset=1;
    always #5 clk=~clk;
    logic [31:0] rom[0:127], ram[0:255], tests[0:17*VECTORS-1];
    wire [31:0] pc, addr, wd;
    wire [3:0] strobe;
    wire fetch, valid, halted, fault;
    integer cycles=0, writes=0;
    wire i_ready=cycles%5 != 1;
    wire d_ready=cycles%4 != 2;
    if (PIPE5) begin : five
        rv32_pipe5 cpu(clk,reset,pc,fetch,i_ready,rom[pc[8:2]],valid,addr,wd,strobe,
                       d_ready,ram[addr[9:2]],halted,fault);
    end else begin : two
        rv32_core #(.PIPELINED_DOT4(1), .USE_DSP(1), .PERF_COUNTERS(1))
            cpu(clk,reset,pc,fetch,i_ready,rom[pc[8:2]],valid,addr,wd,strobe,
                d_ready,ram[addr[9:2]],halted,fault);
    end

    always @(posedge clk) begin
        if (reset) begin
            cycles <= 0;
            writes <= 0;
        end else begin
            cycles <= cycles+1;
            if (cycles > 10000 || (fetch && pc>=512) || (valid && addr>=1024))
                $fatal(1,"timeout or address error at pc=%h",pc);
            if (valid && d_ready && |strobe) begin
                if (addr<24 || addr>64) $fatal(1,"store outside output buffers");
                writes <= writes+1;
                for (integer j=0; j<4; j=j+1)
                    if (strobe[j]) ram[addr[9:2]][j*8 +: 8] <= wd[j*8 +: 8];
            end
        end
    end

    string directory;
    initial begin
        if (!$value$plusargs("IMAGE=%s", directory)) directory="build/fixture";
        $readmemh({directory,"/program.hex"},rom);
        $readmemh({directory,"/data.hex"},ram);
        $readmemh({directory,"/tests.hex"},tests);
        for (integer k=0; k<VECTORS; k=k+1) begin
            reset=1;
            repeat (2) @(negedge clk);
            for (integer i=0; i<6; i=i+1) ram[i]=tests[k*17+i];
            for (integer i=6; i<=16; i=i+1) ram[i]='x;
            reset=0;
            while (halted !== 1) @(negedge clk);
            if (fault !== 0 || writes != 23) $fatal(1,"inference fault pc=%h",pc);
            for (integer i=6; i<=16; i=i+1)
                if (^ram[i] === 1'bx || ram[i] !== tests[k*17+i])
                    $fatal(1,"vector=%d word=%d got=%h expected=%h",k,i,ram[i],tests[k*17+i]);
        end
        $display("HAR PASS: %s pipe5=%0d, %0d vectors, all hidden bytes, scores and classes",
                 directory,PIPE5,VECTORS);
        $finish;
    end
endmodule
