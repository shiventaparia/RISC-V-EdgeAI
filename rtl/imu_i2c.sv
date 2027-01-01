// Single-controller, open-drain I2C register transaction, slave 0x68.
// Length zero writes one byte. Length 1..15 reads after a repeated START.
// Only clk clocks registers. Wait for the synchronized SCL before sampling.
module imu_i2c #(
    parameter integer QUARTER=250,     // 100 MHz / (4 * 100 kHz)
    parameter integer TIMEOUT=8000     // bound in quarter periods
) (
    input wire clk, reset, start,
    input wire [7:0] reg_addr, wr_data,
    input wire [3:0] length,
    output logic done, failed,
    output logic [119:0] data,
    input wire scl_in, sda_in,
    output logic scl_low, sda_low
);
    localparam integer DIV_W = $clog2(QUARTER+1);
    localparam integer TO_W  = $clog2(TIMEOUT+1);
    localparam [DIV_W-1:0] DIV_MAX = QUARTER[DIV_W-1:0] - {{(DIV_W-1){1'b0}}, 1'b1};
    localparam [TO_W-1:0]  TO_INIT = TIMEOUT[TO_W-1:0];

    (* ASYNC_REG="TRUE" *) logic [1:0] scl_sync, sda_sync;
    always_ff @(posedge clk) begin
        scl_sync <= {scl_sync[0],scl_in};
        sda_sync <= {sda_sync[0],sda_in};
    end
    wire scl = scl_sync[1], sda = sda_sync[1];
    localparam [4:0] IDLE=0, FREE=1, START_HOLD=2, START_LOW=3,
        SETUP=4, RISE=5, SAMPLE=6, FALL=7, RESTART=8, RE_RISE=9,
        RE_HIGH=10, RE_START=11, STOP_LOW=12, STOP_RISE=13, STOP_HIGH=14,
        RELEASE=15, CHECK=16, CLEAR_LOW=17, CLEAR_RISE=18, CLEAR_HIGH=19,
        CLEAR_FALL=20, RE_GUARD=21, FREE_GUARD=22, FREE_SETUP=23;
    localparam [2:0] ADDRESS=0, POINTER=1, WRITE=2, READ_ADDR=3, READ=4;
    logic [4:0] state;
    logic [2:0] phase;
    logic [DIV_W-1:0] divider;
    logic [TO_W-1:0] budget;
    logic [7:0] tx, address, payload;
    logic [3:0] bit_no, remaining, pulses;
    logic error;
    wire reading = phase == READ;
    wire ack = bit_no == 8;

    // A target can release SCL just before a quarter tick. A single high
    // sample then leaves only 2.5 us before FALL or STOP at 100 MHz.
    // Require SCL high from an early point in this quarter through the
    // decision tick. Allow two clocks for the synchronizer (divider starts
    // at zero). A late release retries on the next tick, with the same
    // timeout budget. At QUARTER=250 the next edge is >=4.36 us away
    // from the early observation. Initial START (FREE -> FREE_GUARD ->
    // FREE_SETUP) and repeated START (RE_HIGH -> RE_GUARD -> RE_START)
    // require two full high quarters (>=5.0 us) to satisfy t_SU;STA >= 4.7 us.
    localparam [DIV_W-1:0] EARLY = DIV_W'(QUARTER/4 + 1);
    logic high_seen;
    always_ff @(posedge clk) begin
        if (reset || !scl) high_seen <= 0;
        else if (divider == EARLY) high_seen <= 1;
    end
    wire high_ready = scl && (QUARTER < 4 || high_seen);

    always_ff @(posedge clk) begin
        done <= 0;
        if (reset) begin
            state <= IDLE;
            scl_low <= 0;
            sda_low <= 0;
            failed <= 0;
            divider <= 0;
        end else if (state == IDLE) begin
            divider <= 0;
            if (start) begin
                state <= FREE;
                budget <= TO_INIT;
                error <= 0;
                failed <= 0;
                data <= 0;
                phase <= ADDRESS;
                address <= reg_addr;
                payload <= wr_data;
                remaining <= length;
                tx <= 8'hd0;
                bit_no <= 0;
                pulses <= 0;
            end
        end else if (divider != DIV_MAX) divider <= divider + 1'b1;
        else begin
            divider <= 0;
            budget <= budget - 1'b1;
            if (budget == 0) begin
                scl_low <= 0;
                sda_low <= 0;
                done <= 1;
                failed <= 1;
                state <= IDLE;
            end else case (state)
                FREE: if (scl) state <= FREE_GUARD;
                FREE_GUARD: if (!scl) state <= FREE;
                            else state <= FREE_SETUP;
                FREE_SETUP: if (!scl) state <= FREE;
                            else if (sda) begin
                                sda_low <= 1;
                                state <= START_HOLD;
                            end else begin
                                // A slave may still be in a read after a controller
                                // reset. Clock out up to nine bits, STOP, then retry.
                                error <= 1;
                                scl_low <= 1;
                                state <= CLEAR_LOW;
                            end
                CLEAR_LOW: state <= CLEAR_RISE;
                CLEAR_RISE: begin scl_low <= 0; state <= CLEAR_HIGH; end
                CLEAR_HIGH: if (high_ready) state <= CLEAR_FALL;
                CLEAR_FALL: begin
                    scl_low <= 1;
                    pulses <= pulses + 1'b1;
                    state <= (sda || pulses == 8) ? STOP_LOW : CLEAR_LOW;
                end
                START_HOLD: state <= START_LOW;
                START_LOW: begin scl_low <= 1; state <= SETUP; end
                SETUP: begin
                    // The receiver owns bit nine. NACK the last read byte.
                    if (ack) sda_low <= reading && remaining > 1;
                    else sda_low <= !reading && !tx[7];
                    state <= RISE;
                end
                RISE: begin scl_low <= 0; state <= SAMPLE; end
                SAMPLE: if (high_ready) begin
                    if (reading && !ack) data <= {data[118:0],sda};
                    else if (ack && !reading) begin
                        if (sda) error <= 1;
                    end else if (sda == sda_low) error <= 1;
                    state <= FALL;
                end
                FALL: begin
                    scl_low <= 1;
                    state <= SETUP;
                    if (error) state <= STOP_LOW;
                    else if (!ack) begin
                        bit_no <= bit_no + 1'b1;
                        tx <= tx << 1;
                    end else begin
                        bit_no <= 0;
                        case (phase)
                            ADDRESS: begin phase <= POINTER; tx <= address; end
                            POINTER: if (remaining == 0) begin
                                phase <= WRITE;
                                tx <= payload;
                            end else begin
                                phase <= READ_ADDR;
                                tx <= 8'hd1;
                                state <= RESTART;
                            end
                            WRITE: state <= STOP_LOW;
                            READ_ADDR: phase <= READ;
                            READ: begin
                                remaining <= remaining - 1'b1;
                                if (remaining == 1) state <= STOP_LOW;
                            end
                            default: state <= STOP_LOW;
                        endcase
                    end
                end
                RESTART: begin sda_low <= 0; state <= RE_RISE; end
                RE_RISE: begin scl_low <= 0; state <= RE_HIGH; end
                RE_HIGH: if (scl) state <= RE_GUARD;
                RE_GUARD: if (!scl) state <= RE_HIGH;
                          else state <= RE_START;
                RE_START: if (!scl) state <= RE_HIGH;
                          else begin
                              if (!sda) error <= 1;
                              sda_low <= 1;
                              state <= START_HOLD;
                          end
                STOP_LOW: begin sda_low <= 1; state <= STOP_RISE; end
                STOP_RISE: begin scl_low <= 0; state <= STOP_HIGH; end
                STOP_HIGH: if (high_ready) state <= RELEASE;
                RELEASE: begin sda_low <= 0; state <= CHECK; end
                CHECK: begin
                    done <= 1;
                    failed <= error || !sda || !scl;
                    state <= IDLE;
                end
                default: begin
                    state <= IDLE;
                    failed <= 1;
                    done <= 1;
                    scl_low <= 0;
                    sda_low <= 0;
                end
            endcase
        end
    end

`ifdef FORMAL
    // Ranking argument for the hardware parameters. An arbitrary bus may
    // prevent progress through SAMPLE, but can never postpone the timeout.
    logic past_valid = 0;
    always_ff @(posedge clk) begin
        past_valid <= 1;
        if (past_valid) begin
            assert(state <= FREE_SETUP);
            assert(divider < QUARTER);
            if (state != IDLE) begin
                assert(budget <= TIMEOUT);
                assert(phase <= READ && bit_no <= 8);
            end
            if (state == FREE || state == FREE_GUARD || state == FREE_SETUP)
                assert(!sda_low && !scl_low);
            if (state == STOP_HIGH || state == RELEASE || state == CHECK)
                assert(!scl_low);
            if (state == CHECK || state == IDLE) assert(!sda_low && !scl_low);
            if (done) assert(state == IDLE);
            if ($past(reset)) assert(state == IDLE && !done);
            else if ($past(state == IDLE)) begin
                assert(!done);
                if ($past(start)) assert(state == FREE && budget == TIMEOUT && divider == 0);
                else assert(state == IDLE);
            end else begin
                // An unqualified high cannot advance a one-quarter wait.
                // The timeout branch still has priority and releases the bus.
                if (QUARTER >= 4 && $past(budget != 0 && (!scl || !high_seen) &&
                          (state == SAMPLE || state == STOP_HIGH || state == CLEAR_HIGH)))
                    assert(state == $past(state));
                // FREE must pass through FREE_GUARD and FREE_SETUP before pulling lines low.
                if ($past(budget != 0 && state == FREE))
                    assert(!sda_low && !scl_low);
                assert(done == (state == IDLE));
                if ($past(divider != QUARTER-1)) begin
                    assert(!done && budget == $past(budget));
                    assert(divider == $past(divider) + 1'b1);
                end else if ($past(budget == 0)) assert(done && failed);
                else if (!done) assert(divider == 0 && budget + 1'b1 == $past(budget));
            end
        end
    end
`endif
endmodule
