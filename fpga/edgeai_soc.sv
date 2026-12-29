// Memory-mapped mini-SoC eliminating reset-per-window and magic addr==64.
// Address map:
//   0x0000_0000 - 0x0000_0FFF : 4 KiB Instruction ROM
//   0x0001_0000 - 0x0001_0FFF : 4 KiB Data SRAM
//   0x1000_0000               : GPIO LEDs [3:0] (RW)
//   0x1000_0004               : UART TX data [7:0] (W) / {31'd0, tx_busy} (R)
//   0x1000_0008               : IMU window status [0]=ready (R), write 1 to clear IRQ
//   0x1000_0010 - 0x1000_0027 : 6 packed INT8 feature words (R)
module edgeai_soc #(
    parameter ROM_FILE = "soc_prog.hex",
    parameter RAM_FILE = "soc_data.hex",
    parameter integer UART_CLKS_PER_BIT = 8
) (
    input  logic         clk,
    input  logic         reset,
    input  logic         window_push,
    input  logic [191:0] window_features,
    output logic [3:0]   led,
    output logic         uart_tx_pin,
    output logic         halted,
    output logic         fault
);
    logic [31:0] rom [0:1023];
    (* ram_style = "block" *) logic [31:0] ram [0:1023];
    initial begin
        $readmemh(ROM_FILE, rom);
        $readmemh(RAM_FILE, ram);
    end

    wire [31:0] pc, d_addr, d_wdata;
    wire [3:0]  d_wstrb;
    wire        fetch, d_valid;
    logic [31:0] i_data, d_rdata, ram_q, mmio_q;
    logic        d_ready;

    logic [191:0] feat_latch;
    logic         irq_pend;
    logic         uart_busy, uart_start;
    logic [7:0]   uart_byte;

    rv32_soc_cpu cpu(
        .clk(clk), .reset(reset), .irq_ext(irq_pend),
        .pc(pc), .fetch(fetch), .i_ready(1'b1), .i_data(i_data),
        .d_valid(d_valid), .d_addr(d_addr), .d_wdata(d_wdata), .d_wstrb(d_wstrb),
        .d_ready(d_ready), .d_rdata(d_rdata),
        .halted(halted), .fault(fault)
    );

    uart_tx #(.CLKS_PER_BIT(UART_CLKS_PER_BIT)) uart(
        .clk(clk), .reset(reset), .valid(uart_start), .data(uart_byte),
        .busy(uart_busy), .tx(uart_tx_pin)
    );

    assign i_data = rom[pc[11:2]];
    wire sel_ram  = (d_addr[31:12] == 20'h00010);
    wire sel_mmio = (d_addr[31:8]  == 24'h100000);
    wire is_write = d_valid && d_ready && |d_wstrb;
    // One synchronous read port with byte write enables. Keep the reset
    // and peripheral read mux outside the RAM for 7-series BRAM inference.
    // The CPU holds the address stable until the d_ready handshake.
    always_ff @(posedge clk) begin
        if (d_valid && sel_ram) begin
            ram_q <= ram[d_addr[11:2]];
            for (integer i = 0; i < 4; i = i + 1)
                if (d_ready && d_wstrb[i])
                    ram[d_addr[11:2]][i*8 +: 8] <= d_wdata[i*8 +: 8];
        end
    end
    assign d_rdata = sel_ram ? ram_q : mmio_q;

    always_comb begin
        uart_start = 1'b0;
        uart_byte  = 8'd0;
        if (is_write && sel_mmio && d_addr[7:0] == 8'h04 && !uart_busy) begin
            uart_start = 1'b1;
            uart_byte  = d_wdata[7:0];
        end
    end

    always_ff @(posedge clk) begin
        if (reset) begin
            d_ready    <= 1'b0;
            mmio_q     <= 32'd0;
            led        <= 4'd0;
            irq_pend   <= 1'b0;
            feat_latch <= 192'd0;
        end else begin
            d_ready <= d_valid && !d_ready;
            if (window_push) begin
                feat_latch <= window_features;
                irq_pend   <= 1'b1;
            end
            if (d_valid && !d_ready) begin
                if (sel_mmio) begin
                    case (d_addr[7:0])
                        8'h00: mmio_q <= {28'd0, led};
                        8'h04: mmio_q <= {31'd0, uart_busy};
                        8'h08: mmio_q <= {31'd0, irq_pend};
                        8'h10: mmio_q <= feat_latch[31:0];
                        8'h14: mmio_q <= feat_latch[63:32];
                        8'h18: mmio_q <= feat_latch[95:64];
                        8'h1c: mmio_q <= feat_latch[127:96];
                        8'h20: mmio_q <= feat_latch[159:128];
                        8'h24: mmio_q <= feat_latch[191:160];
                        default: mmio_q <= 32'd0;
                    endcase
                end else begin
                    mmio_q <= 32'd0;
                end
            end
            if (is_write && sel_mmio) begin
                case (d_addr[7:0])
                    8'h00: led <= d_wdata[3:0];
                    // Acknowledge the old window. A simultaneous push has
                    // already replaced the latch and must still raise IRQ.
                    8'h08: if (d_wstrb[0] && d_wdata[0] && !window_push) irq_pend <= 1'b0;
                    default: ;
                endcase
            end
        end
    end
endmodule
