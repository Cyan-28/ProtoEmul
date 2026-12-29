`timescale 1ns/1ps
// The channel link between two queues that may refuse at any time, as during a program change.
// It also keeps the rule that long_queues_fv.sv assumes of whoever writes a send queue: a byte is only
// offered when there is room, and after a clock in which there was room and nothing was written.
module channel_link_fv (
    input wire clk_i, input wire reset_n_i, on_i, clear_i, ready_i, space_i,
    input wire [7:0] data_i,
    (* anyseq *) input wire give, (* anyseq *) input wire accept
);
    wire take, put;
    wire [7:0] data;
    wire [1:0] state;
    wire taken = take && give, put_done = put && accept;
    pe_channel_link link (.clk_i(clk_i), .reset_n_i(reset_n_i), .on_i(on_i), .clear_i(clear_i),
        .ready_i(ready_i), .take_o(take), .taken_i(taken), .data_i(data_i),
        .space_i(space_i), .put_o(put), .put_done_i(put_done), .data_o(data), .state_o(state));
    reg started = 0;
    always @(posedge clk_i) started <= 1;
    always @* assume (reset_n_i == started);

    // What is between the queues, kept separately: nothing, or this byte.
    reg waiting = 0, rested = 0;
    reg [7:0] expected;
    reg [2:0] passed = 0;
    always @(posedge clk_i) if (started) begin
        rested <= space_i && !put;
        if (taken) begin waiting <= 1; expected <= data_i; end
        else if (put_done) begin waiting <= 0; if (passed != 7) passed <= passed + 1'b1; end
        if (!on_i || clear_i) begin waiting <= 0; passed <= 0; end
    end
    always @* if (started) begin
        assert (state[1] == waiting);
        assert (state[0] == rested);
        if (waiting) assert (data == expected);
        if (take) assert (on_i && ready_i && !waiting);
        if (put) assert (on_i && waiting && space_i && rested && data == expected);
        // Nothing waits without a reason.
        if (on_i && !waiting && ready_i) assert (take);
        if (on_i && waiting && space_i && rested) assert (put);
        cover (passed == 3 && !waiting);
        cover (waiting && put && !accept);
    end
endmodule
