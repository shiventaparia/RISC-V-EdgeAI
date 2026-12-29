// Repeat the first verified BandX replay between two clocked idle intervals.
// Keep the LEDs dark throughout all three measurement periods.
module energy_batch #(
    parameter integer BATCH=1000000, IDLE_CLOCKS=1000000000,
    parameter [3:0] EXPECTED=4'h8
) (
    input wire clk, reset,
    output logic active,
    output wire [3:0] led
);
    localparam [2:0] BEFORE=0, RESTART=1, RUN=2, AFTER=3, FINISH=4, FAULT=5;
    logic [2:0] state;
    logic [29:0] timer;
    logic [19:0] completed;
    wire [3:0] result;
    assign led = state==FINISH ? 4'he : state==FAULT ? 4'hf : 4'd0;
    har_system #(.OVERLAP_DOT4(1),.FAST_FETCH(1)) replay(
        clk,reset || state!=RUN,result,1'b0,3'd0,32'd0);
    always_ff @(posedge clk) begin
        if (reset) begin
            state <= BEFORE;
            active <= 0;
            completed <= 0;
            timer <= 0;
        end else case (state)
            BEFORE, AFTER: if (timer==IDLE_CLOCKS-1) begin
                timer <= 0;
                active <= state==BEFORE;
                state <= state==BEFORE ? RESTART : FINISH;
            end else timer <= timer + 1'b1;
            RESTART: begin
                state <= RUN;
                timer <= 0;
            end
            RUN: if (result[3]) begin
                timer <= 0;
                active <= result==EXPECTED && completed!=BATCH-1;
                if (result!=EXPECTED) state <= FAULT;
                else begin
                    completed <= completed+1'b1;
                    state <= completed==BATCH-1 ? AFTER : RESTART;
                end
            end else if (timer==4095) begin state <= FAULT; active <= 0; end
            else timer <= timer + 1'b1;
            FINISH, FAULT: state <= state;
            default: begin state <= FAULT; active <= 0; end
        endcase
    end
endmodule

module pynq_energy(input wire clk125,btn0,output wire active,output wire [3:0] led);
    wire clk,reset;
    pynq_clock source(clk125,btn0,clk,reset);
    energy_batch batch(clk,reset,active,led);
endmodule
