// In-order IF / ID / EX / MEM / WB. No speculative bus requests.
// Address outputs are byte addresses. The same bus contract applies as rv32_core.
module rv32_pipe5 #(
    parameter bit USE_DSP = 1,
    parameter bit OVERLAP_DOT4 = 0,
    parameter integer DOT_LANES = 4,
    parameter bit DOT_ACC = 0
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
`ifdef RVFI
    ,output logic rvfi_valid,
    output logic [4:0] rvfi_rd_addr,
    output logic [31:0] rvfi_rd_wdata
`endif
);
    logic id_v, ex_v, mem_v, wb_v;
    logic [31:0] id_pc, id_ir, ex_pc, ex_ir, ex_a, ex_b, ex_imm;
    logic [3:0] ex_alu_op;
    logic ex_legal, ex_serial, ex_we;
    logic [31:0] mem_addr, mem_data, mem_result, wb_result;
    logic mem_load, mem_store, mem_we, mem_dot, wb_we;
    logic [2:0] mem_size;
    logic [4:0] mem_rd, wb_rd;

    // WB writes once even if a younger transaction stalls.
    wire wb_write = wb_v && wb_we && !reset;
    wire [4:0] rs1 = id_ir[19:15];
    wire [4:0] rs2 = id_ir[24:20];
    wire [31:0] rf_a, rf_b;
    wire [31:0] id_a = wb_write && wb_rd == rs1 ? wb_result : rf_a;
    wire [31:0] id_b = wb_write && wb_rd == rs2 ? wb_result : rf_b;
    rv32_regfile rf(clk, wb_write, rs1, rs2, wb_rd, wb_result, rf_a, rf_b);

    // MEM holds its address, lanes and data until the accepting edge.
    wire [4:0] shift = {mem_addr[1:0],3'b0};
    wire [31:0] shifted = d_rdata >> shift;
    logic [31:0] loaded;
    always @* begin
        case (mem_size)
            0: loaded = {{24{shifted[7]}},shifted[7:0]};
            1: loaded = {{16{shifted[15]}},shifted[15:0]};
            4: loaded = {24'b0,shifted[7:0]};
            5: loaded = {16'b0,shifted[15:0]};
            default: loaded = shifted;
        endcase
    end
    assign d_valid = !reset && mem_v && (mem_load || mem_store);
    assign d_addr = {mem_addr[31:2],2'b00};
    assign d_wdata = mem_data << shift;
    assign d_wstrb = d_valid && mem_store ?
        ((mem_size == 0 ? 4'b0001 : mem_size == 1 ? 4'b0011 : 4'b1111)
         << mem_addr[1:0]) : 0;
    wire mem_ready = !d_valid || d_ready;

    // EX resolves redirects, alignment and arithmetic before advancing to MEM.
    wire [6:0] op = ex_ir[6:0];
    wire [2:0] f3 = ex_ir[14:12];
    wire [4:0] ex_rd = ex_ir[11:7];
    wire [31:0] addr = ex_a + ex_imm;
    wire [31:0] relative = ex_pc + ex_imm;
    wire [31:0] target = op == 7'h67 ? (addr & 32'hfffffffe) : relative;
    wire [31:0] alu_y, dot_y;
    wire alu_valid;
    wire _unused_alu_valid = alu_valid;
    rv32_alu alu(ex_a, op == 7'h13 ? ex_imm : ex_b, ex_alu_op, alu_y, alu_valid);
    logic taken;
    logic [31:0] result;
    always @* begin
        case (f3)
            0: taken = ex_a == ex_b;
            1: taken = ex_a != ex_b;
            4: taken = $signed(ex_a) < $signed(ex_b);
            5: taken = $signed(ex_a) >= $signed(ex_b);
            6: taken = ex_a < ex_b;
            default: taken = ex_a >= ex_b;
        endcase
        case (op)
            7'h37: result = ex_imm;
            7'h17: result = relative;
            7'h0b: result = OVERLAP_DOT4 ? 0 : dot_y;
            7'h6f, 7'h67: result = ex_pc + 4;
            default: result = alu_y;
        endcase
    end
    wire redirect = op == 7'h67 || op == 7'h6f || (op == 7'h63 && taken);
    wire misaligned = (redirect && target[1]) ||
        ((op == 7'h03 || op == 7'h23) &&
         ((f3[1:0] == 1 && addr[0]) || (f3 == 2 && |addr[1:0])));
    wire trap = !ex_legal || misaligned;

    // Blocking mode starts in EX. Overlap mode starts on ID acceptance,
    // multiplies during EX and reduces during MEM, using the normal WB port.
    wire is_dot = ex_legal && op == 7'h0b;
    wire issue, dot_valid;
    wire ex_fire = ex_v && mem_ready && (OVERLAP_DOT4 || !is_dot || dot_valid)
                   && (!trap || !mem_v);

    // ID waits for EX/MEM producers. A same-cycle WB match bypasses the RF.
    wire [6:0] id_op = id_ir[6:0];
    wire [31:0] imm;
    wire [3:0] alu_op;
    wire base_legal;
    rv32_decode dec(id_ir, imm, alu_op, base_legal);
    // Experimental encodings are local to the selected overlapping core.
    // Narrow configurations select a byte or halfword from each packed word.
    wire [2:0] part = id_ir[14:12];
    wire ext_legal = id_ir[31:25] == 0 && OVERLAP_DOT4 &&
        ((DOT_LANES == 1 && part < 4) || (DOT_LANES == 2 && part < 2) ||
         (DOT_LANES == 4 && DOT_ACC && part == 1));
    wire legal = id_op == 7'h0b ? DOT_LANES != 0 && (base_legal || ext_legal) : base_legal;
    wire src1 = id_op != 7'h37 && id_op != 7'h17 && id_op != 7'h6f && id_op != 7'h0f;
    wire src2 = id_op == 7'h33 || id_op == 7'h23 || id_op == 7'h63 || id_op == 7'h0b;
    wire id_we = legal && id_ir[11:7] != 0 && id_op != 7'h23 &&
                 id_op != 7'h63 && id_op != 7'h0f;
    wire hazard = (ex_v && ex_we && ((src1 && ex_rd == rs1) || (src2 && ex_rd == rs2))) ||
                  (mem_v && mem_we && ((src1 && mem_rd == rs1) || (src2 && mem_rd == rs2)));
    wire id_dot = legal && id_op == 7'h0b;
    // The unit has no output backpressure. Drain a stalled older transaction
    // before launching. EX loads/stores already serialize fetch (see below).
    wire id_fire = id_v && !hazard && (!ex_v || ex_fire)
                   && (!OVERLAP_DOT4 || !id_dot || mem_ready);
    if (OVERLAP_DOT4) begin : overlap
        assign issue = id_fire && id_dot && !reset;
    end else begin : blocking
        logic pending;
        assign issue = ex_v && is_dot && !pending && mem_ready && !reset;
        always_ff @(posedge clk) begin
            if (reset) pending <= 0;
            else if (issue || dot_valid) pending <= issue;
        end
    end
    function automatic [31:0] select_lanes(input [31:0] value, input [1:0] which);
        case (DOT_LANES)
            0: select_lanes = 0;
            1: select_lanes = {24'd0,value[which*8 +: 8]};
            2: select_lanes = {16'd0,value[which[0]*16 +: 16]};
            default: select_lanes = value;
        endcase
    endfunction
    dot4_pipe #(.USE_DSP(USE_DSP), .LANES(DOT_LANES)) dot(
        .clk(clk), .reset(reset), .in_valid(issue),
        .a(OVERLAP_DOT4 ? select_lanes(id_a,part[1:0]) : ex_a),
        .b(OVERLAP_DOT4 ? select_lanes(id_b,part[1:0]) : ex_b),
        .out_valid(dot_valid), .y(dot_y));

    // In the accumulate variant a plain DOT4 seeds a private running sum.
    // MEM commits it even for rd=x0. Only accepted dots advance this chain.
    wire [31:0] dot_result;
    if (DOT_ACC && DOT_LANES == 4 && OVERLAP_DOT4) begin : accumulator
        logic [31:0] sum;
        assign dot_result = dot_y + (mem_size[0] ? sum : 32'd0);
        always_ff @(posedge clk) begin
            if (reset) sum <= 0;
            else if (mem_v && mem_dot && mem_ready) sum <= dot_result;
        end
    end else begin : direct_result
        assign dot_result = dot_y;
    end

    // Don't start a younger fetch until control flow or a possible fault is
    // resolved. A stalled fetch therefore never needs to be withdrawn.
    wire serial = !legal || id_op == 7'h63 || id_op == 7'h6f || id_op == 7'h67 ||
                  id_op == 7'h03 || id_op == 7'h23;
    assign fetch = !reset && !halted && !(ex_v && ex_serial) &&
                   (!id_v || (id_fire && !serial));
    wire accept = fetch && i_ready;

`ifdef FORMAL
    // Check control independently of register values and memory response times.
    if (OVERLAP_DOT4) begin : check_overlap
        logic launch_q, launch_qq, launch_wb;
        logic [4:0] rd_q, rd_qq, rd_wb;
        always_ff @(posedge clk) begin
            launch_q <= !reset && issue;
            launch_qq <= !reset && launch_q;
            launch_wb <= !reset && launch_qq;
            rd_q <= id_ir[11:7];
            rd_qq <= rd_q;
            rd_wb <= rd_qq;
        end
        always @* begin
            if (reset) begin
                assert (!issue && !wb_write && !d_valid);
            end else begin
                assert (launch_q == (ex_v && is_dot));
                assert (launch_qq == dot_valid);
                assert (dot_valid == (mem_v && mem_dot));
                if (launch_q) assert (ex_fire && ex_rd == rd_q && ex_we == (rd_q != 0));
                if (dot_valid) assert (mem_ready && mem_rd == rd_qq && mem_we == (rd_qq != 0));
                if (launch_wb) assert (wb_v && wb_rd == rd_wb && wb_write == (rd_wb != 0));
                if (ex_v && ex_serial) assert (!id_v);
                if (ex_v && (op == 7'h03 || op == 7'h23)) assert (ex_serial);
            end
        end
    end
`endif

    always_ff @(posedge clk) begin
        if (reset) begin
            pc <= 0;
            halted <= 0;
            fault <= 0;
            id_v <= 0;
            ex_v <= 0;
            mem_v <= 0;
            wb_v <= 0;
        end else begin
            if (accept) begin
                id_pc <= pc;
                id_ir <= i_data;
                pc <= pc + 4;
            end
            if (accept || id_fire) id_v <= accept;
            if (id_fire) begin
                ex_ir <= id_ir;
                ex_pc <= id_pc;
                ex_a <= id_a;
                ex_b <= id_b;
                ex_imm <= imm;
                ex_alu_op <= alu_op;
                ex_legal <= legal;
                ex_serial <= serial;
                ex_we <= id_we;
            end
            if (id_fire || ex_fire) ex_v <= id_fire;
            if (ex_fire && trap) begin
                // Older instructions have drained through WB. Nothing younger
                // has entered ID. Expose the stopping PC to the host.
                halted <= 1;
                fault <= ex_ir != 32'h00100073;
                pc <= ex_pc;
            end else if (ex_fire && redirect) pc <= target;

            if (mem_ready) begin
                mem_v <= ex_fire && !trap;
                mem_load <= op == 7'h03;
                mem_dot <= is_dot;
                mem_store <= op == 7'h23;
                mem_size <= f3;
                mem_addr <= addr;
                mem_data <= ex_b;
                mem_result <= result;
                mem_rd <= ex_rd;
                mem_we <= ex_we;
            end
            wb_v <= mem_v && mem_ready;
            wb_we <= mem_we;
            wb_rd <= mem_rd;
            wb_result <= mem_load ? loaded :
                         (OVERLAP_DOT4 && mem_dot) ? dot_result : mem_result;
        end
    end
`ifdef RVFI
    assign rvfi_valid = !reset && wb_v;
    assign rvfi_rd_addr = (!reset && wb_write) ? wb_rd : 5'd0;
    assign rvfi_rd_wdata = (rvfi_rd_addr == 5'd0) ? 32'd0 : wb_result;
`endif
endmodule
