// Poll INT_STATUS and the 14 sensor bytes in one burst. Read the latest
// 100 Hz sample every 50 ms, independently of the transaction duration.
module mpu6050 #(
    parameter integer QUARTER=250, TIMEOUT=8000,
    parameter integer SETTLE=10000000, PERIOD=5000000
) (
    input wire clk, reset,
    input wire scl_in, sda_in,
    output wire scl_low, sda_low,
    input wire sample_ready,
    output logic sample_valid,
    output logic [95:0] sample,
    output logic configured, error
);
    localparam [3:0] BOOT=0, WHO=1, SOFT_RESET=2, WAIT_RESET=3, WRITE=4,
        VERIFY=5, WARMUP=6, WAIT_PERIOD=7, BURST=8, RESPONSE=9, RETRY=10;
    logic [3:0] state, command;
    logic [2:0] setting;
    logic [15:0] pair;
    always @* case (setting)
        0: pair = 16'h6b01;  // wake, X gyro reference
        1: pair = 16'h1a05;  // low pass filter
        2: pair = 16'h1909;  // 1 kHz / 10
        3: pair = 16'h1b00;  // +/-250 dps
        4: pair = 16'h1c00;  // +/-2 g
        default: pair = 16'h3801; // data ready interrupt
    endcase
    logic [$clog2(SETTLE+1)-1:0] delay_count;
    logic [$clog2(PERIOD+1)-1:0] period_count;
    wire start = state==WHO || state==SOFT_RESET || state==WRITE ||
                 state==VERIFY || state==BURST;
    wire [7:0] address = state==WHO ? 8'h75 : state==SOFT_RESET ? 8'h6b :
                         state==BURST ? 8'h3a : pair[15:8];
    wire [7:0] payload = state==SOFT_RESET ? 8'h80 : pair[7:0];
    wire [3:0] length = state==BURST ? 15 : (state==VERIFY || state==WHO) ? 1 : 0;
    wire done, failed;
    wire [119:0] data;
    imu_i2c #(.QUARTER(QUARTER),.TIMEOUT(TIMEOUT)) bus(
        clk,reset,start,address,payload,length,done,failed,data,
        scl_in,sda_in,scl_low,sda_low);
    // Bus order is big endian. Skip temperature at bits 63:48.
    wire [95:0] axes = {data[15:0],data[31:16],data[47:32],
                        data[79:64],data[95:80],data[111:96]};
    wire invalid = !data[112] || axes == 0 || &axes || !sample_ready;

    always_ff @(posedge clk) begin
        sample_valid <= 0;
        if (reset) begin
            state <= BOOT;
            configured <= 0;
            error <= 0;
            delay_count <= SETTLE-1;
            period_count <= 0;
            setting <= 0;
        end else begin
            if (delay_count != 0) delay_count <= delay_count - 1'b1;
            if (period_count != 0) period_count <= period_count - 1'b1;
            case (state)
                BOOT: if (delay_count == 0) state <= WHO;
                WAIT_RESET: if (delay_count == 0) state <= WRITE;
                WARMUP: if (delay_count == 0) state <= BURST;
                WAIT_PERIOD: if (period_count == 1) state <= BURST;
                WHO, SOFT_RESET, WRITE, VERIFY, BURST: begin
                    command <= state;
                    state <= RESPONSE;
                    if (state == BURST) period_count <= PERIOD-1;
                end
                RESPONSE: if (done) begin
                    if (failed || (command==WHO && data[7:0]!=8'h68) ||
                        (command==VERIFY && data[7:0]!=pair[7:0]) ||
                        (command==BURST && (invalid || period_count <= 1))) begin
                        state <= RETRY;
                        configured <= 0;
                        error <= 1;
                        delay_count <= SETTLE-1;
                    end else case (command)
                        WHO: state <= SOFT_RESET;
                        SOFT_RESET: begin
                            setting <= 0;
                            delay_count <= SETTLE-1;
                            state <= WAIT_RESET;
                        end
                        WRITE: state <= VERIFY;
                        VERIFY: if (setting == 5) begin
                            delay_count <= SETTLE-1;
                            state <= WARMUP;
                            configured <= 1;
                        end else begin
                            setting <= setting + 1'b1;
                            state <= WRITE;
                        end
                        BURST: begin
                            sample <= axes;
                            sample_valid <= 1;
                            error <= 0;
                            state <= WAIT_PERIOD;
                        end
                        default: state <= RETRY;
                    endcase
                end
                RETRY: if (delay_count == 0) state <= WHO;
                default: state <= RETRY;
            endcase
        end
    end
endmodule
