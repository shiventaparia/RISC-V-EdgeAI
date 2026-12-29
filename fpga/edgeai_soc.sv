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
    logic [31:0] ram [0:1023];
    initial begin
        $readmemh(ROM_FILE, rom);
        $readmemh(RAM_FILE, ram);
    end

    wire [31:0] pc, d_addr, d_wdata;
    wire [3:0]  d_wstrb;
    wire        fetch, d_valid;
    logic [31:0] i_data, d_rdata;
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
            d_rdata    <= 32'd0;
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
                if (sel_ram) begin
                    d_rdata <= ram[d_addr[11:2]];
                end else if (sel_mmio) begin
                    case (d_addr[7:0])
                        8'h00: d_rdata <= {28'd0, led};
                        8'h04: d_rdata <= {31'd0, uart_busy};
                        8'h08: d_rdata <= {31'd0, irq_pend};
                        8'h10: d_rdata <= feat_latch[31:0];
                        8'h14: d_rdata <= feat_latch[63:32];
                        8'h18: d_rdata <= feat_latch[95:64];
                        8'h1c: d_rdata <= feat_latch[127:96];
                        8'h20: d_rdata <= feat_latch[159:128];
                        8'h24: d_rdata <= feat_latch[191:160];
                        default: d_rdata <= 32'd0;
                    endcase
                end else begin
                    d_rdata <= 32'd0;
                end
            end
            if (is_write && sel_ram) begin
                for (integer i = 0; i < 4; i = i + 1)
                    if (d_wstrb[i]) ram[d_addr[11:2]][i*8 +: 8] <= d_wdata[i*8 +: 8];
            end
            if (is_write && sel_mmio) begin
                case (d_addr[7:0])
                    8'h00: led <= d_wdata[3:0];
                    8'h08: if (d_wdata[0]) irq_pend <= 1'b0;
                    default: ;
                endcase
            end
        end
    end
endmodule
