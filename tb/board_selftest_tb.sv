`timescale 1ns/1ps
// The CPU reads golden words only after inference. Also check them externally
// at the class store, so a broken firmware comparison cannot pass silently.
module board_selftest_tb #(parameter bit SWEEP=0);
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
            // Leave room for a complete run after the injected timeout.
            if (cycles>=60000) $fatal(1,"self-test timeout");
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
    task automatic restart;
        reset=1;
        repeat (3) @(negedge clk);
        if (led !== 0) $fatal(1,"reset failed");
    endtask

    task automatic replay(input integer corrupt);
        begin
            restart();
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

    // Each defective program must still reach an ordinary EBREAK after
    // storing 6. An ECALL or unrelated exception would mask a broken guard.
    task automatic false_pass(input integer pc_word, input [31:0] original, mask,
                              input integer n_windows, n_reads, corrupt);
        restart();
        if (dut.rom[pc_word] !== original) $fatal(1,"firmware changed at word %0d",pc_word);
        dut.rom[pc_word]=original ^ mask;
        if (corrupt>=0) dut.ram[160+corrupt]=golden[corrupt]^1;
        reset=0;
        while (led[3] !== 1) @(negedge clk);
        if (led!==4'hf || dut.halted!==1 || dut.fault!==0 || dut.error!==0 ||
            dut.complete!==1 || windows!=n_windows || checks!=n_reads)
            $fatal(1,"word %0d: led=%b windows=%0d reference reads=%0d",pc_word,led,windows,checks);
        if (corrupt<0 || !SWEEP)
            $display("GUARD REJECT: ROM[%0d] windows=%0d reference reads=%0d",pc_word,windows,checks);
        dut.rom[pc_word]=original;
        if (corrupt>=0) dut.ram[160+corrupt]=golden[corrupt];
    endtask

    task automatic hang;
        logic [31:0] first;
        restart();
        first=dut.rom[0];
        dut.rom[0]=32'h0000006f; // JAL x0,0 keeps fetching forever
        reset=0;
        while (led[3] !== 1) @(negedge clk);
        if (led!==4'hf || cycles!=32768 || dut.halted!==0 || dut.fault!==0)
            $fatal(1,"watchdog: led=%b cycles=%0d",led,cycles);
        dut.rom[0]=first;
        // Now allow the very same boot to finish. Only reset can clear the fault.
        while (dut.halted !== 1) begin
            @(negedge clk);
            if (led!==4'hf) $fatal(1,"lost timeout while recovering");
        end
        repeat(4) @(negedge clk);
        if (led!==4'hf || dut.complete!==1 || dut.fault!==0 || windows!=12 || checks!=132)
            $fatal(1,"late completion was missing or masked timeout");
        $display("GUARD TIMEOUT PASS: 32768 clocks, late completion blocked");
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
        // Flip BNE to BEQ on the record or comparison loop respectively.
        false_pass(81,32'hecd112e3,32'h1000,1,11,-1);
        false_pass(79,32'hfe7296e3,32'h1000,12,12,-1);
        // Substitute the scratch pointer for the reference pointer.
        false_pass(75,32'h00032783,32'h18000,12,0,-1);
        // Compare x14 to itself. Even a full count cannot prove equality.
        if (SWEEP) begin
            for (integer record=0; record<12; record=record+1)
                for (integer word_no=6; word_no<=16; word_no=word_no+1)
                    false_pass(76,32'h02f71263,32'h100000,12,132,record*17+word_no);
            $display("GUARD SWEEP PASS: 132 independent bit-0 corruptions with firmware comparison disabled");
        end else false_pass(76,32'h02f71263,32'h100000,12,132,11*17+16);
        hang();
        replay(-1);
        $display("SELFTEST GUARD PASS: skipped work, wrong address, mismatch, timeout, reset");
        $finish;
    end
endmodule
