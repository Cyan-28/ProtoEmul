`timescale 1ns/1ps
// pe_packet_fifo: bytes come out in order, undo restores exactly what was there,
// and the levels are right. One arbitrary byte is followed from entry to release.
//
// ASSUMPTION: the run starts in reset. All inputs are otherwise unconstrained.
// The reference counts bytes kept on each side; it does not use the RTL's pointers.
module packet_fifo_fv #(parameter integer DEPTH = 4) (input wire clk, input wire reset_n);
    localparam integer AW = $clog2(DEPTH);
    (* anyseq *) wire flush, push, push_t, push_keep, push_drop, pop, pop_t, pop_keep, pop_rewind, follow;
    (* anyseq *) wire [7:0] data;
    wire push_ready, push_ok, pop_ready, pop_ok;
    wire [7:0] head;
    wire [AW:0] count, used;
    pe_packet_fifo #(.WIDTH(8), .DEPTH(DEPTH)) dut (
        .clk_i(clk), .reset_n_i(reset_n), .flush_i(flush),
        .push_i(push), .push_tentative_i(push_t), .push_data_i(data), .push_keep_i(push_keep), .push_drop_i(push_drop),
        .pop_i(pop), .pop_tentative_i(pop_t), .pop_keep_i(pop_keep), .pop_rewind_i(pop_rewind),
        .push_ready_o(push_ready), .push_accept_o(push_ok), .pop_ready_o(pop_ready), .pop_accept_o(pop_ok),
        .head_o(head), .count_o(count), .used_o(used));

    // Bytes in queue order: taken (tentatively) | unread | hidden (tentatively stored).
    reg [7:0] taken = 0, unread = 0, hidden = 0;
    wire [7:0] hidden_in = hidden + push_ok;
    wire show = push_keep || (push_ok && !push_t);
    wire [7:0] taken_in = taken + pop_ok;
    wire release_all = pop_keep || (pop_ok && !pop_t);
    always @(posedge clk or negedge reset_n)
        if (!reset_n) begin taken <= 0; unread <= 0; hidden <= 0; end
        else if (flush) begin taken <= 0; unread <= 0; hidden <= 0; end
        else begin
            hidden <= (push_drop || show) ? 0 : hidden_in;
            taken <= (pop_rewind || release_all) ? 0 : taken_in;
            unread <= unread + ((!push_drop && show) ? hidden_in : 0)
                             + (pop_rewind ? taken : 0) - ((pop_ok && !pop_rewind) ? 1 : 0);
        end

    // The followed byte's place, counted from the oldest byte still held.
    reg live = 0;
    reg [7:0] value = 0, place = 0;
    wire [7:0] total = taken + unread + hidden;
    wire [7:0] released = (!pop_rewind && release_all) ? taken_in : 0;
    always @(posedge clk or negedge reset_n)
        if (!reset_n) live <= 0;
        else if (flush) live <= 0;
        else if (live) begin
            if (place < released || (push_drop && place >= taken + unread)) live <= 0;
            else place <= place - released;
        end else if (follow && push_ok && !push_drop) begin
            live <= 1; value <= data; place <= total - released;
        end

    reg past = 0;
    always @(posedge clk) begin
        past <= 1;
        if (!past) assume (!reset_n);
        if (past && reset_n) begin
            levels: assert (count == unread && used == total && total <= DEPTH);
            ready: assert (push_ready == (!flush && total != DEPTH) && pop_ready == (!flush && unread != 0));
            if (live) inside: assert (place < total);
            if (live && place == taken && unread != 0) order: assert (head == value);
            c_replay: cover (live && place == taken && taken == 0 && unread == DEPTH && $past(pop_rewind) && $past(taken) == 2);
            c_dropped: cover ($past(push_drop && live) && !live && unread == 1);
            c_late: cover (live && place == taken && taken == DEPTH-1 && unread != 0);
        end
    end
endmodule
