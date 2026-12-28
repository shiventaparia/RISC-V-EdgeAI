// A complete window owns the input loader until all six words are in RAM.
// The RV32 core is held in reset outside RUN. A stalled CPU cannot silently
// leave a stale prediction on the display.
module live_classifier (
    input wire clk, reset,
    input wire sample_valid,
    output wire sample_ready,
    input wire [95:0] sample,
    output logic result_valid,
    output logic [2:0] prediction,
    output logic fault
);
    wire [191:0] features;
    wire vector_valid;
    logic [2:0] word_index;
    logic running;
    logic [11:0] elapsed;
    wire load = vector_valid && !running && !fault;
    wire finish_load = load && word_index == 5;
    wire [3:0] status;

    imu_features extractor(clk,reset,sample_valid,sample_ready,sample,
                           vector_valid,finish_load,features);
    har_system #(.OVERLAP_DOT4(1),.FAST_FETCH(1)) system_i(
        .clk(clk),.reset(reset || !running),.led(status),
        .load_input(load),.input_word(word_index),
        .input_data(features[32*word_index +: 32]));

    always_ff @(posedge clk) begin
        result_valid <= 0;
        if (reset) begin
            word_index <= 0;
            running <= 0;
            elapsed <= 0;
            fault <= 0;
            prediction <= 0;
        end else if (running) begin
            elapsed <= elapsed + 1;
            if (status[3]) begin
                running <= 0;
                if (status[2:0] >= 6) fault <= 1;
                else begin
                    prediction <= status[2:0];
                    result_valid <= 1;
                end
            end else if (&elapsed) begin
                running <= 0;
                fault <= 1;
            end
        end else if (load) begin
            if (finish_load) begin
                word_index <= 0;
                running <= 1;
                elapsed <= 0;
            end else word_index <= word_index + 1;
        end
    end
endmodule
