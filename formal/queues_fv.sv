`timescale 1ns/1ps
// Formal harness for pe_channel_queues: P10 component properties requested in
// docs/development-notes/gpt-queues-handoff.md section 7 item 2 - default preservation, frozen
// policy, exactly-once flush, abort priority, and no accepted host effect on a
// retry edge. Plus the three-outcome host contract from section 3.
//
// Immediate assertions only. Free inputs are (* anyseq *), so commit, success,
// abort, host and program requests race freely, including stale and repeated
// success and simultaneous success/abort.
module queues_fv #(
    parameter integer DEPTH = 2
) (
    input wire clk,
    input wire reset_n
);
    localparam integer AW = (DEPTH <= 1) ? 1 : $clog2(DEPTH);

    (* anyseq *) wire        commit_accept;
    (* anyseq *) wire [1:0]  commit_flush;
    (* anyseq *) wire        activation_success;
    (* anyseq *) wire        activation_abort;
    (* anyseq *) wire        host_tx_push;
    (* anyseq *) wire [7:0]  host_tx_data;
    (* anyseq *) wire        host_rx_pop;
    (* anyseq *) wire        program_allow;
    (* anyseq *) wire        program_tx_pop;
    (* anyseq *) wire        program_rx_push;
    (* anyseq *) wire [7:0]  program_rx_data;

    wire update_pending, activation_consumed;
    wire [1:0] frozen_flush, flush_applied;
    wire host_tx_accept, host_tx_retry, host_tx_block;
    wire host_rx_accept, host_rx_retry, host_rx_block;
    wire [7:0] host_rx_data, program_tx_data;
    wire program_tx_ready, program_tx_accept;
    wire program_rx_ready, program_rx_accept;
    wire tx_empty, tx_full, rx_empty, rx_full;
    wire [AW:0] tx_count, rx_count;

    pe_channel_queues #(.DEPTH(DEPTH)) dut (.cancel_i(1'b0), 
        .clk_i(clk), .reset_n_i(reset_n),
        .commit_accept_i(commit_accept), .commit_flush_i(commit_flush),
        .activation_success_i(activation_success),
        .activation_abort_i(activation_abort),
        .update_pending_o(update_pending), .frozen_flush_o(frozen_flush),
        .activation_consumed_o(activation_consumed), .flush_applied_o(flush_applied),
        .host_tx_push_i(host_tx_push), .host_tx_data_i(host_tx_data),
        .host_tx_accept_o(host_tx_accept), .host_tx_retry_flush_o(host_tx_retry),
        .host_tx_would_block_o(host_tx_block),
        .host_rx_pop_i(host_rx_pop), .host_rx_data_o(host_rx_data),
        .host_rx_accept_o(host_rx_accept), .host_rx_retry_flush_o(host_rx_retry),
        .host_rx_would_block_o(host_rx_block),
        .program_allow_i(program_allow),
        .program_tx_pop_i(program_tx_pop), .program_tx_ready_o(program_tx_ready),
        .program_tx_accept_o(program_tx_accept), .program_tx_data_o(program_tx_data),
        .program_rx_push_i(program_rx_push), .program_rx_data_i(program_rx_data),
        .program_rx_ready_o(program_rx_ready), .program_rx_accept_o(program_rx_accept),
        .tx_empty_o(tx_empty), .tx_full_o(tx_full),
        .rx_empty_o(rx_empty), .rx_full_o(rx_full),
        .tx_count_o(tx_count), .rx_count_o(rx_count)
    );

    reg f_past_valid = 1'b0;
    always @(posedge clk) f_past_valid <= 1'b1;

    // ---------------- ASSUMPTIONS (complete list) ----------------
    // A1: start from reset; reset free afterwards.
    always @(posedge clk) if (!f_past_valid) assume (!reset_n);
    // No other assumption. In particular activation_success may be held stale,
    // repeated, or asserted with no pending update, and may coincide with abort.

    always @(posedge clk) begin
        if (reset_n) begin
            // Q1: exactly one outcome per host request (section 3 contract).
            if (host_tx_push)
                assert ($onehot({host_tx_accept, host_tx_retry, host_tx_block}));
            else
                assert (!host_tx_accept && !host_tx_retry && !host_tx_block);
            if (host_rx_pop)
                assert ($onehot({host_rx_accept, host_rx_retry, host_rx_block}));
            else
                assert (!host_rx_accept && !host_rx_retry && !host_rx_block);

            // Q2: NO ACCEPTED HOST EFFECT ON A RETRY EDGE.
            if (host_tx_retry) assert (!host_tx_accept);
            if (host_rx_retry) assert (!host_rx_accept);

            // Q3: abort priority over a simultaneous success.
            if (activation_abort) assert (!activation_consumed);

            // Q4: no consumption without a pending update, so a stale or
            // unsolicited success cannot flush.
            if (activation_consumed) assert (update_pending);

            // Q5: a flush is only ever applied on the consumption edge, and only
            // for queues selected by the FROZEN policy.
            if (flush_applied != 2'b00) assert (activation_consumed);
            assert ((flush_applied & ~frozen_flush) == 2'b00);

            // Q6: rejected reads expose zero payload, so a consumer cannot latch
            // stale data on a non-accepting edge.
            if (!host_rx_accept) assert (host_rx_data == 8'b0);
            if (!program_tx_accept) assert (program_tx_data == 8'b0);

            // Q7: a program effect is only accepted with arbiter permission.
            if (program_tx_accept) assert (program_allow);
            if (program_rx_accept) assert (program_allow);

            // Q8: counts never exceed the configured depth.
            assert (tx_count <= DEPTH);
            assert (rx_count <= DEPTH);
            assert (tx_full == (tx_count == DEPTH));
            assert (tx_empty == (tx_count == 0));
            assert (rx_full == (rx_count == DEPTH));
            assert (rx_empty == (rx_count == 0));
        end

        if (f_past_valid && reset_n && $past(reset_n)) begin
            // Q9: FROZEN POLICY. While an update is pending the recorded flush
            // mask cannot change, so a repeated commit cannot retarget it.
            if ($past(update_pending) && update_pending)
                assert (frozen_flush == $past(frozen_flush));

            // Q10: EXACTLY ONCE. After a consumption the update is no longer
            // pending, so holding success cannot flush a second time.
            if ($past(activation_consumed)) assert (!update_pending);

            // Q11: an abort clears the pending policy without flushing.
            if ($past(update_pending) && $past(activation_abort))
                assert (!update_pending);

            // Q12: DEFAULT PRESERVATION. With no flush applied, a queue count
            // changes only by its own accepted push/pop.
            if (!$past(flush_applied[0]))
                assert (tx_count == $past(tx_count)
                        + ($past(host_tx_accept) ? 1 : 0)
                        - ($past(program_tx_accept) ? 1 : 0));
            if (!$past(flush_applied[1]))
                assert (rx_count == $past(rx_count)
                        + ($past(program_rx_accept) ? 1 : 0)
                        - ($past(host_rx_accept) ? 1 : 0));

            // Q13: a selected flush empties that queue and leaves the other alone.
            if ($past(flush_applied[0])) assert (tx_count == 0);
            if ($past(flush_applied[1])) assert (rx_count == 0);
        end
    end

    // ---------------- COVER ----------------
    always @(posedge clk) begin
        if (f_past_valid && reset_n && $past(reset_n)) begin
            cover (activation_consumed && flush_applied == 2'b11);  // both flushed
            cover (activation_consumed && flush_applied == 2'b00);  // preserve-only
            cover ($past(activation_abort) && $past(update_pending)); // abort path
            cover (host_tx_retry);                                   // retry outcome
            cover (host_tx_block);                                   // would-block outcome
            cover (tx_full && host_tx_push && program_tx_accept);    // full exchange
        end
    end
endmodule
