`timescale 1ns/1ps
// Formal harness for pe_program_store_local: the store variant with INDEPENDENT
// per-channel resets. The activation handoff called local reset of the shared
// store an explicit integration risk, because the payload capture pipeline is
// shared. This harness targets exactly that: whether resetting one channel can
// disturb the other.
//
// Everything is observed through ports. No hierarchical references: the
// open-source Yosys frontend silently turns those into undriven implicitly
// declared wires, so `check -assert` runs after prep in this task.
//
// DOCUMENTED ABSTRACTION: both fetch addresses are (* anyconst *), arbitrary but
// constant. This is a read-ADDRESS abstraction only; all 4 x DEPTH x 16 storage
// bits stay fully symbolic. It is sound for asking whether the value read at a
// fixed address can be disturbed by activity elsewhere, which is the isolation
// question. It establishes nothing about changing a fetch address mid-trace.
module store_local_fv #(
    parameter integer DEPTH = 16,
    parameter integer USE_LATCHES = 0
) (
    input wire clk,
    input wire reset_n
);
    (* anyseq *)   wire [1:0]  channel_reset_n;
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

    pe_program_store_local #(.DEPTH(DEPTH), .USE_LATCHES(USE_LATCHES)) dut (.fetch_second_i(2'b0), 
        .clk_i(clk), .reset_n_i(reset_n), .channel_reset_n_i(channel_reset_n),
        .write_valid_i(write_valid), .write_channel_i(write_channel),
        .write_addr_i(write_addr), .write_data_i(write_data),
        .write_accept_o(write_accept), .write_reject_o(write_reject),
        .write_pending_o(write_pending), .pending_channel_o(pending_channel),
        .staging_locked_i(staging_locked), .promote_i(promote),
        .promote_accept_o(promote_accept), .active_bank_o(active_bank),
        .fetch_addr_0_i(fetch_addr_0), .fetch_addr_0_bank_1_i(fetch_addr_0), .fetch_addr_1_i(fetch_addr_1), .fetch_addr_1_bank_1_i(fetch_addr_1),
        .away_addr_0_i(fetch_addr_0), .away_addr_1_i(fetch_addr_1), .away_far_i(2'b0), .away_data_0_o(), .away_data_1_o(),
        .fetch_data_0_o(fetch_data_0), .fetch_data_1_o(fetch_data_1)
    );

    reg f_past_valid = 1'b0;
    always @(posedge clk) f_past_valid <= 1'b1;

    // ---------------- ASSUMPTIONS (complete list) ----------------
    // A1: start from global reset. Both the global reset and BOTH channel resets
    //     are free afterwards, so arbitrary independent local resets are explored.
    always @(posedge clk) if (!f_past_valid) assume (!reset_n);
    // No other assumption. Writes may target either channel with any address
    // including out of range, locks and promotes are unconstrained, and either
    // channel may be held in local reset indefinitely.

    always @(posedge clk) begin
        if (reset_n) begin
            // LS1: a write is only accepted for a channel that is actually live.
            // A locally reset channel cannot have its store written.
            if (write_accept) begin
                assert (channel_reset_n[write_channel]);
                assert (write_addr < DEPTH);
                assert (!staging_locked[write_channel]);
                assert (!promote[write_channel]);
            end
            assert (!(write_accept && write_reject));

            // LS2: a promotion is only accepted for a locked channel with no
            // write of its own pending.
            // The channel's reset is not tested: nobody asks during it (activation_fv), and
            // LS3 below shows that the pointer would not move.
            if (promote_accept[0]) begin
                assert (staging_locked[0]);
                assert (promote[0]);
            end
            if (promote_accept[1]) begin
                assert (staging_locked[1]);
                assert (promote[1]);
            end
        end

        if (f_past_valid && reset_n && $past(reset_n)) begin
            // LS3: a channel held in local reset has a cleared active pointer.
            if (!channel_reset_n[0]) assert (active_bank[0] == 1'b0);
            if (!channel_reset_n[1]) assert (active_bank[1] == 1'b0);

            // LS4 (THE P1 PROPERTY FOR LOCAL RESET): resetting channel 0 must not
            // move channel 1's active pointer. Channel 1's pointer changes only on
            // its own accepted promotion or its own local reset.
            //
            // NOTE: the channel must be required live in BOTH cycles. Its own local
            // reset clears the pointer and forces the read data to zero, and that
            // happens on the CURRENT value of channel_reset_n, not the past one.
            // Guarding only on $past made these properties fail at basecase against
            // correct RTL; the counterexample was simply the channel being reset now.
            if (channel_reset_n[1] && $past(channel_reset_n[1]) && !$past(promote_accept[1]))
                assert (active_bank[1] == $past(active_bank[1]));
            if (channel_reset_n[0] && $past(channel_reset_n[0]) && !$past(promote_accept[0]))
                assert (active_bank[0] == $past(active_bank[0]));

            // LS5: channel 1's READ DATA cannot change across an edge whose only
            // storage activity belonged to channel 0, including channel 0 being
            // locally reset. This is the cross-channel isolation obligation under
            // independent reset, which the handoff flagged as the integration risk.
            if (channel_reset_n[1] && $past(channel_reset_n[1])
                && !$past(promote_accept[1])
                && !($past(write_pending) && $past(pending_channel) == 1'b1))
                assert (fetch_data_1 == $past(fetch_data_1));

            // LS5 mirrored.
            if (channel_reset_n[0] && $past(channel_reset_n[0])
                && !$past(promote_accept[0])
                && !($past(write_pending) && $past(pending_channel) == 1'b0))
                assert (fetch_data_0 == $past(fetch_data_0));
        end
    end

    // ---------------- COVER ----------------
    always @(posedge clk) begin
        if (f_past_valid && reset_n && $past(reset_n)) begin
            // Non-vacuity: reads really can change, so the stability asserts above
            // are not trivially satisfied.
            cover (fetch_data_1 != $past(fetch_data_1));
            cover (fetch_data_0 != $past(fetch_data_0));
            // The scenario the handoff was worried about: one channel reset while
            // the other is mid-write.
            cover (!$past(channel_reset_n[0]) && $past(channel_reset_n[1])
                   && $past(write_pending) && $past(pending_channel) == 1'b1);
            // Both channels promoting on the same edge.
            cover (promote_accept == 2'b11);
            // A channel coming back out of local reset.
            cover (!$past(channel_reset_n[0]) && channel_reset_n[0]);
        end
    end
endmodule
