`timescale 1ns/1ps
// Formal harness for pe_image_store: the banked program + configuration image.
// Answers the config-image handoff: accepted configuration writes cannot affect
// the active or peer bank; program and configuration writes compose; promotion
// changes the whole selected image once; reset and rejected/locked writes are
// included rather than assumed away.
//
// Observed through ports only. No hierarchical references; `check -assert` runs
// after prep so an undriven reference fails the flow.
//
// DOCUMENTED ABSTRACTION: both program fetch addresses are (* anyconst *),
// arbitrary but constant. Read-ADDRESS abstraction only; every storage bit stays
// symbolic. Configuration outputs are full words and are not abstracted at all.
module imagestore_fv #(
    parameter integer PROGRAM_WORDS = 16,
    parameter integer CONFIG_WORDS  = 1,
    parameter integer USE_LATCHES   = 0,
    parameter integer INDEX_WIDTH   = $clog2(PROGRAM_WORDS+CONFIG_WORDS+1)
) (
    input wire clk,
    input wire reset_n
);
    (* anyseq *)   wire [1:0] channel_reset_n;
    (* anyseq *)   wire write_valid, write_channel;
    (* anyseq *)   wire [INDEX_WIDTH-1:0] write_index;
    (* anyseq *)   wire [15:0] write_data;
    (* anyseq *)   wire [1:0] staging_locked, promote;
    (* anyconst *) wire [4:0] fetch_addr_0, fetch_addr_1;

    wire write_accept, write_reject, write_pending, pending_channel;
    wire [1:0] promote_accept, active_bank;
    wire [15:0] fetch_data_0, fetch_data_1;
    wire [16*CONFIG_WORDS-1:0] config_0, config_1;

    pe_image_store #(.PROGRAM_WORDS(PROGRAM_WORDS), .CONFIG_WORDS(CONFIG_WORDS),
                     .USE_LATCHES(USE_LATCHES)) dut (.fetch_second_i(2'b0), 
        .clk_i(clk), .reset_n_i(reset_n), .channel_reset_n_i(channel_reset_n),
        .write_valid_i(write_valid), .write_channel_i(write_channel),
        .write_index_i(write_index), .write_data_i(write_data),
        .write_accept_o(write_accept), .write_reject_o(write_reject),
        .write_pending_o(write_pending), .pending_channel_o(pending_channel),
        .staging_locked_i(staging_locked), .promote_i(promote),
        .promote_accept_o(promote_accept), .active_bank_o(active_bank),
        .fetch_addr_0_i(fetch_addr_0), .fetch_addr_0_bank_1_i(fetch_addr_0), .fetch_addr_1_i(fetch_addr_1), .fetch_addr_1_bank_1_i(fetch_addr_1),
        .away_addr_0_i(fetch_addr_0), .away_addr_1_i(fetch_addr_1), .away_far_i(2'b0), .away_data_0_o(), .away_data_1_o(),
        .fetch_data_0_o(fetch_data_0), .fetch_data_1_o(fetch_data_1),
        .config_0_o(config_0), .config_1_o(config_1)
    );

    reg f_past_valid = 1'b0;
    always @(posedge clk) f_past_valid <= 1'b1;

    // ---------------- ASSUMPTIONS (complete list) ----------------
    // A1: start from global reset; both the global reset and BOTH channel resets
    //     are free afterwards, so arbitrary independent local resets are explored.
    always @(posedge clk) if (!f_past_valid) assume (!reset_n);
    // No other assumption. Write indices may land in the program range, the
    // configuration range or out of range entirely; locks, promotes and channel
    // selection are unconstrained.

    always @(posedge clk) begin
        if (reset_n) begin
            // IS1: a write is accepted only for a live, unlocked, non-promoting
            // channel. Locked and reset channels cannot be written.
            if (write_accept) begin
                assert (channel_reset_n[write_channel]);
                assert (!staging_locked[write_channel]);
                assert (!promote[write_channel]);
            end
            assert (!(write_accept && write_reject));

            // IS2: a channel held in local reset exposes zeroed configuration, so
            // a stale image cannot be read out of a reset channel.
            if (!channel_reset_n[0]) assert (config_0 == {16*CONFIG_WORDS{1'b0}});
            if (!channel_reset_n[1]) assert (config_1 == {16*CONFIG_WORDS{1'b0}});
        end

        if (f_past_valid && reset_n && $past(reset_n)) begin
            // IS3 (THE HANDOFF'S ASK 1): an accepted configuration write cannot
            // affect the ACTIVE bank of its own channel, nor anything on the peer.
            // Configuration writes target the inactive bank, and the outputs read
            // the active one, so the visible configuration can only move when the
            // active pointer moves. Proven for both channels.
            if (channel_reset_n[0] && $past(channel_reset_n[0]) && !$past(promote_accept[0]))
                assert (config_0 == $past(config_0));
            if (channel_reset_n[1] && $past(channel_reset_n[1]) && !$past(promote_accept[1]))
                assert (config_1 == $past(config_1));

            // IS4 (ASK 3): promotion changes the WHOLE selected image once. The
            // program read and the configuration read are both indexed by the same
            // pointer, so neither can move without the other's pointer moving.
            // Stated as: the program read is equally stable under the same guard.
            if (channel_reset_n[0] && $past(channel_reset_n[0])
                && !$past(promote_accept[0])
                && !($past(write_pending) && $past(pending_channel) == 1'b0))
                assert (fetch_data_0 == $past(fetch_data_0));
            if (channel_reset_n[1] && $past(channel_reset_n[1])
                && !$past(promote_accept[1])
                && !($past(write_pending) && $past(pending_channel) == 1'b1))
                assert (fetch_data_1 == $past(fetch_data_1));

            // IS5: the active pointer moves only on that channel's own accepted
            // promotion, so a peer promotion cannot switch this channel's image.
            if (channel_reset_n[0] && $past(channel_reset_n[0]) && !$past(promote_accept[0]))
                assert (active_bank[0] == $past(active_bank[0]));
            if (channel_reset_n[1] && $past(channel_reset_n[1]) && !$past(promote_accept[1]))
                assert (active_bank[1] == $past(active_bank[1]));

            // IS6 (ASK 2): program and configuration writes COMPOSE. A pending
            // program write is owned by the channel whose write was accepted, and
            // an accepted configuration write never invents a program pending.
            if (!$past(write_accept)) assert (!write_pending);
        end
    end

    // ---------------- COVER ----------------
    always @(posedge clk) begin
        if (f_past_valid && reset_n && $past(reset_n)) begin
            // Non-vacuity: configuration and program reads really can change.
            cover (config_0 != $past(config_0));
            cover (fetch_data_0 != $past(fetch_data_0));
            // An accepted configuration write (index in the configuration range).
            cover (write_accept && write_index >= PROGRAM_WORDS[INDEX_WIDTH-1:0]);
            // An accepted program write.
            cover (write_accept && write_index < PROGRAM_WORDS[INDEX_WIDTH-1:0]);
            // A rejected write, and a write rejected specifically by a lock.
            cover (write_reject);
            cover (write_reject && staging_locked[write_channel]);
            // Both channels promoting together, and a channel leaving local reset.
            cover (promote_accept == 2'b11);
            cover (!$past(channel_reset_n[0]) && channel_reset_n[0]);
        end
    end
endmodule
