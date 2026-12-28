`timescale 1ns/1ps
// The CPU reads golden words only after inference. Also check them externally
// at the class store, so a broken firmware comparison cannot pass silently.
module board_selftest_tb;
    logic clk=0, reset=1;
    always #5 clk=~clk;
    wire [3:0] led;
    har_system #(.OVERLAP_DOT4(1), .FAST_FETCH(1), .SELFTEST(1)) dut(clk,reset,led,1'b0,3'd0,32'd0);
    logic [31:0] golden [0:203];
    integer cycles, windows, checks, dots;
    always @(posedge clk) begin
        if (reset) begin
            cycles<=0; windows<=0; checks<=0; dots<=0;
        end else begin
            cycles<=cycles+1;
            if (cycles>=40000) $fatal(1,"self-test timeout");
            if (dut.cpu.issue) dots<=dots+1;
            if (dut.valid && dut.d_ready) begin
                if (|dut.strobe && (dut.addr<24 || dut.addr>64))
                    $fatal(1,"store outside scratch region");
                if (dut.addr==64 && dut.strobe==15 && dut.wd!=6) begin
                    if (windows>=12 || dut.wd !== golden[windows*17+16])
                        $fatal(1,"incorrect prediction at window %0d",windows);
                    for (integer j=6;j<16;j=j+1)
                        if (dut.ram[j] !== golden[windows*17+j])
                            $fatal(1,"bad hidden value or score at word %0d",j);
                    windows<=windows+1;
                end
                if (!dut.strobe && dut.addr>=640 && (dut.addr-640)%68>=24)
                    checks<=checks+1;
            end
        end
    end
    task automatic replay(input integer corrupt);
        begin
            reset=1;
            repeat (3) @(negedge clk);
            if (led !== 0) $fatal(1,"reset failed");
            if (corrupt>=0) dut.ram[160+corrupt]=golden[corrupt]^1;
            reset=0;
            while (led[3] !== 1) @(negedge clk);
            if (corrupt<0) begin
                if (led !== 4'he || dut.halted !== 1 || dut.fault !== 0 ||
                    windows!=12 || checks!=132 || dots!=1440)
                    $fatal(1,"incomplete test windows=%0d checks=%0d dots=%0d",windows,checks,dots);
                $display("SELFTEST PASS: %0d windows, %0d comparisons, %0d cycles",windows,checks,cycles);
            end else begin
                if (led !== 4'hf || dut.fault !== 1 || windows!=corrupt/17+1 ||
                    checks!=11*(corrupt/17)+corrupt%17-5)
                    $fatal(1,"missed or late failure at record word %0d",corrupt);
                dut.ram[160+corrupt]=golden[corrupt];
            end
        end
    endtask
    initial begin
        $readmemh("tests.hex",golden);
        repeat(2) @(negedge clk);
        reset=0;
        repeat(500) @(negedge clk); // restart in the middle of a window
        replay(-1);
        replay(6);            // first hidden word
        replay(5*17+10);      // logit in window six
        replay(11*17+16);     // last prediction
        replay(-1);
        $display("SELFTEST FAULT PASS: hidden, logit, class, reset recovery");
        $finish;
    end
endmodule
