`timescale 1ns/1ps
// Storage harness for pe_program_store_local -- the store the CHIP deploys -- written
// without $past so it can run under `multiclock on` / clk2fflogic and so the LATCH
// variant is modelled honestly.
//
// WHY THIS EXISTS SEPARATELY FROM gclk_store_fv.sv
// -----------------------------------------------
// GPT's 2 October review of section 6b made a correct and important point: that harness
// instantiates `pe_program_store`, the fixed AREA BENCHMARK, not
// `pe_program_store_local`, which is what the chip actually builds. The two are not the
// same module with a different name:
//
//   * the deployed store takes channel_reset_n_i[1:0] and derives a per-channel
//     local_reset_n, so each channel's active pointer and pending bit reset on their
//     own, independently of the other channel and of the global reset;
//   * pending is a TWO-BIT ONE-HOT register, one bit per channel, where the benchmark
//     has a single write_pending_q plus a channel tag;
//   * fetch data is forced to zero on the reading channel's OWN local reset, not only
//     on global reset.
//
// So section 6b does not cover the deployed store, and this harness is the answer to
// that obligation rather than a restatement of it.
//
// THE HAZARD THIS IS REALLY FOR
// -----------------------------
// The write payload is SHARED between the channels and is deliberately never reset
// (src/pe_program_store_local.v:22-25, "Never reset payload/selectors: reset only closes
// the affected latch gate"). Meanwhile each channel's bank write enable is
// `pending_q[channel] && ...` (the local reset clears it at once), which is a LEVEL. On the latch variant
// the bank is transparent while the clock is high, and the shared payload registers
// update on the clock edge. So the question this harness exists to settle is whether one
// channel's payload can reach the other channel's bank, or a reset of one channel can
// disturb the other channel's data. LS2C below states that in continuous time, which is
// the only form that can see it -- see 6b.3 for why an edge-to-edge property is blind to
// exactly this class of defect on a latch.
//
// ALIGNMENT
// ---------
// Identical to gclk_store_fv.sv and measured the same way: in the global step containing
// a rising edge the registers have ALREADY taken their new values, and the value taken is
// the D of the step immediately before the rise. So post-edge quantities are the current
// values at a rise step and pre-edge quantities are the one-step-delayed ones.
//
// THE PENDING MIRROR, AND WHY IT IS SOUND HERE
// --------------------------------------------
// pending_q is internal and cannot be read: `write_pending_o` is only the OR of the two
// bits and `pending_channel_o` is the shared payload's channel tag, so with per-channel
// pending neither identifies which channel is pending when both are. The harness
// therefore mirrors pending_q from the ports, exactly as the RTL computes it, with the
// same per-channel asynchronous reset.
//
// A port mirror is exact from reset but is NOT sound under k-induction, whose arbitrary
// start state may have mirror and DUT disagreeing -- that is what kept DIV bounded for
// so long (4b). It IS sound under property-directed reachability, which derives the
// mirror-versus-DUT relation itself as part of its own inductive invariant. This harness
// is therefore run with `abc pdr`, not k-induction, and the mutation sweep is what shows
// the result is not vacuous.
//
// ABSTRACTION: both fetch addresses are (* anyconst *), arbitrary but constant over the
// trace. Only the word at the fetch address is kept in each bank (bank_slice.v), which
// bank_slice.sby proves is exact when that address does not move. It is a
// read-address abstraction, sound for asking whether the value at a FIXED address can be
// disturbed by activity elsewhere, and it establishes nothing about changing a fetch
// address mid-trace.
module gclk_local_fv #(
    parameter integer DEPTH = 32,
    parameter integer USE_LATCHES = 1,
    parameter integer AW = (DEPTH > 32) ? 6 : 5
) (
    input wire clk,
    input wire reset_n
);
    (* anyseq *)   wire [1:0]  channel_reset_n;
    (* anyseq *)   wire        write_valid;
    (* anyseq *)   wire        write_channel;
    (* anyseq *)   wire [AW-1:0]  write_addr;
    (* anyseq *)   wire [15:0] write_data;
    (* anyseq *)   wire [1:0]  staging_locked;
    (* anyseq *)   wire [1:0]  promote;
    (* anyconst *) wire [AW-1:0]  fetch_addr_0;
    (* anyconst *) wire [AW-1:0]  fetch_addr_1;

    wire write_accept, write_reject, write_pending, pending_channel;
    wire [1:0] promote_accept, active_bank;
    wire [15:0] fetch_data_0, fetch_data_1;

    pe_program_store_local #(.DEPTH(DEPTH), .USE_LATCHES(USE_LATCHES)) dut (.fetch_second_i(2'b0), 
        .clk_i(clk), .reset_n_i(reset_n),
        .channel_reset_n_i(channel_reset_n),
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

    // Per-channel liveness, exactly as the RTL derives it.
    wire [1:0] live = {2{reset_n}} & channel_reset_n;

    (* gclk *) reg gclk;

    reg clk_q = 1'b0;
    wire rise = clk && !clk_q;

    // Port mirror of pending_q, with the same per-channel asynchronous reset.
    reg m_pending_0 = 1'b0;
    reg m_pending_1 = 1'b0;
    always @(posedge clk or negedge live[0])
        if (!live[0]) m_pending_0 <= 1'b0;
        else          m_pending_0 <= write_accept && (write_channel == 1'b0);
    always @(posedge clk or negedge live[1])
        if (!live[1]) m_pending_1 <= 1'b0;
        else          m_pending_1 <= write_accept && (write_channel == 1'b1);

    // One-step-delayed copies. At a rise step these are the pre-edge values.
    reg        p_valid = 1'b0;
    reg        p_reset_n;
    reg [1:0]  p_live, p_active_bank, p_promote_accept, p_staging_locked, p_promote;
    reg        p_write_accept, p_write_reject, p_write_channel, p_write_valid;
    reg        p_write_pending;
    reg [AW-1:0]  p_write_addr;
    reg        p_m_pending_0, p_m_pending_1;
    reg [15:0] p_fetch_data_0, p_fetch_data_1;

    always @(posedge gclk) begin
        clk_q            <= clk;
        p_valid          <= 1'b1;
        p_reset_n        <= reset_n;
        p_live           <= live;
        p_active_bank    <= active_bank;
        p_promote_accept <= promote_accept;
        p_staging_locked <= staging_locked;
        p_promote        <= promote;
        p_write_accept   <= write_accept;
        p_write_reject   <= write_reject;
        p_write_channel  <= write_channel;
        p_write_valid    <= write_valid;
        p_write_pending  <= write_pending;
        p_write_addr     <= write_addr;
        p_m_pending_0    <= m_pending_0;
        p_m_pending_1    <= m_pending_1;
        p_fetch_data_0   <= fetch_data_0;
        p_fetch_data_1   <= fetch_data_1;
    end

    // ---------------- ASSUMPTIONS (complete list) ----------------
    // A1: hold global reset for the first global step so the delayed copies are defined,
    //     then leave it free. Both channel resets are free throughout, which is the
    //     point: independent reset behaviour is what is under test.
    always @(posedge gclk) if (!p_valid) assume (!reset_n);
    // A2: the two fetch addresses are constant (the abstraction documented above).
    // A3: the design clock is NOT constrained. A free clock is what makes
    //     level-sensitive transparency observable at all.
    // No other assumption.

    // ---------------- EDGE PROPERTIES ----------------
    always @(posedge gclk) begin
        if (rise && p_valid) begin
            // LS3: acceptance needs the TARGET CHANNEL live, a legal address, and no
            // lock or promotion on that channel. A locally reset channel cannot be
            // written even while the other channel runs.
            if (p_write_accept) begin
                assert (p_live[p_write_channel]);
                assert (p_write_addr < DEPTH);
                assert (!p_staging_locked[p_write_channel]);
                assert (!p_promote[p_write_channel]);
            end
            // LS4: acceptance and rejection are exclusive, and a rejection is only
            // reported while the global reset is released.
            assert (!(p_write_accept && p_write_reject));
            if (p_write_reject) assert (p_reset_n);

            // LS5: a promotion is accepted only for a locked channel with no write
            // of its OWN in flight. The per-channel pending bit is what matters here,
            // not the shared tag.
            // A reset channel is not tested for: nobody asks then (quiet_in_reset in
            // activation_fv), and LS7 shows that its pointer stays at bank 0.
            if (p_promote_accept[0]) begin
                assert (p_staging_locked[0]);
                assert (p_promote[0]);
                assert (!p_m_pending_0);
            end
            if (p_promote_accept[1]) begin
                assert (p_staging_locked[1]);
                assert (p_promote[1]);
                assert (!p_m_pending_1);
            end

            // LS1: an active pointer moves only on an accepted promotion for that same
            // channel, or on that channel's own reset.
            if (p_live[0] && live[0] && active_bank[0] != p_active_bank[0])
                assert (p_promote_accept[0]);
            if (p_live[1] && live[1] && active_bank[1] != p_active_bank[1])
                assert (p_promote_accept[1]);

            // LS7: a locally reset channel reads zero and holds bank 0, whatever the
            // other channel is doing.
            if (!live[0]) begin
                assert (fetch_data_0 == 16'b0);
                assert (!active_bank[0]);
            end
            if (!live[1]) begin
                assert (fetch_data_1 == 16'b0);
                assert (!active_bank[1]);
            end

            // LS6: the aggregate pending output agrees with the per-channel bits.
            assert (write_pending == (m_pending_0 || m_pending_1));
        end
    end

    // ---------------- LS2C: CROSS-CHANNEL ISOLATION, CONTINUOUS TIME ----------------
    // Evaluated at EVERY global step, with no rise guard, because that is the only form
    // that can see a latch writing part-way through a high phase (6b.3).
    //
    // A channel's read data may move only while that channel is entitled to move it:
    // it is promoting, a write belonging to IT is pending, or its own reset moved.
    // Everything the OTHER channel does -- writes, promotions, and its own reset --
    // must leave it alone.
    always @(posedge gclk) begin
        if (p_valid && p_reset_n && reset_n) begin
            if (live[1] && p_live[1] &&
                !promote_accept[1] && !p_promote_accept[1] &&
                !m_pending_1 && !p_m_pending_1)
                assert (fetch_data_1 == p_fetch_data_1);

            if (live[0] && p_live[0] &&
                !promote_accept[0] && !p_promote_accept[0] &&
                !m_pending_0 && !p_m_pending_0)
                assert (fetch_data_0 == p_fetch_data_0);
        end
    end

    // ---------------- LS2D: STRICT READ ISOLATION ----------------
    // LS2C above excuses the steps where the victim channel has a write of its OWN
    // pending, so it says nothing about whether the value landing then is that
    // channel's payload rather than the other channel's -- the gap 6b.5b named.
    //
    // LS2D closes it from a different direction, and more strongly: a channel's read
    // data may move ONLY on its own promotion or its own reset, no matter what is
    // written anywhere. That should hold because writes always target the STAGING bank,
    // write_bank_q = !active_bank_q[channel], while reads come from the ACTIVE bank, so
    // no write of any payload should be able to move a read at all. If it holds, the
    // shared-payload hazard cannot reach the read path from either channel.
    //
    // Note what this still does not cover: a corrupted STAGING bank would surface only
    // after a promotion, which LS2D permits. That residual is stated in 6b.5b.
    always @(posedge gclk) begin
        if (p_valid && p_reset_n && reset_n) begin
            if (live[1] && p_live[1] &&
                !promote_accept[1] && !p_promote_accept[1])
                assert (fetch_data_1 == p_fetch_data_1);

            if (live[0] && p_live[0] &&
                !promote_accept[0] && !p_promote_accept[0])
                assert (fetch_data_0 == p_fetch_data_0);
        end
    end

    // ---------------- LS8: PAYLOAD INTEGRITY ACROSS A PROMOTION ----------------
    // LS2D proves no write can move what a channel READS. It permits a change on
    // promotion, so the residual it leaves is a STAGING bank corrupted by the other
    // channel's payload, which would surface as wrong data the moment that bank became
    // active. This closes that.
    //
    // For each channel and each bank, remember the last value THIS channel wrote to the
    // address it will later read, and which bank that write was aimed at -- the staging
    // bank, `!active_bank[channel]` at the time of acceptance, which is what the RTL
    // captures into write_bank_q. When a promotion makes that bank active, the value the
    // fetch port returns must be the one this channel wrote.
    //
    // Note this is a per-channel shadow of a single address, not of the bank: the fetch
    // address is (* anyconst *), so one address is all the harness can observe, and it
    // is an arbitrary one. A promotion requires !pending_q[channel], so any write of
    // that channel has already landed by the time its bank goes active; there is no
    // in-flight case to exclude.
    reg [15:0] sh_0 [0:1];
    reg [15:0] sh_1 [0:1];
    reg        shv_0 [0:1];
    reg        shv_1 [0:1];

    always @(posedge clk or negedge live[0]) begin
        if (!live[0]) begin
            shv_0[0] <= 1'b0;
            shv_0[1] <= 1'b0;
        end else if (write_accept && write_channel == 1'b0 && write_addr == fetch_addr_0) begin
            sh_0[!active_bank[0]]  <= write_data;
            shv_0[!active_bank[0]] <= 1'b1;
        end
    end
    always @(posedge clk or negedge live[1]) begin
        if (!live[1]) begin
            shv_1[0] <= 1'b0;
            shv_1[1] <= 1'b0;
        end else if (write_accept && write_channel == 1'b1 && write_addr == fetch_addr_1) begin
            sh_1[!active_bank[1]]  <= write_data;
            shv_1[!active_bank[1]] <= 1'b1;
        end
    end

    always @(posedge gclk) begin
        if (rise && p_valid && p_reset_n && reset_n) begin
            // A promotion is exactly an active-pointer move for a live channel.
            if (live[0] && p_live[0] && active_bank[0] != p_active_bank[0]
                && shv_0[active_bank[0]])
                assert (fetch_data_0 == sh_0[active_bank[0]]);
            if (live[1] && p_live[1] && active_bank[1] != p_active_bank[1]
                && shv_1[active_bank[1]])
                assert (fetch_data_1 == sh_1[active_bank[1]]);
        end
    end

    // ---------------- COVER ----------------
    // The design clock is free, so a trace in which it never rises satisfies every
    // edge-guarded assertion vacuously. G1 and G2 make that impossible to miss, and the
    // rest force the independent-reset and cross-channel scenarios this harness exists
    // for to actually occur.
    always @(posedge gclk) begin
        // G1: a rising edge was observed at all.
        cover (rise);
        // G2: a rising edge with both sides out of global reset.
        cover (rise && p_valid && p_reset_n && reset_n);
        // C1: a write lands and changes what channel 0 reads.
        cover (rise && p_valid && p_reset_n && reset_n
               && fetch_data_0 != p_fetch_data_0);
        // C2: THE INDEPENDENT-RESET CASE. Channel 0 is locally reset while channel 1
        // stays live. Without this the isolation assertions above would never have been
        // tested against the thing this store adds over the benchmark.
        cover (rise && reset_n && !live[0] && live[1]);
        // C3: and the mirror image.
        cover (rise && reset_n && live[0] && !live[1]);
        // C4: a write is pending for channel 1 while channel 0 promotes, so the shared
        // payload is in use by one channel while the other changes bank.
        cover (rise && p_m_pending_1 && p_promote_accept[0]);
        // C5: an out-of-range write is rejected. With 64 words the address has no such value.
        if (DEPTH < (1 << AW)) cover (rise && p_reset_n && p_write_reject && p_write_valid
               && p_write_addr >= DEPTH);
        // C6: LS8 IS ACTUALLY EXERCISED. A promotion happens on a channel that has
        // written the address it reads, in the bank being promoted to, so the payload
        // comparison has real data on both sides. Without this LS8 could be holding
        // because its guard is never satisfied.
        cover (rise && p_valid && p_reset_n && reset_n && live[1] && p_live[1]
               && active_bank[1] != p_active_bank[1] && shv_1[active_bank[1]]);
    end
endmodule
