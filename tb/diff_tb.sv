`timescale 1ns/1ps
// Lockstep differential verification against the Python golden ISS + strict
// valid/ready bus-protocol assertions across arbitrary backpressure.
module diff_tb #(
    parameter bit PIPE5 = 1,
    parameter bit OVERLAP_DOT4 = 1,
    parameter bit USE_DSP = 1,
    parameter MAX_STEPS = 2048
);
    logic clk = 0, reset = 1;
    always #5 clk = ~clk;

    logic [31:0] rom [0:1023];
    logic [31:0] ram [0:255];
    wire [31:0] pc, d_addr, d_wdata;
    wire [3:0] d_wstrb;
    wire fetch, d_valid, halted, fault;
    logic i_ready = 0, d_ready = 0;
    logic [31:0] i_data = 0, d_rdata = 0;

    if (PIPE5) begin : g_pipe5
        rv32_pipe5 #(.USE_DSP(USE_DSP), .OVERLAP_DOT4(OVERLAP_DOT4)) dut(
            clk, reset, pc, fetch, i_ready, i_data,
            d_valid, d_addr, d_wdata, d_wstrb, d_ready, d_rdata,
            halted, fault
        );
    end else begin : g_core
        rv32_core #(.PIPELINED_DOT4(1), .USE_DSP(USE_DSP)) dut(
            clk, reset, pc, fetch, i_ready, i_data,
            d_valid, d_addr, d_wdata, d_wstrb, d_ready, d_rdata,
            halted, fault
        );
    end

    // Expected commit stream
    logic [31:0] exp_pc [0:MAX_STEPS-1];
    logic [31:0] exp_wdata [0:MAX_STEPS-1];
    logic [31:0] exp_saddr [0:MAX_STEPS-1];
    logic [31:0] exp_sdata [0:MAX_STEPS-1];
    logic [3:0]  exp_sstrb [0:MAX_STEPS-1];
    logic [4:0]  exp_rd [0:MAX_STEPS-1];
    logic        exp_we [0:MAX_STEPS-1];
    logic        exp_se [0:MAX_STEPS-1];
    integer exp_count, retired, stores_seen, cycles;
    logic [31:0] halt_pc;
    logic active = 0;

    // Bus-protocol stability trackers
    logic prev_fetch_stall = 0, prev_d_stall = 0;
    logic [31:0] prev_pc = 0, prev_d_addr = 0, prev_d_wdata = 0;
    logic [3:0]  prev_d_wstrb = 0;
    integer store_idx = 0;

    // Drive responses deterministically with pseudo-random backpressure
    integer lfsr = 32'h1357_9bdf;
    always @* begin
        i_data = (pc < 4096) ? rom[pc[11:2]] : 32'h00100073;
        d_rdata = (d_addr < 1024) ? ram[d_addr[9:2]] : 32'h0;
    end

    // Find next expected store record (stores commit at d_valid && d_ready)
    function automatic integer next_store_from(input integer start);
        integer k;
        begin
            next_store_from = -1;
            for (k = start; k < exp_count; k = k + 1) begin
                if (exp_se[k]) begin
                    next_store_from = k;
                    k = exp_count;
                end
            end
        end
    endfunction

    always @(posedge clk) begin
        if (reset) begin
            prev_fetch_stall <= 0;
            prev_d_stall <= 0;
            if (d_valid !== 0 || fetch !== 0) $fatal(1, "Bus valid asserted during reset");
        end else if (active) begin
            cycles <= cycles + 1;
            if (cycles > MAX_STEPS * 16) $fatal(1, "diff_tb timeout at pc=%h retired=%0d", pc, retired);

            // Protocol assertion: stalled fetch must hold PC and remain valid
            if (prev_fetch_stall && (!fetch || pc !== prev_pc))
                $fatal(1, "Fetch instability under stall: prev_pc=%h pc=%h fetch=%b", prev_pc, pc, fetch);
            prev_fetch_stall <= fetch && !i_ready;
            prev_pc <= pc;

            // Protocol assertion: stalled data request must remain stable
            if (prev_d_stall && (!d_valid || d_addr !== prev_d_addr ||
                                 d_wdata !== prev_d_wdata || d_wstrb !== prev_d_wstrb))
                $fatal(1, "Data request changed under stall: addr %h->%h strb %h->%h",
                       prev_d_addr, d_addr, prev_d_wstrb, d_wstrb);
            prev_d_stall <= d_valid && !d_ready;
            prev_d_addr <= d_addr;
            prev_d_wdata <= d_wdata;
            prev_d_wstrb <= d_wstrb;

            // Store checking + RAM update
            if (d_valid && d_ready && |d_wstrb) begin
                if (store_idx < 0 || store_idx >= exp_count)
                    $fatal(1, "Unexpected extra store at addr=%h", d_addr);
                if (d_addr !== exp_saddr[store_idx] || d_wstrb !== exp_sstrb[store_idx] ||
                    d_wdata !== exp_sdata[store_idx])
                    $fatal(1, "Store mismatch step=%0d addr=%h/%h strb=%h/%h data=%h/%h",
                           store_idx, d_addr, exp_saddr[store_idx],
                           d_wstrb, exp_sstrb[store_idx], d_wdata, exp_sdata[store_idx]);
                for (integer b = 0; b < 4; b = b + 1)
                    if (d_wstrb[b]) ram[d_addr[9:2]][b*8 +: 8] <= d_wdata[b*8 +: 8];
                stores_seen <= stores_seen + 1;
                store_idx <= next_store_from(store_idx + 1);
            end

            // Architectural register write lockstep check
            if (PIPE5) begin
                if (g_pipe5.dut.wb_v) begin
                    if (retired >= exp_count)
                        $fatal(1, "Extra retirement %0d", retired);
                    if (g_pipe5.dut.wb_write !== exp_we[retired])
                        $fatal(1, "WE mismatch step=%0d pc=%h got=%b exp=%b",
                               retired, exp_pc[retired], g_pipe5.dut.wb_write, exp_we[retired]);
                    if (exp_we[retired] && (g_pipe5.dut.wb_rd !== exp_rd[retired] ||
                                            g_pipe5.dut.wb_result !== exp_wdata[retired]))
                        $fatal(1, "Reg mismatch step=%0d pc=%h got x%0d=%h exp x%0d=%h",
                               retired, exp_pc[retired], g_pipe5.dut.wb_rd,
                               g_pipe5.dut.wb_result, exp_rd[retired], exp_wdata[retired]);
                    retired <= retired + 1;
                end
            end else begin
                if (g_core.dut.done && !halted && g_core.dut.pc !== halt_pc) begin
                    if (retired >= exp_count)
                        $fatal(1, "Extra retirement %0d", retired);
                    if (g_core.dut.pc !== exp_pc[retired])
                        $fatal(1, "PC mismatch step=%0d got=%h exp=%h",
                               retired, g_core.dut.pc, exp_pc[retired]);
                    if ((g_core.dut.we && g_core.dut.ir[11:7] != 0) !== exp_we[retired])
                        $fatal(1, "WE mismatch step=%0d pc=%h", retired, exp_pc[retired]);
                    if (exp_we[retired] && (g_core.dut.ir[11:7] !== exp_rd[retired] ||
                                            g_core.dut.result !== exp_wdata[retired]))
                        $fatal(1, "Reg mismatch step=%0d pc=%h got x%0d=%h exp x%0d=%h",
                               retired, exp_pc[retired], g_core.dut.ir[11:7],
                               g_core.dut.result, exp_rd[retired], exp_wdata[retired]);
                    retired <= retired + 1;
                end
            end
        end
    end

    task automatic run_suite(input string name, input integer stall_mask);
        integer fd, fields, k;
        string rom_path, trace_path, meta_path;
        begin
            rom_path = {name, "_rom.hex"};
            trace_path = {name, "_trace.txt"};
            meta_path = {name, "_meta.txt"};
            $readmemh(rom_path, rom);
            fd = $fopen(meta_path, "r");
            if (!fd) $fatal(1, "Missing %s", meta_path);
            fields = $fscanf(fd, "%d %h\n", exp_count, halt_pc);
            $fclose(fd);
            if (fields != 2 || exp_count > MAX_STEPS) $fatal(1, "Bad meta %s", meta_path);
            fd = $fopen(trace_path, "r");
            if (!fd) $fatal(1, "Missing %s", trace_path);
            for (k = 0; k < exp_count; k = k + 1) begin
                fields = $fscanf(fd, "%h %d %h %h %d %h %h %h\n",
                                 exp_pc[k], exp_we[k], exp_rd[k], exp_wdata[k],
                                 exp_se[k], exp_saddr[k], exp_sstrb[k], exp_sdata[k]);
                if (fields != 8) $fatal(1, "Bad trace row %0d in %s", k, trace_path);
            end
            $fclose(fd);
            for (k = 0; k < 256; k = k + 1) ram[k] = 32'h0;
            active = 0;
            reset = 1;
            retired = 0;
            stores_seen = 0;
            cycles = 0;
            store_idx = next_store_from(0);
            repeat (2) @(negedge clk);
            reset = 0;
            active = 1;
            while (halted !== 1) begin
                lfsr = {lfsr[30:0], lfsr[31] ^ lfsr[21] ^ lfsr[1] ^ lfsr[0]};
                i_ready = (stall_mask == 0) ? 1'b1 : (lfsr[1:0] != 2'b00);
                d_ready = (stall_mask == 0) ? 1'b1 : (lfsr[3:2] != 2'b00);
                @(negedge clk);
            end
            active = 0;
            if (fault !== 0 || pc !== halt_pc || retired != exp_count || store_idx != -1)
                $fatal(1, "Suite %s bad finish: fault=%b pc=%h/%h ret=%0d/%0d store_idx=%0d",
                       name, fault, pc, halt_pc, retired, exp_count, store_idx);
            $display("DIFF PASS: %s pipe5=%0d overlap=%0d stall=%0d steps=%0d stores=%0d cycles=%0d",
                     name, PIPE5, OVERLAP_DOT4, stall_mask, retired, stores_seen, cycles);
        end
    endtask

    initial begin
        run_suite("build/diff/compliance", 0);
        run_suite("build/diff/compliance", 1);
        run_suite("build/diff/random", 1);
        $finish;
    end
endmodule
