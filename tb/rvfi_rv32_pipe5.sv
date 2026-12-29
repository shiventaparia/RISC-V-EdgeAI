// Minimal RVFI (RISC-V Formal Interface) wrapper around rv32_pipe5 for
// SymbiYosys / riscv-formal checks. Build with -DRVFI (zero overhead otherwise).
module rvfi_rv32_pipe5 (
    input  logic        clk,
    input  logic        reset,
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
    output logic        fault,
    output logic        rvfi_valid,
    output logic [63:0] rvfi_order,
    output logic [4:0]  rvfi_rd_addr,
    output logic [31:0] rvfi_rd_wdata
);
    rv32_pipe5 #(.USE_DSP(0), .OVERLAP_DOT4(1)) core (
        .clk(clk), .reset(reset),
        .pc(pc), .fetch(fetch), .i_ready(i_ready), .i_data(i_data),
        .d_valid(d_valid), .d_addr(d_addr), .d_wdata(d_wdata), .d_wstrb(d_wstrb),
        .d_ready(d_ready), .d_rdata(d_rdata),
        .halted(halted), .fault(fault),
        .rvfi_valid(rvfi_valid),
        .rvfi_rd_addr(rvfi_rd_addr),
        .rvfi_rd_wdata(rvfi_rd_wdata)
    );

    logic [63:0] order;
    always_ff @(posedge clk) begin
        if (reset) order <= 64'd0;
        else if (rvfi_valid) order <= order + 64'd1;
    end
    assign rvfi_order = order;

`ifdef FORMAL
    logic past_valid = 1'b0;
    always @(posedge clk) begin
        past_valid <= 1'b1;
        if (past_valid) begin
            if ($past(reset)) assert (rvfi_order == 0);
            else if ($past(rvfi_valid)) assert (rvfi_order == $past(rvfi_order) + 64'd1);
            else assert (rvfi_order == $past(rvfi_order));
        end
    end
    always @* begin
        if (reset) begin
            assert (!rvfi_valid);
            assert (!d_valid);
            assert (!fetch);
        end
        if (rvfi_valid && rvfi_rd_addr == 5'd0) begin
            assert (rvfi_rd_wdata == 32'd0);
        end
        if (!rvfi_valid) assert (rvfi_rd_addr == 0 && rvfi_rd_wdata == 0);
    end
`endif
endmodule
