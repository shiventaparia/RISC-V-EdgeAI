`timescale 1ns/1ps
// Replay on the board memory wrapper, timing reset release to LD3.
// Bench-only RAM writes preload an input under reset. No host cost is counted.
module replay_profile_tb #(parameter VECTORS=12, OVERLAP_DOT4=0, FAST_FETCH=0,
                           DOT_LANES=4, DOT_ACC=0, ROM_BITS=7, EXPECT_DOTS=120);
    logic clk=0, reset=1;
    always #5 clk=~clk;
    wire [3:0] led;
    har_system #(.OVERLAP_DOT4(OVERLAP_DOT4), .FAST_FETCH(FAST_FETCH),
                 .DOT_LANES(DOT_LANES), .DOT_ACC(DOT_ACC), .ROM_BITS(ROM_BITS))
        dut(clk,reset,led,1'b0,3'd0,32'd0);
    logic [31:0] tests [0:17*VECTORS-1];
    integer clocks, retired, loads, stores, dots, dependencies, fetch_wait, data_wait;
    integer inputs, bias, weights, sum_dep, dot_dep, load_dep, other_dep, masked;
    wire [6:0] consumer = dut.cpu.id_ir[6:0];
    wire ex_match = dut.cpu.ex_v && dut.cpu.ex_we &&
        ((dut.cpu.src1 && dut.cpu.ex_rd==dut.cpu.rs1) ||
         (dut.cpu.src2 && dut.cpu.ex_rd==dut.cpu.rs2));
    wire wait_dot = ex_match ? dut.cpu.is_dot : dut.cpu.mem_dot;
    wire wait_load = ex_match ? dut.cpu.op==7'h03 : dut.cpu.mem_load;
    integer fd;
    string report;

    // Counts are observed at the accepting edge. Events can overlap.
    always @(posedge clk) begin
        if (reset) begin
            clocks<=0; retired<=0; loads<=0; stores<=0; dots<=0;
            dependencies<=0; fetch_wait<=0; data_wait<=0;
            inputs<=0; bias<=0; weights<=0; sum_dep<=0;
            dot_dep<=0; load_dep<=0; other_dep<=0; masked<=0;
        end else begin
            clocks<=clocks+1;
            if (clocks>100000) $fatal(1,"stalled replay pc=%h",dut.pc);
            if (dut.cpu.wb_v) retired<=retired+1;
            if (dut.valid && dut.d_ready) begin
                if (|dut.strobe) stores<=stores+1;
                else begin
                    loads<=loads+1;
                    if (dut.addr < 40) inputs<=inputs+1;
                    else if ((dut.addr<516 && (dut.addr-68)%28==0) ||
                             (dut.addr>=516 && (dut.addr-516)%20==0)) bias<=bias+1;
                    else weights<=weights+1;
                end
            end
            if (dut.cpu.issue) dots<=dots+1;
            if (OVERLAP_DOT4 && dut.cpu.dot_valid !== (dut.cpu.mem_v && dut.cpu.mem_dot))
                $fatal(1,"DOT4 response lost alignment with MEM");
            if (dut.cpu.id_v && dut.cpu.hazard) begin
                dependencies<=dependencies+1;
                if (dut.valid && !dut.d_ready) masked<=masked+1;
                if (wait_dot) dot_dep<=dot_dep+1;
                else if (wait_load) load_dep<=load_dep+1;
                else if (consumer==7'h33 && dut.cpu.rs1==4) sum_dep<=sum_dep+1;
                else other_dep<=other_dep+1;
            end
            if (dut.fetch && !dut.i_ready) fetch_wait<=fetch_wait+1;
            if (dut.valid && !dut.d_ready) data_wait<=data_wait+1;
        end
    end

    initial begin
        if (!$value$plusargs("REPORT=%s",report)) report="profile.csv";
        fd=$fopen(report,"w");
        if (!fd) $fatal(1,"cannot create profile");
        $fdisplay(fd,"window,cycles,retired,loads,stores,dots,dependency,fetch_wait,data_wait,inputs,bias,weights,dot_dep,load_dep,sum_dep,other_dep,masked");
        $readmemh("tests.hex",tests);
        for (integer k=0; k<VECTORS; k=k+1) begin
            reset=1;
            repeat(2) @(negedge clk);
            for (integer j=0; j<6; j=j+1) dut.ram[j]=tests[17*k+j];
            for (integer j=6; j<=16; j=j+1) dut.ram[j]='x;
            reset=0;
            while (led[3] !== 1) @(negedge clk);
            if (dut.halted !== 1 || dut.fault !== 0 || led !== {1'b1,tests[17*k+16][2:0]})
                $fatal(1,"window %0d bad stop or LED %b",k,led);
            if (dots != EXPECT_DOTS || stores != 23) $fatal(1,"incorrect event counts");
            for (integer j=6; j<=16; j=j+1)
                if (^dut.ram[j] === 1'bx || dut.ram[j] !== tests[17*k+j])
                    $fatal(1,"window %0d mismatch at word %0d",k,j);
            $fdisplay(fd,"%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0d",
                      k,clocks,retired,loads,stores,dots,dependencies,fetch_wait,data_wait,
                      inputs,bias,weights,dot_dep,load_dep,sum_dep,other_dep,masked);
        end
        $fclose(fd);
        $display("PROFILE PASS: %0d windows",VECTORS);
        $finish;
    end
endmodule
