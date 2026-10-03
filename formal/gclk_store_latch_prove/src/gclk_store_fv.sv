`timescale 1ns/1ps
// Storage harness for pe_program_store written WITHOUT $past, so that the
// posedge-relative properties SP1, SP2 and SP6 can be checked under
// `multiclock on` / clk2fflogic -- the mode that models the LATCH variant's
// level-sensitive transparency correctly instead of assuming edge behaviour.
//
// WHY A SECOND HARNESS EXISTS
// ---------------------------
// formal/store_fv.sv expresses SP1, SP2 and SP6 with $past and disables them via
// USE_PAST_PROPS=0 under multiclock, because there $past means "previous GLOBAL
// timestep", not "previous posedge", so every posedge-relative property is misaligned.
// The consequence recorded in section 11 is that the latch variant -- the only storage
// candidate that both holds the I2C programs and clears the section 8.2 gate (4r.6) --
// has the weakest proof of the three. This harness exists to close that gap.
//
// THE ALIGNMENT, MEASURED RATHER THAN ASSUMED
// -------------------------------------------
// Two earlier versions of this harness were wrong about when clk2fflogic exposes a
// flip-flop's new value, and the DFF control arm below caught both. Rather than keep
// guessing, the alignment was measured with a throwaway one-flop model driven by a
// generated regular clock and a counter on D. The trace is unambiguous:
//
//     step  phase clk  d   q         rises are at steps 2, 6, 10, 14
//        5    1    0   5   0
//        6    2    1   6   5   <- rise: q already updated, and took d from step 5
//        9    1    0   9   5
//       10    2    1  10   9   <- rise: q took d from step 9
//
// So in the global step that contains a rising edge, the design's registers HAVE already
// taken their new values, and the value they took is the D of the step IMMEDIATELY
// BEFORE the rise. Therefore:
//
//     post-edge quantities = the CURRENT values at a rise step
//     pre-edge  quantities = the values delayed by ONE global step
//
// Every property below is consequently a comparison, at a rise step, between current
// values and one-step-delayed values. No cross-edge history is needed: a register's
// pre-edge value is simply its value in the step before the edge, because it has not
// changed since the previous edge.
//
// This maps exactly onto the original. In standard formal mode an assertion at posedge k
// reads pre-update values, and $past(x) is x at posedge k-1. Writing r for the rise step
// of edge k-1: the value edge k-1 established is visible at r, and the value established
// by edge k-2 is still visible at r-1. So "x at posedge k" becomes "x at r" and
// "$past(x)" becomes "x at r-1".
//
// GRANULARITY: WHY AN EDGE-TO-EDGE PROPERTY IS NOT ENOUGH FOR A LATCH
// -------------------------------------------------------------------
// SP1 to SP6 relate consecutive POSEDGES, exactly as the $past versions do, so the latch
// verdict is comparable with the flip-flop one. That comparability is useful but it is
// NOT sufficient, and the mutation control proved it.
//
// Injecting a cross-channel defect -- dropping the channel test from pending_here in
// pe_program_store.v, so a write pending for one channel also enables the other
// channel's banks -- is detected by the edge-granularity SP2 on the FLIP-FLOP variant,
// both in this harness and in the original $past harness. On the LATCH variant it is
// MISSED. The reason is the thing that makes a latch a latch: the write lands while the
// clock is high, part-way through the high phase, so by the time the next rising edge
// arrives both sides of a rise-to-rise comparison already carry the corrupted value and
// no difference is visible.
//
// SP2C below therefore states the isolation property in CONTINUOUS time: at every global
// step, not only at edges. It is strictly stronger than SP2, and it is the form that has
// to carry any cross-channel claim about the latch variant.
// THE CONTROL THAT VALIDATES THE FORMULATION
// ------------------------------------------
// USE_LATCHES is a parameter so the SAME properties can run against the FLIP-FLOP
// variant through this harness. store.sby already proves SP1, SP2 and SP6 unbounded for
// the flip-flop variant through the $past harness, so this arm must reach the same
// verdict. It is what found the two earlier misalignments, and no latch claim may be
// drawn from a run in which it does not pass.
//
// ABSTRACTION, unchanged from store_fv.sv: both fetch addresses are (* anyconst *),
// arbitrary but constant over the trace. The 4 x DEPTH x 16 storage bits stay fully
// modelled and fully symbolic. It is a read-address abstraction, sound for properties
// asking whether the value at a FIXED address can be disturbed by activity elsewhere,
// and it establishes nothing about changing a fetch address mid-trace.
module gclk_store_fv #(
    parameter integer DEPTH = 16,
    parameter integer USE_LATCHES = 1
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

    // The global clock. Every register below advances once per global timestep,
    // independently of the design clock, which stays a free signal.
    (* gclk *) reg gclk;

    reg clk_q = 1'b0;
    wire rise = clk && !clk_q;

    // One-step-delayed copies. At a rise step these are the PRE-EDGE values, per the
    // measurement above. Delayed unconditionally, every global step -- NOT only at
    // rises, which is what makes them the value immediately before the edge.
    reg        p_valid = 1'b0;
    reg        p_reset_n;
    reg        p_write_accept, p_write_reject, p_write_channel, p_write_valid;
    reg        p_write_pending, p_pending_channel;
    reg [4:0]  p_write_addr;
    reg [1:0]  p_staging_locked, p_promote, p_promote_accept, p_active_bank;
    reg [15:0] p_fetch_data_0, p_fetch_data_1;

    always @(posedge gclk) begin
        clk_q             <= clk;
        p_valid           <= 1'b1;
        p_reset_n         <= reset_n;
        p_write_valid     <= write_valid;
        p_write_accept    <= write_accept;
        p_write_reject    <= write_reject;
        p_write_channel   <= write_channel;
        p_write_addr      <= write_addr;
        p_write_pending   <= write_pending;
        p_pending_channel <= pending_channel;
        p_staging_locked  <= staging_locked;
        p_promote         <= promote;
        p_promote_accept  <= promote_accept;
        p_active_bank     <= active_bank;
        p_fetch_data_0    <= fetch_data_0;
        p_fetch_data_1    <= fetch_data_1;
    end

    // ---------------- ASSUMPTIONS (complete list) ----------------
    // A1: hold reset low for the first global step so the delayed copies are defined
    //     before anything is asserted, then leave it free so later resets are explored.
    always @(posedge gclk) if (!p_valid) assume (!reset_n);
    // A2: the two fetch addresses are constant (the abstraction documented above),
    //     declared via anyconst with no further constraint.
    // A3: the design clock is NOT constrained. It is free, which is the point: a free
    //     clock is what makes level-sensitive transparency observable at all.
    // No other assumption. write_valid, channel, address (including out-of-range),
    // data, locks and promote requests are unconstrained at every global step.

    // ---------------- PROPERTIES ----------------
    // All evaluated at rise steps. Pre-edge quantities come from the p_* copies,
    // post-edge quantities from the current values.
    always @(posedge gclk) begin
        if (rise && p_valid && p_reset_n) begin
            // SP3: acceptance and rejection are exclusive, and acceptance implies every
            // documented precondition held. These are same-instant relations among
            // pre-edge values, which is where the original evaluated them.
            assert (!(p_write_accept && p_write_reject));
            if (p_write_accept) begin
                assert (p_write_addr < DEPTH);
                assert (!p_staging_locked[p_write_channel]);
                assert (!p_promote[p_write_channel]);
            end
            // SP4: a promotion is accepted only for a locked channel with no write of
            // its own in flight.
            if (p_promote_accept[0]) begin
                assert (p_staging_locked[0]);
                assert (!(p_write_pending && p_pending_channel == 1'b0));
            end
            if (p_promote_accept[1]) begin
                assert (p_staging_locked[1]);
                assert (!(p_write_pending && p_pending_channel == 1'b1));
            end
            // SP5: an accepted promotion requires the request.
            if (p_promote_accept[0]) assert (p_promote[0]);
            if (p_promote_accept[1]) assert (p_promote[1]);
        end

        // The three that needed $past. Pre-edge on the left, post-edge on the right.
        if (rise && p_valid && p_reset_n && reset_n) begin
            // SP1: an active pointer moves only on an accepted promotion for that same
            // channel.
            if (active_bank[0] != p_active_bank[0]) assert (p_promote_accept[0]);
            if (active_bank[1] != p_active_bank[1]) assert (p_promote_accept[1]);

            // SP2 (cross-channel isolation, the P1-relevant one): channel 1's read data
            // cannot change across an edge whose only storage activity was a write
            // belonging to channel 0, with channel 1 not promoting.
            if (!p_promote_accept[1] &&
                !(p_write_pending && p_pending_channel == 1'b1))
                assert (fetch_data_1 == p_fetch_data_1);

            // SP2 mirrored: channel 0 is undisturbed by channel 1 activity.
            if (!p_promote_accept[0] &&
                !(p_write_pending && p_pending_channel == 1'b0))
                assert (fetch_data_0 == p_fetch_data_0);

            // SP6: a pending write belongs to the channel whose write was accepted.
            if (p_write_accept)
                assert (write_pending && pending_channel == p_write_channel);
            if (!p_write_accept)
                assert (!write_pending);
        end
    end

    // ---------------- SP2C: ISOLATION IN CONTINUOUS TIME ----------------
    // Evaluated at EVERY global step, with no rise guard. A channel's read data may move
    // only while that channel is entitled to move it: either it is promoting, or a write
    // belonging to it is pending. Entitlement is checked in both the current and the
    // previous step, because a change observed between two steps may be caused by
    // activity in either of them.
    //
    // This is the property an edge-to-edge comparison cannot express for a latch, and it
    // is what the cross-channel mutant has to trip.
    always @(posedge gclk) begin
        if (p_valid && p_reset_n && reset_n) begin
            if (!promote_accept[1] && !p_promote_accept[1] &&
                !(write_pending   && pending_channel   == 1'b1) &&
                !(p_write_pending && p_pending_channel == 1'b1))
                assert (fetch_data_1 == p_fetch_data_1);

            if (!promote_accept[0] && !p_promote_accept[0] &&
                !(write_pending   && pending_channel   == 1'b0) &&
                !(p_write_pending && p_pending_channel == 1'b0))
                assert (fetch_data_0 == p_fetch_data_0);
        end
    end

    // ---------------- COVER ----------------
    // Without these the harness could pass by never observing an edge at all: the design
    // clock is a free signal, so a trace in which it never rises satisfies every
    // edge-guarded assertion vacuously. G1 and G2 make that impossible to miss.
    always @(posedge gclk) begin
        // G1: a rising edge was observed at all.
        cover (rise);
        // G2: a rising edge was observed with both sides of the comparison out of reset,
        // which is the condition the SP1/SP2/SP6 block actually requires.
        cover (rise && p_valid && p_reset_n && reset_n);
        // C1: a write actually lands and changes what channel 0 reads. Without this the
        // stability asserts above could hold trivially.
        cover (rise && p_valid && p_reset_n && reset_n
               && fetch_data_0 != p_fetch_data_0);
        // C2: both channels promote on the same edge.
        cover (rise && p_reset_n && p_promote_accept == 2'b11);
        // C3: a write to channel 1 is in flight while channel 0 promotes.
        cover (rise && p_valid && p_write_pending
               && p_pending_channel == 1'b1 && p_promote_accept[0]);
        // C5: the exact off-edge situation SP2C governs is reachable -- a write pending
        // for channel 0 while channel 1 is entitled to nothing, observed at a step that
        // is NOT a rising edge. SP2C forbids channel 1 data from moving here, and the
        // cross-channel mutant moves it, so this is the state where SP2C does its work.
        //
        // An earlier version of this cover instead demanded that channel 0 read data
        // actually MOVE at a non-edge step. That is unreachable in a correct design and
        // the cover rightly failed: writes always target the STAGING bank, since
        // write_bank_q = !active_bank_q[channel], so read data can only ever change
        // through a promotion, and promotions land on edges. The unreachability was a
        // fact about the design, not vacuity in the property.
        cover (!rise && p_valid && p_reset_n && reset_n
               && p_write_pending && p_pending_channel == 1'b0
               && !p_promote_accept[1]);
        // C4: an out-of-range address is rejected.
        cover (rise && p_reset_n && p_write_reject && p_write_valid
               && p_write_addr >= DEPTH);
    end
endmodule
