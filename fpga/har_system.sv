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

    // A store of 6 followed by EBREAK is insufficient evidence of a pass.
    // Observe accepted RAM transfers independently of the firmware branches.
    // The regular replay, live and energy images do not instantiate this logic.
    wire reject_selftest;
    if (SELFTEST) begin : selftest_guard
        localparam [2:0] INFER=0, SCRATCH=1, GOLDEN=2, FINISH=3, PASS=4, FAIL=5;
        // Word addresses from har_image.py: 12 records of 17 words from
        // byte 640, each with 6 inputs followed by 11 expected results.
        localparam [8:0] FIRST_REF=166, LAST_REF=363;
        logic [2:0] state;
        logic [4:0] actual_word;
        logic [8:0] reference_word;
        logic [31:0] observed;
        logic [14:0] age;
        logic expired;
        wire deadline = !halted && &age;
        wire [8:0] word_addr = addr[10:2];
        wire store = |strobe;

        // Report on halt so firmware can still trap a bad comparison itself.
        // A running CPU has 32768 clocks from reset release, even if the
        // bus makes progress. A late completion cannot clear a timeout.
        assign reject_selftest = expired || deadline || (halted && state != PASS);
        always_ff @(posedge clk) begin
            if (reset) begin
                age <= 0;
                expired <= 0;
                state <= INFER;
                actual_word <= 6;
                reference_word <= FIRST_REF;
            end else begin
                if (!halted && !expired) begin
                    age <= age + 1'b1;
                    if (deadline) expired <= 1;
                end
                if (valid && d_ready) case (state)
                    INFER: if (store) begin
                        if (word_addr < 6 || word_addr > 16) state <= FAIL;
                        else if (word_addr == 16)
                            state <= (strobe == 15 && wd < 6) ? SCRATCH : FAIL;
                    end
                    SCRATCH: begin
                        observed <= data;
                        state <= (!store && word_addr == {4'b0,actual_word}) ? GOLDEN : FAIL;
                    end
                    GOLDEN: begin
                        if (store || word_addr != reference_word || data != observed)
                            state <= FAIL;
                        else if (actual_word == 16) begin
                            actual_word <= 6;
                            // Skip the next record's six input words.
                            reference_word <= reference_word + 9'd7;
                            state <= reference_word == LAST_REF ? FINISH : INFER;
                        end else begin
                            actual_word <= actual_word + 1'b1;
                            reference_word <= reference_word + 1'b1;
                            state <= SCRATCH;
                        end
                    end
                    FINISH: state <= (word_addr == 16 && strobe == 15 && wd == 6) ? PASS : FAIL;
                    default: state <= FAIL; // Sticky failure or extra access after completion.
                endcase
            end
        end
    end else begin : no_selftest_guard
        assign reject_selftest = 1'b0;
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
            if (error || fault || reject_selftest || (halted && !complete)) led <= 4'hf;
            else if (halted) led <= {1'b1, prediction};
        end
    end
endmodule
