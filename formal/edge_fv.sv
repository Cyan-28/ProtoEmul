`timescale 1ns/1ps
// Formal harness for pe_edge: the EDGE suppression and rearm checks that section 11
// item 9 recorded as not run.
//
// WHAT pe_edge IS, AND IS NOT
// ---------------------------
// A passive observer of ALREADY SYNCHRONISED pins (src/pe_edge.v:2). It is not a
// synchroniser, so nothing here is about metastability; that is pe_input_sync's job and
// is covered separately. What matters here is that it reports a transition only when it
// is entitled to, and that a rearm genuinely discards history rather than merely hiding
// it for one edge.
//
// WHY THE QUESTION IS NOT TRIVIAL
// -------------------------------
// The reporting gate and the history update have DIFFERENT conditions:
//     observe      = reset_n && sample_enable && valid_q && !rearm
//     history move = rearm || sample_enable
// So a rearm updates the stored levels while suppressing output, and sample_enable does
// both. The interesting failure mode is an edge that straddles a rearm: if the history
// were not re-primed at the rearm, the pre-rearm level would still be in previous_q and
// the first observation afterwards would report a transition that the consumer was
// explicitly told to forget.
//
// THE HISTORY MIRROR, AND WHY PDR
// -------------------------------
// previous_q is internal and there is no port for it; the open-source Yosys frontend
// does not resolve a hierarchical reference and silently leaves an undriven wire
// instead (1a, 4b), so the harness mirrors it from the ports with exactly the RTL's
// update rule. A port mirror is exact from reset but unsound under k-induction, whose
// arbitrary start state may have mirror and DUT disagreeing. It is sound under
// property-directed reachability, which derives the mirror-versus-DUT relation itself.
// This harness is therefore proven with `abc pdr`, and the mutation sweep is what shows
// the result is not vacuous. Same situation and same remedy as DIV in 4b.
module edge_fv #(
    parameter integer PINS = 4
) (
    input wire clk,
    input wire reset_n
);
    (* anyseq *) wire             sample_enable;
    (* anyseq *) wire             rearm;
    (* anyseq *) wire [PINS-1:0]  levels;

    wire [PINS-1:0] rising, falling;
    wire history_valid;

    pe_edge #(.PINS(PINS)) dut (
        .clk_i(clk), .reset_n_i(reset_n),
        .sample_enable_i(sample_enable), .rearm_i(rearm),
        .levels_i(levels),
        .rising_o(rising), .falling_o(falling),
        .history_valid_o(history_valid)
    );

    reg f_past_valid = 1'b0;
    always @(posedge clk) f_past_valid <= 1'b1;

    // Port mirror of previous_q and valid_q, with the RTL's own update conditions and
    // the same asynchronous reset.
    reg [PINS-1:0] m_prev;
    reg            m_valid;
    always @(posedge clk or negedge reset_n) begin
        if (!reset_n) begin
            m_prev  <= {PINS{1'b0}};
            m_valid <= 1'b0;
        end else if (rearm || sample_enable) begin
            m_prev  <= levels;
            m_valid <= 1'b1;
        end
    end

    // The reporting gate, rebuilt from ports plus the mirror.
    wire m_observe = reset_n && sample_enable && m_valid && !rearm;

    // ---------------- ASSUMPTIONS (complete list) ----------------
    // A1: start from reset; reset is free afterwards so later resets are explored.
    always @(posedge clk) if (!f_past_valid) assume (!reset_n);
    // No other assumption. sample_enable, rearm and every pin level are free each cycle,
    // so arbitrary interleavings of rearm with transitions are explored.

    // ---------------- PROPERTIES ----------------
    always @(posedge clk) begin
        // The four suppression properties are written as IMPLICATIONS rather than
        // guarded blocks, so that each one's assertion text is unique. They would
        // otherwise all read `assert (rising == 0)` and a counterexample naming one of
        // them would not say which, which defeats the point of checking that a mutant
        // breaks the property it is supposed to break (5a).
        //
        // ED4: reset reports nothing and invalidates the history.
        assert (reset_n || ((rising | falling) == {PINS{1'b0}}));
        assert (reset_n || !history_valid);

        if (reset_n) begin
            // ED1: REARM SUPPRESSES REPORTING, on the same edge, whatever the pins do.
            assert (!rearm || ((rising | falling) == {PINS{1'b0}}));
            // ED2: nothing is reported before the history is primed.
            assert (history_valid || ((rising | falling) == {PINS{1'b0}}));
            // ED3: nothing is reported while sampling is disabled.
            assert (sample_enable || ((rising | falling) == {PINS{1'b0}}));
            // ED5: a pin cannot be reported as rising and falling at once.
            assert ((rising & falling) == {PINS{1'b0}});
            // ED6: an edge is reported only on a pin that actually changed against the
            // stored history, and only while entitled to report.
            assert (rising  == ({PINS{m_observe}} &  levels & ~m_prev));
            assert (falling == ({PINS{m_observe}} & ~levels &  m_prev));
            // ED7: the mirror agrees with the port the DUT does expose. This is the
            // mirror's own credibility check: if it drifted from the DUT, every property
            // above that uses it would be meaningless.
            assert (history_valid == m_valid);
        end

        // ED8 IS WITHDRAWN, and the reason is worth keeping. It read
        //     if ($past(rearm)) assert (m_prev == $past(levels));
        // and was meant to be THE REARM DISCARD property: after a rearm the stored
        // history is the levels seen at that edge, so a transition straddling the rearm
        // cannot be reported afterwards.
        //
        // It is a TAUTOLOGY. m_prev is this harness's own mirror register, updated on
        // exactly `rearm || sample_enable`, so "after a rearm, m_prev holds the levels
        // from that edge" is true by the mirror's construction and says nothing about
        // pe_edge. It could never fail, whatever the DUT did.
        //
        // The mutation sweep is what exposed it: removing `rearm_i ||` from the RTL's
        // history-update condition left ED8 passing, and the defect was caught by ED7
        // and ED9 instead. That is the same mistake as an expectation written as a bare
        // `assert (` -- a check satisfied by anything is not a check (5a).
        //
        // The rearm discard IS covered, by ED6 plus ED7 together: ED6 ties the DUT's
        // reported edges to the mirror, and ED7 ties the DUT's exposed history_valid to
        // the mirror's, so a DUT that failed to re-prime on rearm diverges from the
        // mirror and one of those two fails. Cover C7 exercises the first observation
        // after a rearm.

        // ED9: history becomes and stays valid once any sampling or rearm edge has
        // happened while out of reset.
        if (f_past_valid && reset_n && $past(reset_n)
            && ($past(rearm) || $past(sample_enable)))
            assert (history_valid);
    end

    // ---------------- COVER ----------------
    // Without these the suppression properties could all be holding because the harness
    // never produces a transition to suppress.
    always @(posedge clk) begin
        // C1 and C2: edges are actually reported, in both directions.
        cover (reset_n && rising  != {PINS{1'b0}});
        cover (reset_n && falling != {PINS{1'b0}});
        // C3: THE SUPPRESSION CASE. A rearm coincides with a genuine transition, so ED1
        // is tested against something it has to hide rather than against a quiet bus.
        cover (f_past_valid && reset_n && $past(reset_n) && rearm
               && levels != $past(levels) && m_valid);
        // C4: a transition while the history is not yet primed, so ED2 has work to do.
        cover (f_past_valid && reset_n && !history_valid && levels != $past(levels));
        // C5: a transition while sampling is disabled, for ED3.
        cover (f_past_valid && reset_n && $past(reset_n) && !sample_enable
               && levels != $past(levels) && m_valid);
        // C6: more than one pin reported on the same edge.
        cover (reset_n && $countones(rising) > 1);
        // C7: an edge reported immediately after a rearm, which is the first observation
        // following a discard and so the one ED8 protects.
        cover (f_past_valid && reset_n && $past(rearm) && rising != {PINS{1'b0}});
    end
endmodule
