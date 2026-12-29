// Fixed-image replay and self-test with instruction ROM and byte-write RAM.
module har_system #(
    parameter ROM_FILE = "program.hex",
    parameter RAM_FILE = "data.hex",
    parameter bit OVERLAP_DOT4 = 0,
    parameter bit FAST_FETCH = 0,
    parameter bit SELFTEST = 0,
    parameter integer DOT_LANES = 4,
    parameter bit DOT_ACC = 0,
    parameter integer ROM_BITS = 7
) (
    input wire clk, reset,
    output logic [3:0] led,
    // Only used by the live frontend while the CPU is in reset.
    input wire load_input,
    input wire [2:0] input_word,
    input wire [31:0] input_data
);
    logic [31:0] rom [0:(1<<ROM_BITS)-1];
    localparam integer ADDR_BITS = SELFTEST ? 11 : 10;
    (* ram_style = "block" *) logic [31:0] ram [0:(1 << (ADDR_BITS-2))-1];
    initial begin
        $readmemh(ROM_FILE, rom);
        $readmemh(RAM_FILE, ram);
    end

    wire [31:0] pc, addr, wd;
    wire [3:0] strobe;
    wire fetch, valid, halted, fault;
    logic [31:0] insn, data;
    logic i_ready, d_ready;
    logic [2:0] prediction;
    logic complete, error;
    rv32_pipe5 #(.OVERLAP_DOT4(OVERLAP_DOT4),.DOT_LANES(DOT_LANES),.DOT_ACC(DOT_ACC))
        cpu(clk,reset,pc,fetch,i_ready,insn,valid,addr,wd,strobe,
                   d_ready,data,halted,fault);

    // The replay image fits in a small asynchronous distributed ROM. Data RAM
    // remains synchronous in both modes, with the same byte write behavior.
    if (FAST_FETCH) begin : distributed_rom
        assign i_ready = 1'b1;
        assign insn = rom[pc[ROM_BITS+1:2]];
    end else begin : synchronous_rom
        always_ff @(posedge clk) begin
            insn <= rom[pc[ROM_BITS+1:2]];
            i_ready <= !reset && fetch && !i_ready;
        end
    end

    // Read on request, acknowledge on the following cycle. Do not issue
    // duplicate stores when valid stays asserted until the handshake.
    wire loading = reset && load_input && input_word < 6;
    wire [ADDR_BITS-3:0] wr_addr = loading ? {{(ADDR_BITS-5){1'b0}}, input_word} : addr[ADDR_BITS-1:2];
    wire [31:0] wr_data = loading ? input_data : wd;
    wire [3:0] wr_en = loading ? 4'hf :
                       (valid && d_ready && addr < (1 << ADDR_BITS)) ? strobe : 4'd0;
    always_ff @(posedge clk) begin
        data <= ram[addr[ADDR_BITS-1:2]];
        for (integer i=0; i<4; i=i+1)
            if (wr_en[i]) ram[wr_addr][i*8 +: 8] <= wr_data[i*8 +: 8];
    end
    always_ff @(posedge clk) begin
        if (reset) begin
            d_ready <= 0;
            complete <= 0;
            prediction <= 0;
            led <= 0;
            error <= 0;
        end else begin
            d_ready <= valid && !d_ready;
            if (fault || (fetch && pc >= (4 << ROM_BITS)) || (valid && addr >= (1 << ADDR_BITS)))
                error <= 1;
            if (valid && d_ready && strobe == 15 && addr == 64) begin
                prediction <= wd[2:0];
                complete <= SELFTEST ? wd == 6 : wd < 6;
            end
            if (error || fault || (halted && !complete)) led <= 4'hf;
            else if (halted) led <= {1'b1, prediction};
        end
    end
endmodule
