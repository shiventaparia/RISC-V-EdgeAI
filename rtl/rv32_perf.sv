// Project-local read-only counters. Reads sample the count before retirement.
module rv32_perf(
    input logic clk, reset, halted,
    input logic retire, retire_dot, fetch_wait, data_wait, dot_wait,
    input logic [2:0] index,
    output logic [31:0] value
);
    logic [31:0] cycles, retired, dots, fetch_stalls, data_stalls, dot_stalls;
    always_ff @(posedge clk) begin
        if (reset) begin
            cycles <= 0;
            retired <= 0;
            dots <= 0;
            fetch_stalls <= 0;
            data_stalls <= 0;
            dot_stalls <= 0;
        end else if (!halted) begin
            cycles <= cycles + 1;
            if (retire)     retired <= retired + 1;
            if (retire_dot) dots <= dots + 1;
            if (fetch_wait) fetch_stalls <= fetch_stalls + 1;
            if (data_wait)  data_stalls <= data_stalls + 1;
            if (dot_wait)   dot_stalls <= dot_stalls + 1;
        end
    end
    always @* begin
        case (index)
            0: value = cycles;
            1: value = retired;
            2: value = dots;
            3: value = fetch_stalls;
            4: value = data_stalls;
            5: value = dot_stalls;
            default: value = 0;
        endcase
    end
endmodule
