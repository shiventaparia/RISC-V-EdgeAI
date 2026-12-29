// 40 raw samples -> 24 signed bytes, in the same order as train_har.features.
// A single axis datapath is shared. The input accepts a sample on valid && ready.
// A reset discards the partial window, including a pending output.
//
// USE_CUT_ROM=0 (default): zero-BRAM algebraic quantizer using 24 (alpha, beta)
//   Q48 fixed-point pairs (2,688 bits total) + bit-serial multiply + restoring
//   66-bit integer sqrt for std. Rounds Q48 values to nearest, ties to even.
// USE_CUT_ROM=1 (legacy): 24x256x41-bit threshold ROM (251,904 bits, ~10.5 BRAM).
module imu_features #(
    parameter bit USE_CUT_ROM = 0,
    parameter CUT_FILE = "cuts.hex",
    parameter PARAM_FILE = "params.hex"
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
                     METRIC=5, LOOKUP=6, COMPARE=7, EMIT=8,
                     ISQRT=9, MUL_STEP=10, ROUND=11;
    logic [3:0] state;
    logic [5:0] count;
    logic [2:0] axis;
    logic [95:0] row;
    logic signed [15:0] value, previous [0:5], lo [0:5], hi [0:5];
    logic signed [16:0] delta_q;
    logic signed [21:0] total [0:5];
    logic [35:0] squares [0:5];
    logic [21:0] changes [0:5];

    // Pre-register delta during LATCH to break axis mux -> changes RAM path.
    wire signed [15:0] next_val = row[15:0];
    wire signed [16:0] next_delta = $signed({next_val[15], next_val})
                                  - $signed({previous[axis][15], previous[axis]});
    wire [16:0] magnitude = delta_q[16] ? (17'd0 - delta_q) : delta_q;
    wire signed [31:0] product = value * value;

    // 40 * sum(x^2) and sum(x)^2 are at most 1600 * 2^30 (< 2^41).
    logic signed [21:0] sum;
    logic [35:0] sumsq;
    logic [40:0] scaled, squared, metric;
    logic [15:0] span;
    logic [21:0] diff;
    logic [4:0] index;

    // Legacy ROM storage (only instantiated when USE_CUT_ROM=1).
    logic [7:0] code, mask;
    wire [7:0] candidate = code | mask;
    logic [40:0] cut;
    wire [7:0] next_code = metric >= cut ? candidate : code;
    // Zero-BRAM algebraic quantizer parameters (only instantiated when USE_CUT_ROM=0).
    // Each entry packs {alpha[47:0], beta[63:0]} (unsigned alpha, signed beta, Q48).
    logic [111:0] param_word;
    generate
        if (USE_CUT_ROM) begin : g_cut_rom
            (* rom_style = "block" *) logic [40:0] cuts [0:6143];
            initial $readmemh(CUT_FILE, cuts);
            always_ff @(posedge clk)
                if (state == LOOKUP) cut <= cuts[{index, candidate}];
            assign param_word = 112'd0;
        end else begin : g_param_tbl
            logic [111:0] params [0:23];
            initial $readmemh(PARAM_FILE, params);
            assign param_word = params[index];
            assign cut = 41'd0;
        end
    endgenerate

    logic [65:0] rad_shift;
    logic [34:0] isqrt_rem;
    logic [32:0] isqrt_root;
    logic [5:0]  step_cnt;
    logic        mv_neg;
    logic [34:0] mv_mag;
    logic [95:0] alpha_sh, mul_acc;
    wire [34:0] isqrt_rem_next = {isqrt_rem[32:0], rad_shift[65:64]};
    wire [34:0] isqrt_trial = {1'b0, isqrt_root[31:0], 2'b01};
    wire        isqrt_take = isqrt_rem_next >= isqrt_trial;
    // Start at beta and accumulate signed partial products. The accumulator
    // holds the final Q48 value when ROUND begins. This keeps the long
    // negate/add carry chain off the rounding and saturation path.
    wire signed [47:0] acc_floor = mul_acc[95:48];
    wire [47:0]        acc_frac  = mul_acc[47:0];
    wire               round_up  = (acc_frac > 48'h8000_0000_0000) ||
                                   (acc_frac == 48'h8000_0000_0000 && acc_floor[0]);
    wire signed [48:0] rounded   = {acc_floor[47], acc_floor} + {48'd0, round_up};
    wire signed [7:0]  clamped   = (rounded < -49'sd128) ? -8'sd128 :
                                   (rounded >  49'sd127) ?  8'sd127 :
                                   rounded[7:0];

    assign sample_ready = !reset && state == COLLECT;
    assign vector_valid = !reset && state == EMIT;

    // Suppress unused-signal lint for unused branch of generate.
    wire _unused_prod_msb = product[31];
    wire _unused_isqrt_msbs = ^{isqrt_rem[34:33], isqrt_root[32]};
    wire _unused_param_ok = USE_CUT_ROM ? (^{param_word, isqrt_take, clamped, candidate, next_code}) : 1'b0;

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
                value <= next_val;
                delta_q <= next_delta;
                row <= row >> 16;
                state <= UPDATE;
            end
            UPDATE: begin
                // The first row overwrites every accumulator after a reset.
                previous[axis] <= value;
                if (count == 0) begin
                    total[axis] <= {{6{value[15]}}, value};
                    squares[axis] <= {5'd0, product[30:0]};
                    lo[axis] <= value;
                    hi[axis] <= value;
                    changes[axis] <= 22'd0;
                end else begin
                    total[axis] <= total[axis] + {{6{value[15]}}, value};
                    squares[axis] <= squares[axis] + {5'd0, product[30:0]};
                    if (value < lo[axis]) lo[axis] <= value;
                    if (value > hi[axis]) hi[axis] <= value;
                    changes[axis] <= changes[axis] + {5'd0, magnitude};
                end
                if (axis != 5) begin
                    axis <= axis + 3'd1;
                    state <= LATCH;
                end else if (count != 39) begin
                    count <= count + 6'd1;
                    state <= COLLECT;
                end else begin
                    axis <= 3'd0;
                    index <= 5'd0;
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
                scaled <= ({5'd0, sumsq} << 5) + ({5'd0, sumsq} << 3);
                squared <= sum * sum;
                state <= METRIC;
            end
            METRIC: begin
                if (USE_CUT_ROM) begin
                    if (index < 6) metric <= {19'd0, ~sum[21], sum[20:0]};
                    else if (index < 12) metric <= scaled - squared;
                    else if (index < 18) metric <= {25'd0, span};
                    else metric <= {19'd0, diff};
                    code <= 8'd0;
                    mask <= 8'h80;
                    state <= LOOKUP;
                end else begin
                    alpha_sh <= {48'd0, param_word[111:64]};
                    mul_acc <= {{32{param_word[63]}}, param_word[63:0]};
                    if (index < 6) begin
                        mv_neg <= sum[21];
                        mv_mag <= sum[21] ? (35'd0 - {{13{sum[21]}}, sum}) : {{13{sum[21]}}, sum};
                        step_cnt <= 6'd35;
                        state <= MUL_STEP;
                    end else if (index < 12) begin
                        // 40*Q - S^2 shifted left by 2*12=24 bits for Q12 std precision.
                        rad_shift <= {1'b0, scaled - squared, 24'd0};
                        isqrt_rem <= 35'd0;
                        isqrt_root <= 33'd0;
                        step_cnt <= 6'd33;
                        state <= ISQRT;
                    end else if (index < 18) begin
                        mv_neg <= 1'b0;
                        mv_mag <= {19'd0, span};
                        step_cnt <= 6'd35;
                        state <= MUL_STEP;
                    end else begin
                        mv_neg <= 1'b0;
                        mv_mag <= {13'd0, diff};
                        step_cnt <= 6'd35;
                        state <= MUL_STEP;
                    end
                end
            end
            ISQRT: begin
                isqrt_rem <= isqrt_take ? (isqrt_rem_next - isqrt_trial) : isqrt_rem_next;
                isqrt_root <= {isqrt_root[31:0], isqrt_take};
                rad_shift <= {rad_shift[63:0], 2'b00};
                if (step_cnt == 6'd1) begin
                    mv_neg <= 1'b0;
                    mv_mag <= {2'd0, isqrt_root[31:0], isqrt_take};
                    step_cnt <= 6'd35;
                    state <= MUL_STEP;
                end else begin
                    step_cnt <= step_cnt - 6'd1;
                end
            end
            MUL_STEP: begin
                if (mv_mag[0])
                    mul_acc <= mv_neg ? mul_acc - alpha_sh : mul_acc + alpha_sh;
                alpha_sh <= alpha_sh << 1;
                mv_mag <= mv_mag >> 1;
                if (step_cnt == 6'd1) state <= ROUND;
                else step_cnt <= step_cnt - 6'd1;
            end
            ROUND: begin
                features <= {clamped, features[191:8]};
                if (index == 5'd23) state <= EMIT;
                else begin
                    index <= index + 5'd1;
                    axis <= axis == 3'd5 ? 3'd0 : axis + 3'd1;
                    state <= PREP;
                end
            end
            LOOKUP: state <= COMPARE;
            COMPARE: begin
                code <= next_code;
                mask <= mask >> 1;
                if (mask != 8'd1) state <= LOOKUP;
                else begin
                    features <= {~next_code[7], next_code[6:0], features[191:8]};
                    if (index == 5'd23) state <= EMIT;
                    else begin
                        index <= index + 5'd1;
                        axis <= axis == 3'd5 ? 3'd0 : axis + 3'd1;
                        state <= PREP;
                    end
                end
            end
            EMIT: if (vector_ready) begin
                count <= 6'd0;
                state <= COLLECT;
            end
            default: state <= COLLECT;
        endcase
    end
endmodule
