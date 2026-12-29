// Minimal 8N1 UART transmitter for SoC telemetry (simulation and FPGA debug).
module uart_tx #(
    parameter integer CLKS_PER_BIT = 868 // 100 MHz / 115200 baud
) (
    input  logic       clk,
    input  logic       reset,
    input  logic       valid,
    input  logic [7:0] data,
    output logic       busy,
    output logic       tx
);
    localparam integer CNT_W = $clog2(CLKS_PER_BIT + 1);
    localparam [CNT_W-1:0] CNT_MAX = CLKS_PER_BIT[CNT_W-1:0] - {{(CNT_W-1){1'b0}}, 1'b1};
    logic [CNT_W-1:0] cnt;
    logic [3:0]       bit_idx;
    logic [8:0]       shifter; // {stop=1, data[7:0]}

    always_ff @(posedge clk) begin
        if (reset) begin
            busy <= 1'b0;
            tx <= 1'b1;
            cnt <= 0;
            bit_idx <= 4'd0;
            shifter <= 9'h1ff;
        end else if (!busy) begin
            tx <= 1'b1;
            if (valid) begin
                busy <= 1'b1;
                shifter <= {1'b1, data};
                tx <= 1'b0;
                cnt <= 0;
                bit_idx <= 4'd0;
            end
        end else if (cnt != CNT_MAX) begin
            cnt <= cnt + 1'b1;
        end else begin
            cnt <= 0;
            if (bit_idx == 4'd9) begin
                busy <= 1'b0;
                tx <= 1'b1;
            end else begin
                bit_idx <= bit_idx + 4'd1;
                tx <= shifter[0];
                shifter <= {1'b1, shifter[8:1]};
            end
        end
    end
endmodule
