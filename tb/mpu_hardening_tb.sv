`timescale 1ns/1ps
// Verify mpu6050 hardening: stuck-constant detection, rail saturation flag,
// and transient stale-sample tolerance (STALE_LIMIT=2).
module mpu_hardening_tb #(parameter integer STUCK_LIMIT=16);
    localparam integer Q=5, PERIOD=6000, TIMEOUT=800, SETTLE=80;
    logic clk=0, reset=1, slave_low=0;
    always #5 clk=~clk;
    tri1 scl, sda;
    wire scl_low, sda_low;
    assign scl = scl_low ? 1'b0 : 1'bz;
    assign sda = (sda_low || slave_low) ? 1'b0 : 1'bz;

    wire sample_valid, configured, error, saturated;
    wire [95:0] sample;
    mpu6050 #(.QUARTER(Q),.TIMEOUT(TIMEOUT),.SETTLE(SETTLE),.PERIOD(PERIOD),
              .STALE_LIMIT(2),.STUCK_LIMIT(STUCK_LIMIT)) dut(
        clk,reset,scl,sda,scl_low,sda_low,1'b1,sample_valid,sample,configured,error,saturated);

    integer accepted=0, cycles=0;
    always @(posedge clk) begin
        cycles <= cycles + 1;
        if (cycles > 200000) $fatal(1,"mpu_hardening_tb timeout");
        if (sample_valid) accepted <= accepted + 1;
    end

    task automatic start_bit;
        @(negedge sda);
        if (!scl) $fatal(1,"missing START");
        @(negedge scl);
    endtask
    task automatic stop_bit;
        @(posedge scl);
        @(posedge sda);
    endtask
    task automatic receive(input [7:0] want);
        logic [7:0] got;
        for (integer b=7;b>=0;b=b-1) begin
            @(posedge scl); got[b]=sda; @(negedge scl);
        end
        if (got !== want) $fatal(1,"got %h want %h",got,want);
        #1 slave_low=1; @(posedge scl); @(negedge scl); #1 slave_low=0;
    endtask
    task automatic send(input [7:0] val, input bit last_b);
        for (integer b=7;b>=0;b=b-1) begin
            #1 slave_low=!val[b]; @(posedge scl); @(negedge scl);
        end
        #1 slave_low=0; @(posedge scl);
        if (sda !== last_b) $fatal(1,"bad ACK/NACK");
        @(negedge scl);
    endtask
    task automatic read_reg(input [7:0] addr, input [7:0] val);
        start_bit(); receive(8'hd0); receive(addr);
        start_bit(); receive(8'hd1); send(val,1); stop_bit();
    endtask
    task automatic write_reg(input [7:0] addr, input [7:0] val);
        start_bit(); receive(8'hd0); receive(addr); receive(val); stop_bit();
    endtask
    task automatic configure;
        logic [15:0] pair;
        read_reg(8'h75,8'h68);
        write_reg(8'h6b,8'h80);
        for (integer i=0;i<6;i=i+1) begin
            case (i)
                0: pair=16'h6b01; 1: pair=16'h1a05; 2: pair=16'h1909;
                3: pair=16'h1b00; 4: pair=16'h1c00; default: pair=16'h3801;
            endcase
            write_reg(pair[15:8],pair[7:0]);
            read_reg(pair[15:8],pair[7:0]);
        end
    endtask
    task automatic burst(input [95:0] axes, input bit fresh);
        logic [119:0] bytes;
        bytes = {7'd0,fresh,axes[15:0],axes[31:16],axes[47:32],16'h1234,
                 axes[63:48],axes[79:64],axes[95:80]};
        start_bit(); receive(8'hd0); receive(8'h3a);
        start_bit(); receive(8'hd1);
        for (integer j=14;j>=0;j=j-1) send(bytes[j*8 +: 8], j==0);
        stop_bit();
        repeat(Q+6) @(negedge clk);
    endtask

    initial begin
        repeat(5) @(negedge clk);
        reset=0;
        configure();
        // 1) Normal sample, then single stale sample must NOT fault (STALE_LIMIT=2).
        burst(96'h0001_0002_0003_0004_0005_0006, 1);
        if (accepted != 1 || error || saturated) $fatal(1,"initial sample failed");
        burst(96'h0001_0002_0003_0004_0005_0007, 0);
        if (error || accepted != 1) $fatal(1,"single stale poll wrongly faulted");
        // 2) Rail saturation flag asserts cleanly on +32767 without faulting.
        burst(96'h0001_0002_0003_0004_0005_7fff, 1);
        if (!saturated || error || accepted != 2) $fatal(1,"saturation flag missing");
        // 3) Second consecutive stale sample DOES fault!
        burst(96'h0001_0002_0003_0004_0005_0008, 0);
        burst(96'h0001_0002_0003_0004_0005_0009, 0);
        if (!error || configured) $fatal(1,"double stale poll failed to fault");
        // 4) Reconfigure and exercise the exact threshold after recovery.
        configure();
        for (integer k=1; k<STUCK_LIMIT; k=k+1) begin
            burst(96'h0010_0020_0030_0040_0050_0060, 1);
            if (error || !configured || accepted != 2+k)
                $fatal(1,"stuck triggered too early at sample %0d",k);
        end
        burst(96'h0010_0020_0030_0040_0050_0060, 1);
        if (!error || configured || accepted != 1+STUCK_LIMIT)
            $fatal(1,"stuck-constant sensor not rejected");
        $display("MPU HARDENING PASS: stale tolerance, saturation, stuck limit=%0d",STUCK_LIMIT);
        $finish;
    end
endmodule
