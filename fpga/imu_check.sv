// Independent board bring-up image. A heartbeat and simple physical checks
// separate bus or mounting problems from a model's classification errors.
module imu_status (
    input wire clk, reset, error, valid,
    input wire [95:0] sample,
    output logic [3:0] led
);
    wire signed [15:0] ax=sample[15:0], ay=sample[31:16], az=sample[47:32];
    wire signed [15:0] gx=sample[63:48], gy=sample[79:64], gz=sample[95:80];
    function automatic fast(input signed [15:0] v);
        fast = v > 2620 || v < -2620; // 20 degrees/s
    endfunction
    logic [31:0] xx, yy, zz, norm2;
    logic moving, rotating;
    logic [1:0] pipe;
    logic [3:0] count;
    // 3 * 32768^2 fits an unsigned 32-bit word.
    always_ff @(posedge clk) begin
        if (valid) begin
            xx <= ax * ax;
            yy <= ay * ay;
            zz <= az * az;
            rotating <= fast(gx) || fast(gy) || fast(gz);
        end
        norm2 <= xx + yy + zz;
        moving <= rotating;
        if (reset || error) begin
            pipe <= 0;
            count <= 0;
            led <= reset ? 4'd0 : 4'hf;
        end else begin
            pipe <= {pipe[0],valid};
            if (pipe[1]) begin
                // Squared 0.85 g and 1.15 g bounds, rounded inward.
                count <= count+1'b1;
                if (moving) led <= {count[3],3'b010};
                else if (norm2 < 193944617 || norm2 > 355005890)
                    led <= {count[3],3'b100};
                else led <= {count[3],3'b001};
            end else if (led==0) led <= 4'b0011;
        end
    end
endmodule

module pynq_imu_check (
    input wire clk125, btn0,
    inout wire scl, sda,
    output wire [3:0] led
);
    wire clk, reset, scl_low, sda_low, valid, configured, error, saturated;
    wire [95:0] sample;
    pynq_clock source(clk125,btn0,clk,reset);
    assign scl = scl_low ? 1'b0 : 1'bz;
    assign sda = sda_low ? 1'b0 : 1'bz;
    mpu6050 sensor(clk,reset,scl,sda,scl_low,sda_low,1'b1,valid,sample,configured,error,saturated);
    imu_status monitor(clk,reset,error,valid,sample,led);
endmodule
