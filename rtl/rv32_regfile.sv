module rv32_regfile(
    input logic clk, we,
    input logic [4:0] rs1, rs2, rd,
    input logic [31:0] wd,
    output logic [31:0] a, b
);
    // Software initializes live registers. Only x0 has a defined startup value.
    logic [31:0] regs [1:31];
    assign a = rs1 == 0 ? 32'b0 : regs[rs1];
    assign b = rs2 == 0 ? 32'b0 : regs[rs2];
    always_ff @(posedge clk)
        if (we && rd != 0) regs[rd] <= wd;
endmodule
