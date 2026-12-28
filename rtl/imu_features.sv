// 40 raw samples -> 24 signed bytes, in the same order as train_har.features.
// A single axis datapath is shared. The input accepts a sample on valid && ready.
// A reset discards the partial window, including a pending output.
module imu_features #(
    parameter CUT_FILE = "cuts.hex"
) (
    input wire clk, reset,
    input wire sample_valid,
    output wire sample_ready,
    input wire [95:0] sample,  // ax in [15:0], then ay, az, gx, gy, gz
    output wire vector_valid,
    input wire vector_ready,
    output logic [191:0] features
);
    localparam [3:0] COLLECT=0, LATCH=1, UPDATE=2, PREP=3, SQUARE=4,
                     METRIC=5, LOOKUP=6, COMPARE=7, EMIT=8;
    logic [3:0] state;
    logic [5:0] count;
    logic [2:0] axis;
    logic [95:0] row;
    logic signed [15:0] value, previous [0:5], lo [0:5], hi [0:5];
    logic signed [21:0] total [0:5];
    logic [35:0] squares [0:5];
    logic [21:0] changes [0:5];
    wire signed [16:0] delta = value - previous[axis];
    wire [16:0] magnitude = delta[16] ? -delta : delta;
    wire signed [31:0] product = value * value;

    // 40 * sum(x^2) and sum(x)^2 are at most 1600 * 2^30.
    logic signed [21:0] sum;
    logic [35:0] sumsq;
    logic [40:0] scaled, squared, metric;
    logic [15:0] span;
    logic [21:0] diff;
    logic [4:0] index;
    logic [7:0] code, mask;
    wire [7:0] candidate = code | mask;
    (* rom_style = "block" *) logic [40:0] cuts [0:6143];
    logic [40:0] cut;
    initial $readmemh(CUT_FILE, cuts);
    always_ff @(posedge clk)
        if (state == LOOKUP) cut <= cuts[{index,candidate}];
    wire [7:0] next_code = metric >= cut ? candidate : code;

    assign sample_ready = !reset && state == COLLECT;
    assign vector_valid = !reset && state == EMIT;

    always_ff @(posedge clk) begin
        if (reset) begin
            state <= COLLECT;
            count <= 0;
            axis <= 0;
        end else case (state)
            COLLECT: if (sample_valid) begin
                row <= sample;
                axis <= 0;
                state <= LATCH;
            end
            LATCH: begin
                value <= row[15:0];
                row <= row >> 16;
                state <= UPDATE;
            end
            UPDATE: begin
                // The first row overwrites every accumulator after a reset.
                previous[axis] <= value;
                if (count == 0) begin
                    total[axis] <= value;
                    squares[axis] <= product[30:0];
                    lo[axis] <= value;
                    hi[axis] <= value;
                    changes[axis] <= 0;
                end else begin
                    total[axis] <= total[axis] + value;
                    squares[axis] <= squares[axis] + product[30:0];
                    if (value < lo[axis]) lo[axis] <= value;
                    if (value > hi[axis]) hi[axis] <= value;
                    changes[axis] <= changes[axis] + magnitude;
                end
                if (axis != 5) begin
                    axis <= axis + 1;
                    state <= LATCH;
                end else if (count != 39) begin
                    count <= count + 1;
                    state <= COLLECT;
                end else begin
                    axis <= 0;
                    index <= 0;
                    state <= PREP;
                end
            end
            PREP: begin
                sum <= total[axis];
                sumsq <= squares[axis];
                diff <= changes[axis];
                span <= hi[axis] - lo[axis];
                state <= SQUARE;
            end
            SQUARE: begin
                scaled <= (sumsq << 5) + (sumsq << 3);
                squared <= sum * sum;
                state <= METRIC;
            end
            METRIC: begin
                // The ROM encodes the inverse normalization and rounding
                // thresholds. Variance uses a squared positive boundary.
                if (index < 6) metric <= {~sum[21],sum[20:0]};
                else if (index < 12) metric <= scaled - squared;
                else if (index < 18) metric <= span;
                else metric <= diff;
                code <= 0;
                mask <= 8'h80;
                state <= LOOKUP;
            end
            LOOKUP: state <= COMPARE;
            COMPARE: begin
                code <= next_code;
                mask <= mask >> 1;
                if (mask != 1) state <= LOOKUP;
                else begin
                    features <= {~next_code[7],next_code[6:0],features[191:8]};
                    if (index == 23) state <= EMIT;
                    else begin
                        index <= index + 1;
                        axis <= axis == 5 ? 0 : axis + 1;
                        state <= PREP;
                    end
                end
            end
            EMIT: if (vector_ready) begin
                count <= 0;
                state <= COLLECT;
            end
            default: state <= COLLECT;
        endcase
    end
endmodule
