`timescale 1ns/1ps
// Formal harness for pe_program_store: component-level evidence toward P5, P6 and
// the cross-channel part of P1.
//
// Syntax: immediate assertions only. The installed open-source Yosys frontend has
// no concurrent SVA. $past is guarded by f_past_valid.
//
// DOCUMENTED ABSTRACTION (see reports/claude-verification-status.md):
//   Both fetch addresses are (* anyconst *), i.e. arbitrary but constant over the
//   trace. This is a read-address abstraction, not a memory-content abstraction:
//   the 4 x DEPTH x 16 storage bits remain fully modelled and fully symbolic.
//   It is sound for the properties below, which ask whether the value read at a
//   FIXED address can be disturbed by activity elsewhere. It deliberately does not
//   establish anything about changing a fetch address mid-trace, which is a
//   separate obligation and is NOT proven here.
//
// USE_PAST_PROPS: set to 0 when running under `multiclock on` / clk2fflogic.
// In that mode $past refers to the previous GLOBAL timestep, not the previous
// posedge, so every posedge-relative property below becomes misaligned and fails
// for modelling reasons rather than design reasons. Evidence: with this set to 1
// under multiclock, the first failure is SP6, a pure flip-flop property whose
// logic is identical in both storage variants and which is proven unbounded in the
// DFF run. Only the $past-free invariants are sound in that mode.
module store_fv #(
    parameter integer DEPTH = 16,
    parameter integer USE_LATCHES = 0,
    parameter integer USE_PAST_PROPS = 1
) (
    input wire clk,
    input wire reset_n
);
    (* anyseq *)   wire        write_valid;
    (* anyseq *)   wire        write_channel;
    (* anyseq *)   wire [4:0]  write_addr;
    (* anyseq *)   wire [15:0] write_data;
    (* anyseq *)   wire [1:0]  staging_locked;
    (* anyseq *)   wire [1:0]  promote;
    (* anyconst *) wire [4:0]  fetch_addr_0;
    (* anyconst *) wire [4:0]  fetch_addr_1;

    wire write_accept, write_reject, write_pending, pending_channel;
    wire [1:0] promote_accept, active_bank;
    wire [15:0] fetch_data_0, fetch_data_1;

    pe_program_store #(.DEPTH(DEPTH), .USE_LATCHES(USE_LATCHES)) dut (
        .clk_i(clk), .reset_n_i(reset_n),
        .write_valid_i(write_valid), .write_channel_i(write_channel),
        .write_addr_i(write_addr), .write_data_i(write_data),
        .write_accept_o(write_accept), .write_reject_o(write_reject),
        .write_pending_o(write_pending), .pending_channel_o(pending_channel),
        .staging_locked_i(staging_locked), .promote_i(promote),
        .promote_accept_o(promote_accept), .active_bank_o(active_bank),
        .fetch_addr_0_i(fetch_addr_0), .fetch_addr_1_i(fetch_addr_1),
        .fetch_data_0_o(fetch_data_0), .fetch_data_1_o(fetch_data_1)
    );

    reg f_past_valid = 1'b0;
    always @(posedge clk) f_past_valid <= 1'b1;

    // ---------------- ASSUMPTIONS (complete list) ----------------
    // A1: start from reset. Reset is free afterwards so later resets are explored.
    always @(posedge clk) if (!f_past_valid) assume (!reset_n);
    // A2: the two fetch addresses are constant (the abstraction documented above).
    //     Declared via anyconst; no further constraint is applied.
    // No other assumption. write_valid, channel, address (including out-of-range),
    // data, locks and promote requests are all unconstrained every cycle.

    always @(posedge clk) begin
        if (reset_n) begin
            // SP3: acceptance and rejection are exclusive, and acceptance implies
            // every documented precondition held.
            assert (!(write_accept && write_reject));
            if (write_accept) begin
                assert (write_addr < DEPTH);
                assert (!staging_locked[write_channel]);
                assert (!promote[write_channel]);
            end
            // SP4: a promotion is accepted only for a locked channel with no write
            // of its own in flight.
            if (promote_accept[0]) begin
                assert (staging_locked[0]);
                assert (!(write_pending && pending_channel == 1'b0));
            end
            if (promote_accept[1]) begin
                assert (staging_locked[1]);
                assert (!(write_pending && pending_channel == 1'b1));
            end
            // SP5: an accepted promotion requires the request.
            if (promote_accept[0]) assert (promote[0]);
            if (promote_accept[1]) assert (promote[1]);
        end

        if (USE_PAST_PROPS && f_past_valid && reset_n && $past(reset_n)) begin
            // SP1: an active pointer moves only on an accepted promotion for that
            // same channel.
            if (active_bank[0] != $past(active_bank[0]))
                assert ($past(promote_accept[0]));
            if (active_bank[1] != $past(active_bank[1]))
                assert ($past(promote_accept[1]));

            // SP2 (cross-channel isolation, the P1-relevant one): channel 1's read
            // data cannot change across an edge whose only storage activity was a
            // write belonging to channel 0, with channel 1 not promoting.
            if (!$past(promote_accept[1]) &&
                !($past(write_pending) && $past(pending_channel) == 1'b1))
                assert (fetch_data_1 == $past(fetch_data_1));

            // SP2 mirrored: channel 0 is undisturbed by channel 1 activity.
            if (!$past(promote_accept[0]) &&
                !($past(write_pending) && $past(pending_channel) == 1'b0))
                assert (fetch_data_0 == $past(fetch_data_0));

            // SP6: a pending write belongs to the channel whose write was accepted.
            if ($past(write_accept))
                assert (write_pending && pending_channel == $past(write_channel));
            if (!$past(write_accept))
                assert (!write_pending);
        end
    end

    // ---------------- COVER ----------------
    always @(posedge clk) begin
        if (USE_PAST_PROPS && f_past_valid && reset_n && $past(reset_n)) begin
            // C1: a write actually lands and changes what channel 0 reads.
            // Without this the stability asserts could be vacuous.
            cover (fetch_data_0 != $past(fetch_data_0));
            // C2: both channels promote on the same edge.
            cover (promote_accept == 2'b11);
            // C3: a write to channel 1 is in flight while channel 0 promotes.
            cover ($past(write_pending) && $past(pending_channel) == 1'b1
                   && $past(promote_accept[0]));
            // C4: an out-of-range address is rejected.
            cover (write_reject && write_valid && write_addr >= DEPTH);
        end
    end
endmodule
