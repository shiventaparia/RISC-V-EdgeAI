`timescale 1ns/1ps
// Check externally visible edges at the board ratio. A target holds SCL low
// beyond the controller's release, then lets it rise between system clocks.
module imu_i2c_timing_tb;
    logic clk=0, reset=1, start=0, stretch=0, stuck=0;
    always #5 clk=~clk;
    wire scl_low, sda_low, done, failed;
    tri1 scl, sda;
    assign scl = scl_low || stretch ? 1'b0 : 1'bz;
    assign sda = sda_low || stuck ? 1'b0 : 1'bz;
    imu_i2c dut(.clk(clk), .reset(reset), .start(start),
                .reg_addr(8'h75), .wr_data(8'h00), .length(4'd1),
                .done(done), .failed(failed), .data(),
                .scl_in(scl), .sda_in(sda), .scl_low(scl_low), .sda_low(sda_low));

    time min_data=100000, min_clear=100000, min_stop=100000;
    integer violations=0;
    integer trace_file=0;
    string trace_path;

    // Enter with SCL driven low. No hierarchical state probes.
    task automatic pulse(input integer delay_ns, input bit is_stop, output time width);
        time rise;
        #1 stretch=1;
        @(negedge scl_low);
        #(delay_ns) stretch=0;
        @(posedge scl);
        rise=$time;
        if (is_stop) begin
            if (sda !== 0) $fatal(1,"expected SDA low before STOP");
            @(posedge sda);
            if (scl !== 1) $fatal(1,"missing STOP");
        end else @(negedge scl);
        width=$time-rise;
        if (width < 4000) violations=violations+1;
        if (delay_ns==0 && width!=5000) $fatal(1,"unstretched interval changed");
    endtask

    task automatic transaction(input integer delay_ns, input bit clear_bus);
        time width, high_ns;
        @(negedge clk);
        stuck=clear_bus;
        start=1;
        @(negedge clk);
        start=0;
        @(negedge scl);
        // For bus recovery, release SDA in the first low phase. Otherwise
        // leave the address unacknowledged so both cases end with STOP.
        #1 stuck=0;
        pulse(delay_ns,0,width);
        high_ns=width;
        if (clear_bus) begin
            if (width<min_clear) min_clear=width;
        end else begin
            if (width<min_data) min_data=width;
            repeat(8) @(negedge scl);
        end
        pulse(delay_ns,1,width);
        if (width<min_stop) min_stop=width;
        if (trace_file)
            $fdisplay(trace_file,"%0d,%0d,%0d,%0d",delay_ns,clear_bus,high_ns,width);
        @(posedge done);
        if (!failed || scl!==1 || sda!==1) $fatal(1,"expected error and released bus");
    endtask

    initial begin
        if ($value$plusargs("CSV=%s",trace_path)) begin
            trace_file=$fopen(trace_path,"w");
            if (!trace_file) $fatal(1,"cannot open %s",trace_path);
            $fdisplay(trace_file,"stretch_ns,bus_clear,scl_high_ns,stop_setup_ns");
        end
        repeat(8) @(negedge clk);
        reset=0;
        transaction(0,0);
        transaction(0,1);
        // One full 250-clock quarter plus each possible release phase.
        for (integer i=0; i<250; i=i+1) begin
            transaction(2501+10*i,0);
            transaction(2501+10*i,1);
        end
        if (trace_file) $fclose(trace_file);
        $display("Minimum ns: data=%0d clear=%0d STOP=%0d violations=%0d",
                 min_data,min_clear,min_stop,violations);
        if (violations) $fatal(1,"SCL high or STOP setup below 4 us");
        $display("I2C TIMING PASS: 250 release phases, 502 transactions");
        $finish;
    end
    initial #50000000 $fatal(1,"timing sweep timed out");
endmodule
