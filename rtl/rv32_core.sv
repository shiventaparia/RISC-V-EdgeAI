// Single-issue baseline. Both memory ports use a valid/ready handshake.
// On a transfer edge, read data must be stable and writes commit exactly once.
module rv32_core #(
    parameter bit PIPELINED_DOT4 = 0,
    parameter bit USE_DSP = 0,
    parameter bit PERF_COUNTERS = 0
) (
    input logic clk, reset,
    output logic [31:0] pc,
    output logic fetch,
    input logic i_ready,
    input logic [31:0] i_data,
    output logic d_valid,
    output logic [31:0] d_addr, d_wdata,
    output logic [3:0] d_wstrb,
    input logic d_ready,
    input logic [31:0] d_rdata,
    output logic halted, fault
);
    logic executing;
    logic [31:0] ir;
    wire [6:0] op = ir[6:0];
    wire [2:0] f3 = ir[14:12];
    wire [31:0] a, b, imm, alu_y, dot_y;
    wire [3:0] alu_op;
    wire decoded, alu_valid;
    wire _unused_alu_valid = alu_valid;
    wire [31:0] counter_value;
    // CSRRS rd, 0xcc0..0xcc5, x0 only. All writes and other SYSTEM ops fault.
    wire read_counter = PERF_COUNTERS && op == 7'h73 && ir[19:12] == 8'h02 &&
                        ir[31:23] == 9'h198 && ir[22:20] < 6;
    wire legal = decoded || read_counter;
    logic [31:0] result, next_pc;
    logic take, bad_align;
    wire load = op == 7'h03;
    wire store_en = op == 7'h23;
    wire mem = load || store_en;
    wire stop = ir == 32'h00100073; // EBREAK ends a test program
    wire [31:0] addr = a + imm;
    wire [4:0] shift = {addr[1:0],3'b0};
    wire [31:0] shifted = d_rdata >> shift;
    wire active = executing && !halted && !reset;
    wire dot_ready;
    wire done = active && legal && !bad_align && (!mem || d_ready) && dot_ready;
    wire we = done && !store_en && op != 7'h63 && op != 7'h0f;

    // With no overlapping instructions, the register file is idle during fetch.
    // Use the returning instruction's indices and latch the reads on acceptance.
    // This takes distributed RAM and x0 masking off all execute paths.
    wire [31:0] rf_a, rf_b;
    wire [4:0] rs1 = PIPELINED_DOT4 ? i_data[19:15] : ir[19:15];
    wire [4:0] rs2 = PIPELINED_DOT4 ? i_data[24:20] : ir[24:20];
    rv32_regfile rf(clk, we, rs1, rs2, ir[11:7], result, rf_a, rf_b);
    if (PIPELINED_DOT4) begin : operands
        logic [31:0] a_q, b_q;
        always_ff @(posedge clk) begin
            if (fetch && i_ready) begin
                a_q <= rf_a;
                b_q <= rf_b;
            end
        end
        assign a = a_q;
        assign b = b_q;
    end else begin : async_read
        assign a = rf_a;
        assign b = rf_b;
    end
    rv32_decode dec(ir, imm, alu_op, decoded);
    rv32_alu alu(a, op == 7'h13 ? imm : b, alu_op, alu_y, alu_valid);
    if (PIPELINED_DOT4) begin : pipelined
        // Keep ir, PC and destination stable from issue until writeback.
        logic pending;
        wire is_dot = op == 7'h0b;
        wire issue = active && legal && is_dot && !pending;
        wire valid;
        dot4_pipe #(.USE_DSP(USE_DSP)) dot(
            .clk(clk), .reset(reset), .in_valid(issue), .a(a), .b(b),
            .out_valid(valid), .y(dot_y));
        always_ff @(posedge clk) begin
            if (reset || valid) pending <= 0;
            else if (issue) pending <= 1;
        end
        assign dot_ready = !is_dot || valid;
    end else begin : baseline
        dot4 dot(a, b, dot_y);
        assign dot_ready = 1;
    end

    if (PERF_COUNTERS) begin : perf
        rv32_perf counters(
            .clk(clk), .reset(reset), .halted(halted),
            .retire(done), .retire_dot(done && op == 7'h0b),
            .fetch_wait(fetch && !i_ready), .data_wait(d_valid && !d_ready),
            .dot_wait(active && legal && !dot_ready),
            .index(ir[22:20]), .value(counter_value));
    end else begin : no_perf
        assign counter_value = 0;
    end

    assign fetch = !executing && !halted && !reset;
    assign d_valid = active && legal && mem && !bad_align;
    assign d_addr = {addr[31:2],2'b00};
    assign d_wdata = b << shift;
    assign d_wstrb = d_valid && store_en ?
        ((f3 == 0 ? 4'b0001 : f3 == 1 ? 4'b0011 : 4'b1111) << addr[1:0]) : 0;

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
            7'h73: result = PERF_COUNTERS ? counter_value : alu_y;
            7'h63: if (take) next_pc = pc + imm;
            7'h6f, 7'h67: begin
                result = pc + 4;
                next_pc = op == 7'h6f ? pc + imm : (addr & 32'hfffffffe);
            end
            7'h03: case (f3)
                0: result = {{24{shifted[7]}},shifted[7:0]};
                1: result = {{16{shifted[15]}},shifted[15:0]};
                4: result = {24'b0,shifted[7:0]};
                5: result = {16'b0,shifted[15:0]};
                default: result = shifted;
            endcase
            default: result = alu_y;
        endcase
        // PC is word aligned on every successful transfer. Only a taken
        // redirect can violate that invariant. JALR clears bit zero.
        bad_align = (PIPELINED_DOT4 ?
            (((op == 7'h6f || (op == 7'h63 && take)) && imm[1]) ||
             (op == 7'h67 && addr[1])) : next_pc[1:0] != 0) ||
            (mem && ((f3[1:0] == 1 && addr[0]) || (f3 == 2 && addr[1:0] != 0)));
    end

    always_ff @(posedge clk) begin
        if (reset) begin
            pc <= 0;
            executing <= 0;
            halted <= 0;
            fault <= 0;
            ir <= 0;
        end else if (fetch && i_ready) begin
            ir <= i_data;
            executing <= 1;
        end else if (active) begin
            if (!legal || bad_align) begin
                halted <= 1;
                fault <= !stop;
            end else if (done) begin
                pc <= next_pc;
                executing <= 0;
            end
        end
    end
endmodule
