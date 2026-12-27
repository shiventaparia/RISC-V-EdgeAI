module rv32_decode(
    input logic [31:0] insn,
    output logic [31:0] imm,
    output logic [3:0] alu_op,
    output logic legal
);
    wire [2:0] f3 = insn[14:12];
    wire [6:0] f7 = insn[31:25];
    always @* begin
        imm = {{20{insn[31]}}, insn[31:20]};
        alu_op = {1'b0, f3};
        legal = 1;
        case (insn[6:0])
            7'h33: begin
                alu_op[3] = insn[30];
                legal = f7 == 0 || (f7 == 7'h20 && (f3 == 0 || f3 == 5));
            end
            7'h13: begin
                if (f3 == 1) legal = f7 == 0;
                if (f3 == 5) begin
                    legal = f7 == 0 || f7 == 7'h20;
                    alu_op[3] = insn[30];
                end
            end
            7'h37, 7'h17: imm = {insn[31:12], 12'b0};
            7'h6f: imm = {{12{insn[31]}},insn[19:12],insn[20],insn[30:21],1'b0};
            7'h67: legal = f3 == 0;
            7'h63: begin
                imm = {{20{insn[31]}},insn[7],insn[30:25],insn[11:8],1'b0};
                legal = f3 != 2 && f3 != 3;
            end
            7'h03: legal = f3 <= 2 || f3 == 4 || f3 == 5;
            7'h23: begin
                imm = {{20{insn[31]}},insn[31:25],insn[11:7]};
                legal = f3 <= 2;
            end
            7'h0f: legal = f3 == 0; // FENCE, no outstanding transactions
            7'h0b: legal = f3 == 0 && f7 == 0; // custom-0 DOT4
            default: legal = 0;
        endcase
    end
endmodule
