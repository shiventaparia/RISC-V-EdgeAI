// Multicycle RV32I + custom DOT4 SoC processor with 32-bit mcycle/minstret,
// project perf CSRs (0xcc0..0xcc5), and minimal M-mode external IRQ / MRET.
// Keeps rv32_pipe5 untouched so legacy benchmarks and formal proofs stay exact.
module rv32_soc_cpu #(
    parameter bit USE_DSP = 1
) (
    input  logic        clk,
    input  logic        reset,
    input  logic        irq_ext,
    output logic [31:0] pc,
    output logic        fetch,
    input  logic        i_ready,
    input  logic [31:0] i_data,
    output logic        d_valid,
    output logic [31:0] d_addr,
    output logic [31:0] d_wdata,
    output logic [3:0]  d_wstrb,
    input  logic        d_ready,
    input  logic [31:0] d_rdata,
    output logic        halted,
    output logic        fault
);
    // Fetch and execute are separate states in this RV32I+DOT4+CSR+IRQ core
    // using the shared decoder, ALU, regfile, pipelined DOT4, and perf counters.
    logic executing, dot_pending, irq_pending_take;
    logic [31:0] ir, next_pc_r;
    logic [31:0] mstatus, mie, mtvec, mepc, mcause;
    logic [31:0] mcycle, minstret;
    logic take, bad_align;
    logic [31:0] result, next_pc;

    wire [6:0] op = ir[6:0];
    wire [2:0] f3 = ir[14:12];
    wire [11:0] csr_addr = ir[31:20];
    logic [31:0] a, b;
    wire [31:0] imm, alu_y, dot_y, perf_val;
    wire [3:0] alu_op;
    wire decoded, alu_valid, dot_valid;
    wire _unused_alu_valid = alu_valid;
    wire _unused_mstatus = ^{mstatus[31:8], mstatus[6:4], mstatus[2:0]};
    wire _unused_mie = ^{mie[31:12], mie[10:0]};

    wire is_mret = ir == 32'h30200073;
    wire is_csr = op == 7'h73 && (f3 == 3'd1 || f3 == 3'd2 || f3 == 3'd3 ||
                                  f3 == 3'd5 || f3 == 3'd6 || f3 == 3'd7);
    wire csr_known = csr_addr == 12'h300 || csr_addr == 12'h304 || csr_addr == 12'h305 ||
                     csr_addr == 12'h341 || csr_addr == 12'h342 || csr_addr == 12'h344 ||
                     csr_addr == 12'hb00 || csr_addr == 12'hc00 ||
                     csr_addr == 12'hb02 || csr_addr == 12'hc02 ||
                     (csr_addr >= 12'hcc0 && csr_addr <= 12'hcc5);
    wire legal = decoded || is_mret || (is_csr && csr_known);
    wire stop = ir == 32'h00100073;
    wire load = op == 7'h03;
    wire store_en = op == 7'h23;
    wire mem = load || store_en;
    wire is_dot = op == 7'h0b;
    wire [31:0] addr = a + imm;
    wire [4:0] shift = {addr[1:0], 3'b0};
    wire [31:0] shifted = d_rdata >> shift;
    wire active = executing && !halted && !reset;
    wire dot_ready = !is_dot || dot_valid;
    wire done = active && legal && !bad_align && (!mem || d_ready) && dot_ready;
    wire we = done && !store_en && op != 7'h63 && op != 7'h0f && !is_mret;
    wire irq_fire = !executing && !halted && !reset && irq_ext && mstatus[3] && mie[11];

    wire [31:0] rf_a, rf_b;
    // This multicycle core never retires an instruction on a fetch edge.
    // Capture operands with the accepted instruction, keeping register-file
    // lookup off the execute path through branch alignment and CSR enables.
    rv32_regfile rf(clk, we, i_data[19:15], i_data[24:20], ir[11:7], result, rf_a, rf_b);
    always_ff @(posedge clk) begin
        if (fetch && i_ready) begin
            a <= rf_a;
            b <= rf_b;
        end
    end
    rv32_decode dec(ir, imm, alu_op, decoded);
    rv32_alu alu(a, op == 7'h13 ? imm : b, alu_op, alu_y, alu_valid);

    wire dot_issue = active && legal && is_dot && !dot_pending;
    dot4_pipe #(.USE_DSP(USE_DSP)) dot(
        .clk(clk), .reset(reset), .in_valid(dot_issue),
        .a(a), .b(b), .out_valid(dot_valid), .y(dot_y));

    rv32_perf perf(
        .clk(clk), .reset(reset), .halted(halted),
        .retire(done), .retire_dot(done && is_dot),
        .fetch_wait(fetch && !i_ready), .data_wait(d_valid && !d_ready),
        .dot_wait(active && legal && !dot_ready),
        .index(csr_addr[2:0]), .value(perf_val));

    logic [31:0] csr_rdata, csr_src, csr_wval;
    wire csr_we = done && is_csr && (f3 == 3'd1 || f3 == 3'd5 || ir[19:15] != 5'd0);
    always @* begin
        case (csr_addr)
            12'h300: csr_rdata = mstatus;
            12'h304: csr_rdata = mie;
            12'h305: csr_rdata = mtvec;
            12'h341: csr_rdata = mepc;
            12'h342: csr_rdata = mcause;
            12'h344: csr_rdata = {20'd0, irq_ext, 11'd0};
            12'hb00, 12'hc00: csr_rdata = mcycle;
            12'hb02, 12'hc02: csr_rdata = minstret;
            default: csr_rdata = perf_val;
        endcase
        csr_src = f3[2] ? {27'd0, ir[19:15]} : a;
        case (f3[1:0])
            2'd1: csr_wval = csr_src;
            2'd2: csr_wval = csr_rdata | csr_src;
            default: csr_wval = csr_rdata & ~csr_src;
        endcase
    end

    always @* begin
        case (f3)
            0: take = a == b;
            1: take = a != b;
            4: take = $signed(a) < $signed(b);
            5: take = $signed(a) >= $signed(b);
            6: take = a < b;
            default: take = a >= b;
        endcase
        next_pc = pc + 4;
        result = alu_y;
        case (op)
            7'h37: result = imm;
            7'h17: result = pc + imm;
            7'h0b: result = dot_y;
            7'h73: result = is_csr ? csr_rdata : 32'd0;
            7'h63: if (take) next_pc = pc + imm;
            7'h6f, 7'h67: begin
                result = pc + 4;
                next_pc = op == 7'h6f ? pc + imm : (addr & 32'hfffffffe);
            end
            7'h03: case (f3)
                0: result = {{24{shifted[7]}}, shifted[7:0]};
                1: result = {{16{shifted[15]}}, shifted[15:0]};
                4: result = {24'b0, shifted[7:0]};
                5: result = {16'b0, shifted[15:0]};
                default: result = shifted;
            endcase
            default: result = alu_y;
        endcase
        if (is_mret) next_pc = mepc;
        bad_align = (next_pc[1:0] != 2'b00) ||
            (mem && ((f3[1:0] == 1 && addr[0]) || (f3 == 2 && addr[1:0] != 2'b00)));
    end

    assign fetch = !executing && !halted && !reset && !irq_fire;
    assign d_valid = active && legal && mem && !bad_align;
    assign d_addr = {addr[31:2], 2'b00};
    assign d_wdata = b << shift;
    assign d_wstrb = d_valid && store_en ?
        ((f3 == 0 ? 4'b0001 : f3 == 1 ? 4'b0011 : 4'b1111) << addr[1:0]) : 4'd0;
    wire _unused_r = ^{irq_pending_take, next_pc_r};

    always_ff @(posedge clk) begin
        if (reset) begin
            pc <= 32'd0;
            executing <= 1'b0;
            dot_pending <= 1'b0;
            irq_pending_take <= 1'b0;
            halted <= 1'b0;
            fault <= 1'b0;
            ir <= 32'd0;
            next_pc_r <= 32'd0;
            mstatus <= 32'd0;
            mie <= 32'd0;
            mtvec <= 32'd0;
            mepc <= 32'd0;
            mcause <= 32'd0;
            mcycle <= 32'd0;
            minstret <= 32'd0;
        end else begin
            if (!halted) begin
                mcycle <= mcycle + 32'd1;
                if (done) minstret <= minstret + 32'd1;
            end
            if (dot_valid) dot_pending <= 1'b0;
            else if (dot_issue) dot_pending <= 1'b1;

            if (irq_fire) begin
                mepc <= pc;
                mcause <= 32'h8000_000b; // machine external interrupt
                mstatus[7] <= mstatus[3];
                mstatus[3] <= 1'b0;
                pc <= {mtvec[31:2], 2'b00};
            end else if (fetch && i_ready) begin
                ir <= i_data;
                executing <= 1'b1;
            end else if (active) begin
                if (!legal || bad_align) begin
                    halted <= 1'b1;
                    fault <= !stop;
                end else if (done) begin
                    if (is_mret) begin
                        mstatus[3] <= mstatus[7];
                        mstatus[7] <= 1'b1;
                    end else if (csr_we) begin
                        case (csr_addr)
                            12'h300: mstatus <= csr_wval;
                            12'h304: mie <= csr_wval;
                            12'h305: mtvec <= {csr_wval[31:2], 2'b00};
                            12'h341: mepc <= {csr_wval[31:2], 2'b00};
                            12'h342: mcause <= csr_wval;
                            default: ;
                        endcase
                    end
                    pc <= next_pc;
                    next_pc_r <= next_pc;
                    executing <= 1'b0;
                end
            end
        end
    end
endmodule
