// Fixed-image replay with one synchronous instruction ROM and byte-write RAM.
// The host selects a quantized feature vector when building the data image.
module har_system #(
    parameter ROM_FILE = "program.hex",
    parameter RAM_FILE = "data.hex"
) (
    input wire clk, reset,
    output logic [3:0] led
);
    logic [31:0] rom [0:127];
    (* ram_style = "block" *) logic [31:0] ram [0:255];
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
    rv32_pipe5 cpu(clk,reset,pc,fetch,i_ready,insn,valid,addr,wd,strobe,
                   d_ready,data,halted,fault);

    // Read on request, acknowledge on the following cycle. Do not issue
    // duplicate stores when valid stays asserted until the handshake.
    always_ff @(posedge clk) begin
        insn <= rom[pc[8:2]];
        data <= ram[addr[9:2]];
        if (valid && d_ready && addr < 1024)
            for (integer i=0; i<4; i=i+1)
                if (strobe[i]) ram[addr[9:2]][i*8 +: 8] <= wd[i*8 +: 8];
    end
    always_ff @(posedge clk) begin
        if (reset) begin
            i_ready <= 0;
            d_ready <= 0;
            complete <= 0;
            prediction <= 0;
            led <= 0;
            error <= 0;
        end else begin
            i_ready <= fetch && !i_ready;
            d_ready <= valid && !d_ready;
            if (fault || (fetch && pc >= 512) || (valid && addr >= 1024))
                error <= 1;
            if (valid && d_ready && strobe == 15 && addr == 64) begin
                prediction <= wd[2:0];
                complete <= wd < 6;
            end
            if (error || fault || (halted && !complete)) led <= 4'hf;
            else if (halted) led <= {1'b1, prediction};
        end
    end
endmodule
