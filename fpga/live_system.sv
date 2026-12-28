// A failed sample invalidates both the in-flight window and the old display.
// A fatal CPU fault latches independently of sensor recovery until reset.
module live_system #(
    parameter integer QUARTER=250, TIMEOUT=8000, SETTLE=10000000, PERIOD=5000000,
    parameter integer STALE_LIMIT=1, STUCK_LIMIT=16,
    parameter bit USE_CUT_ROM=0
) (
    input wire clk, reset, scl_in, sda_in,
    output wire scl_low, sda_low,
    output logic [3:0] led
);
    wire ready, valid, configured, error, saturated, done, fault;
    wire [95:0] sample;
    wire [2:0] prediction;
    wire _unused_sat = saturated;
    mpu6050 #(.QUARTER(QUARTER),.TIMEOUT(TIMEOUT),.SETTLE(SETTLE),.PERIOD(PERIOD),
              .STALE_LIMIT(STALE_LIMIT),.STUCK_LIMIT(STUCK_LIMIT))
        sensor(clk,reset,scl_in,sda_in,scl_low,sda_low,ready,valid,sample,
               configured,error,saturated);
    live_classifier #(.USE_CUT_ROM(USE_CUT_ROM))
        classifier(clk,reset,!configured,valid,ready,sample,done,prediction,fault);
    logic [4:0] progress;
    always_ff @(posedge clk) begin
        if (reset) begin
            progress <= 0;
            led <= 0;
        end else if (error || fault) begin
            progress <= 0;
            led <= 4'hf;
        end else if (!configured) led <= 1;
        else if (done) led <= {1'b1,prediction};
        else if (valid) begin
            progress <= progress+1'b1;
            if (!led[3] || led == 4'hf) led <= {3'b001,progress[2]};
        end
    end
endmodule

module pynq_live (
    input wire clk125, btn0,
    inout wire scl, sda,
    output wire [3:0] led
);
    wire clk, reset, scl_low, sda_low;
    pynq_clock source(clk125,btn0,clk,reset);
    assign scl = scl_low ? 1'b0 : 1'bz;
    assign sda = sda_low ? 1'b0 : 1'bz;
    live_system live(clk,reset,scl,sda,scl_low,sda_low,led);
endmodule
