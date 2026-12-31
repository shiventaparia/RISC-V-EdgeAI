`timescale 1ns/1ps
// Independent pin-level slave. Decode the address and register writes, drive
// ACKs and data on SCL falling edges, and check the controller's final NACK.
module live_system_tb #(parameter VECTORS=48, parameter NOMINAL=0);
    localparam Q=NOMINAL ? 250 : 5;
    // Leave room for CPU completion before the blocking slave task resumes.
    localparam PERIOD=NOMINAL ? 5000000 : 6000;
    localparam TIMEOUT=NOMINAL ? 8000 : 800;
    localparam SETTLE=NOMINAL ? 10000000 : 80;
    logic clk=0, reset=1, slave_low=0, stretch=0;
    always #5 clk=~clk;
    tri1 scl, sda;
    wire scl_low, sda_low;
    assign scl = scl_low || stretch ? 1'b0 : 1'bz;
    assign sda = sda_low || slave_low ? 1'b0 : 1'bz;
    wire [3:0] led;
    live_system #(.QUARTER(Q),.TIMEOUT(TIMEOUT),.SETTLE(SETTLE),.PERIOD(PERIOD))
        dut(clk,reset,scl,sda,scl_low,sda_low,led);
    wire [3:0] diagnostics;
    imu_status monitor(clk,reset,dut.error,dut.valid,dut.sample,diagnostics);

    logic [95:0] samples [0:40*VECTORS-1];
    logic [31:0] expected [0:17*VECTORS-1];
    integer accepted=0, results=0, cycles=0, start_at, bus_period;
    integer trace_file=0;
    time trace_start;
    always @(sda or scl or stretch or sda_low or slave_low)
        if (trace_file)
            $fdisplay(trace_file,"%0d,%b,%b,%b,%b,%b",$time-trace_start,scl,sda,stretch,sda_low,slave_low);
    always @(posedge clk) begin
        cycles <= cycles+1;
        if (cycles > (NOMINAL ? 40000000 : 1200000))
            $fatal(1,"I2C timeout: accepted=%0d results=%0d state=%0d error=%b",accepted,results,dut.sensor.state,dut.error);
        if (dut.valid) accepted <= accepted+1;
        if (dut.done) results <= results+1;
    end
    time last_rise, last_fall;
    always @(posedge scl) begin
        if (NOMINAL && last_fall && $time-last_fall < 4700) $fatal(1,"SCL low too short");
        last_rise=$time;
    end
    always @(negedge scl) begin
        if (NOMINAL && last_rise && $time-last_rise < 4000) $fatal(1,"SCL high too short");
        last_fall=$time;
    end

    task automatic start_bit;
        @(negedge sda);
        if (!scl) $fatal(1,"missing START");
        @(negedge scl);
    endtask
    task automatic stop_bit;
        @(posedge scl);
        if (sda) $fatal(1,"STOP setup");
        @(posedge sda);
        if (!scl) $fatal(1,"missing STOP");
    endtask
    task automatic receive(input [7:0] want, input bit nack);
        logic [7:0] got;
        for (integer b=7;b>=0;b=b-1) begin
            @(posedge scl);
            got[b]=sda;
            @(negedge scl);
        end
        if (got!==want) $fatal(1,"slave expected %h got %h",want,got);
        #1 slave_low=!nack;
        @(posedge scl);
        if (sda!==nack || sda_low) $fatal(1,"controller did not release SDA");
        @(negedge scl);
        #1 slave_low=0;
    endtask
    task automatic send(input [7:0] value, input bit last_byte);
        for (integer b=7;b>=0;b=b-1) begin
            #1 slave_low=!value[b];
            @(posedge scl);
            if (sda_low || sda!==value[b]) $fatal(1,"read contention bit %0d at sample %0d",b,accepted);
            @(negedge scl);
        end
        #1 slave_low=0;
        @(posedge scl);
        if (sda!==last_byte) $fatal(1,"incorrect read ACK/NACK");
        @(negedge scl);
    endtask
    task automatic pointer(input [7:0] address);
        start_bit();
        receive(8'hd0,0);
        receive(address,0);
    endtask
    task automatic write_reg(input [7:0] address, input [7:0] value);
        pointer(address);
        receive(value,0);
        stop_bit();
    endtask
    task automatic read_reg(input [7:0] address, input [7:0] value);
        pointer(address);
        start_bit();
        receive(8'hd1,0);
        send(value,1);
        stop_bit();
    endtask
    task automatic configure;
        logic [15:0] pair;
        read_reg(8'h75,8'h68);
        write_reg(8'h6b,8'h80);
        for (integer i=0;i<6;i=i+1) begin
            case (i)
                0: pair=16'h6b01;
                1: pair=16'h1a05;
                2: pair=16'h1909;
                3: pair=16'h1b00;
                4: pair=16'h1c00;
                5: pair=16'h3801;
            endcase
            write_reg(pair[15:8],pair[7:0]);
            read_reg(pair[15:8],pair[7:0]);
        end
        start_at=0;
    endtask
    task automatic burst(input [95:0] axes, input bit fresh, input bit pause_bus);
        logic [119:0] bytes;
        integer prior;
        prior=accepted;
        // Temperature deliberately differs from all six axes.
        bytes={7'd0,fresh,axes[15:0],axes[31:16],axes[47:32],16'ha5c3,
               axes[63:48],axes[79:64],axes[95:80]};
        start_bit();
        if (start_at!=0 && cycles-start_at!=PERIOD)
            $fatal(1,"poll interval %d",cycles-start_at);
        if (start_at!=0) bus_period=cycles-start_at;
        start_at=cycles;
        receive(8'hd0,0);
        receive(8'h3a,0);
        start_bit();
        receive(8'hd1,0);
        if (pause_bus) begin
            if ($test$plusargs("TRACE_STRETCH") && results==0) begin
                trace_file=$fopen("stretch.csv","w");
                trace_start=$time;
                $fdisplay(trace_file,"ns,scl,sda,stretch,master_low,slave_low");
            end
            stretch=1;
            if ($test$plusargs("LATE_SDA")) begin
                // Negative control reproducing the original BFM timing bug.
                repeat(7*Q) @(negedge clk);
                stretch=0;
                send(bytes[119:112],0);
            end else begin
                // Set up bit seven before the first delayed rising edge.
                fork
                    begin
                        // At the board ratio release just before a sample
                        // tick, where the old controller cut SCL high short.
                        repeat(NOMINAL ? (7*Q - Q/10) : 7*Q) @(negedge clk);
                        stretch=0;
                    end
                    send(bytes[119:112],0);
                join
            end
            if (trace_file) begin
                $fclose(trace_file);
                trace_file=0;
            end
        end
        for (integer j=pause_bus ? 13 : 14;j>=0;j=j-1) send(bytes[j*8 +: 8],j==0);
        stop_bit();
        repeat(Q+6) @(negedge clk);
        if (fresh && axes!=0 && !(&axes)) begin
            if (accepted!=prior+1 || dut.sample!==axes || dut.error)
                $fatal(1,"burst conversion %h => %h",axes,dut.sample);
        end else if (accepted!=prior || !dut.error) $fatal(1,"accepted bad sample");
    endtask
    task automatic check_error;
        repeat(Q+6) @(negedge clk);
        if (led!==15 || diagnostics!==15 || dut.configured || !dut.error || dut.valid)
            $fatal(1,"expected sensor fault, LED=%b",led);
    endtask
    task automatic classify(input integer k);
        integer prior;
        prior=results;
        for (integer n=0;n<40;n=n+1)
            burst(samples[k*40+n],1,n==12);
        if (results!=prior) $fatal(1,"early classification");
        wait(dut.done);
        repeat(2) @(negedge clk);
        if (results!=prior+1 || led!=={1'b1,expected[k*17+16][2:0]})
            $fatal(1,"bad live LED %b",led);
        for (integer j=0;j<17;j=j+1)
            if (dut.classifier.system_i.ram[j]!==expected[k*17+j])
                $fatal(1,"live window %0d word %0d",k,j);
    endtask
    initial begin
        $readmemh("raw.hex",samples);
        $readmemh("tests.hex",expected);
        repeat(6) @(negedge clk);
        reset=0;
        if (NOMINAL) begin
            configure();
            burst(samples[320],1,1);
            burst(samples[321],1,0);
            $display("NOMINAL PASS: 100 MHz clock, stretched and normal SCL limits, poll period %0d",bus_period);
            $finish;
        end
        // Check hung clock, nine-clock bus recovery, NACK and ID/config checks.
        stretch=1;
        wait(dut.error);
        check_error();
        stretch=0;
        slave_low=1;
        @(negedge scl);
        repeat (9) @(posedge scl);
        @(negedge scl);
        #1 slave_low=0;
        stop_bit();
        check_error();
        start_bit();
        receive(8'hd0,1);
        stop_bit();
        check_error();
        read_reg(8'h75,8'h71);
        check_error();
        read_reg(8'h75,8'h68);
        write_reg(8'h6b,8'h80);
        write_reg(8'h6b,1);
        read_reg(8'h6b,0);
        check_error();
        configure();
        burst(0,1,0);
        check_error();
        configure();
        burst({96{1'b1}},1,0);
        check_error();
        configure();
        // A stale reading just before completion must discard all 39 samples.
        for (integer j=0;j<39;j=j+1) burst(samples[320+j],1,0);
        burst(samples[359],0,0);
        check_error();
        if (results!=0) $fatal(1,"incomplete window classified");
        configure();
        classify(9);
        classify(8);
        // Timeout partway through another burst, invalidating the display.
        pointer(8'h3a);
        start_bit();
        receive(8'hd1,0);
        send(8'h01,0);
        $display("DEMO: holding SCL low mid-burst at cycle %0d, last class LED=%b",cycles,led);
        stretch=1;
        wait(dut.error);
        check_error();
        $display("DEMO: timeout detected at cycle %0d, invalidated LED=%b",cycles,led);
        stretch=0;
        configure();
        classify(10);
        $display("DEMO: after reconfiguration and 40 fresh samples, LED=%b at cycle %0d",led,cycles);
        reset=1;
        repeat(5) @(negedge clk);
        if (led!==0 || !scl || !sda || accepted!=159 || results!=3)
            $fatal(1,"reset or counts %d %d",accepted,results);
        $display("I2C PASS: 159 samples, 3 predictions, errors, reset and recovery");
        $finish;
    end
endmodule
