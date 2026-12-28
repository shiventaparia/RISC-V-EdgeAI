// Poll INT_STATUS and the 14 sensor bytes in one burst. Read the latest
// 100 Hz sample every 50 ms, independently of the transaction duration.
// Includes stuck-constant detection, rail saturation tracking, and optional
// transient stale-sample tolerance before discarding the active window.
module mpu6050 #(
    parameter integer QUARTER=250, TIMEOUT=8000,
    parameter integer SETTLE=10000000, PERIOD=5000000,
    parameter integer STALE_LIMIT=1,   // consecutive stale polls before fault
    parameter integer STUCK_LIMIT=16   // consecutive identical samples before fault (0=off)
) (
    input wire clk, reset,
    input wire scl_in, sda_in,
    output wire scl_low, sda_low,
    input wire sample_ready,
    output logic sample_valid,
    output logic [95:0] sample,
    output logic configured, error,
    output logic saturated
);
    localparam integer DEL_W = $clog2(SETTLE+1);
    localparam integer PER_W = $clog2(PERIOD+1);
    localparam [DEL_W-1:0] SETTLE_INIT = SETTLE[DEL_W-1:0] - {{(DEL_W-1){1'b0}}, 1'b1};
    localparam [PER_W-1:0] PERIOD_INIT = PERIOD[PER_W-1:0] - {{(PER_W-1){1'b0}}, 1'b1};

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
    logic [DEL_W-1:0] delay_count;
    logic [PER_W-1:0] period_count;
    logic [95:0] last_axes;
    logic [7:0]  stale_count, stuck_count;
    logic        have_last;

    wire start = state==WHO || state==SOFT_RESET || state==WRITE ||
                 state==VERIFY || state==BURST;
    wire [7:0] address = state==WHO ? 8'h75 : state==SOFT_RESET ? 8'h6b :
                         state==BURST ? 8'h3a : pair[15:8];
    wire [7:0] payload = state==SOFT_RESET ? 8'h80 : pair[7:0];
    wire [3:0] length = state==BURST ? 4'd15 : (state==VERIFY || state==WHO) ? 4'd1 : 4'd0;
    wire done, failed;
    wire [119:0] data;
    imu_i2c #(.QUARTER(QUARTER),.TIMEOUT(TIMEOUT)) bus(
        clk,reset,start,address,payload,length,done,failed,data,
        scl_in,sda_in,scl_low,sda_low);
    // Bus order is big endian. Skip temperature at bits 63:48 and unused INT_STATUS bits.
    wire _unused_data = ^{data[119:113], data[63:48]};
    wire [95:0] axes = {data[15:0],data[31:16],data[47:32],
                        data[79:64],data[95:80],data[111:96]};
    wire hard_invalid = axes == 0 || &axes || !sample_ready;
    wire stale_frame  = !data[112];
    wire is_stuck     = (STUCK_LIMIT > 0) && have_last && (axes == last_axes)
                        && (stuck_count + 8'd1 >= STUCK_LIMIT[7:0]);
    wire axis_sat     = (axes[15:0] == 16'h8000 || axes[15:0] == 16'h7fff) ||
                        (axes[31:16] == 16'h8000 || axes[31:16] == 16'h7fff) ||
                        (axes[47:32] == 16'h8000 || axes[47:32] == 16'h7fff) ||
                        (axes[63:48] == 16'h8000 || axes[63:48] == 16'h7fff) ||
                        (axes[79:64] == 16'h8000 || axes[79:64] == 16'h7fff) ||
                        (axes[95:80] == 16'h8000 || axes[95:80] == 16'h7fff);

    always_ff @(posedge clk) begin
        sample_valid <= 0;
        if (reset) begin
            state <= BOOT;
            configured <= 0;
            error <= 0;
            saturated <= 0;
            delay_count <= SETTLE_INIT;
            period_count <= 0;
            setting <= 0;
            stale_count <= 0;
            stuck_count <= 0;
            have_last <= 0;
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
                    if (state == BURST) period_count <= PERIOD_INIT;
                end
                RESPONSE: if (done) begin
                    if (failed || (command==WHO && data[7:0]!=8'h68) ||
                        (command==VERIFY && data[7:0]!=pair[7:0]) ||
                        (command==BURST && (hard_invalid || is_stuck || period_count <= 1 ||
                         (stale_frame && (stale_count + 8'd1 >= STALE_LIMIT[7:0]))))) begin
                        state <= RETRY;
                        configured <= 0;
                        error <= 1;
                        delay_count <= SETTLE_INIT;
                        stale_count <= 0;
                        stuck_count <= 0;
                        have_last <= 0;
                    end else case (command)
                        WHO: state <= SOFT_RESET;
                        SOFT_RESET: begin
                            setting <= 0;
                            delay_count <= SETTLE_INIT;
                            state <= WAIT_RESET;
                        end
                        WRITE: state <= VERIFY;
                        VERIFY: if (setting == 5) begin
                            delay_count <= SETTLE_INIT;
                            state <= WARMUP;
                            configured <= 1;
                        end else begin
                            setting <= setting + 1'b1;
                            state <= WRITE;
                        end
                        BURST: begin
                            if (stale_frame) begin
                                stale_count <= stale_count + 8'd1;
                                state <= WAIT_PERIOD;
                            end else begin
                                stale_count <= 0;
                                if (have_last && axes == last_axes)
                                    stuck_count <= stuck_count + 8'd1;
                                else
                                    stuck_count <= 8'd1;
                                last_axes <= axes;
                                have_last <= 1'b1;
                                saturated <= axis_sat;
                                sample <= axes;
                                sample_valid <= 1;
                                error <= 0;
                                state <= WAIT_PERIOD;
                            end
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
