`timescale 1ns/1ps
module imu_status_tb;
    logic clk=0, reset=1, error=0, valid=0;
    always #5 clk=~clk;
    logic [95:0] sample;
    wire [3:0] led;
    imu_status dut(clk,reset,error,valid,sample,led);
    integer count=0;
    task automatic check(input [95:0] raw, input [2:0] expected);
        sample=raw;
        valid=1;
        @(negedge clk);
        valid=0;
        sample='x;
        repeat(3) @(negedge clk);
        if (led!=={count[3],expected})
            $fatal(1,"diagnostic %h sample %h expected %b got %b",count,raw,expected,led);
        count=count+1;
    endtask
    initial begin
        repeat(3) @(negedge clk);
        if (led!==0) $fatal(1,"reset");
        reset=0;
        @(negedge clk);
        if (led!==3) $fatal(1,"startup");
        repeat (18) check({48'd0,16'd16384,32'd0},1);
        check({48'd0,16'hc000,32'd0},1);
        check({48'd0,16'd13926,32'd0},4);
        check({48'd0,16'd13927,32'd0},1);
        check({48'd0,16'd18841,32'd0},1);
        check({48'd0,16'd18842,32'd0},4);
        check({48'd0,16'h8000,16'h8000,16'h8000},4);
        check({16'd2620,16'd0,-16'd2620,16'd0,16'd16384,16'd0},1);
        check({16'd2621,32'd0,16'd16384,32'd0},2);
        check({16'd0,-16'd2621,16'd0,32'd0,16'd16384},2);
        check({32'd0,16'h8000,48'd0},2);
        valid=1;
        @(negedge clk);
        valid=0;
        error=1;
        repeat(4) @(negedge clk);
        if (led!==15) $fatal(1,"sensor error");
        error=0;
        count=0;
        check({48'd0,16'd0,16'd16384,16'd0},1);
        $display("IMU STATUS PASS: heartbeat, gravity, rotation, signed limits, recovery");
        $finish;
    end
endmodule
