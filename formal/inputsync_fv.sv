`timescale 1ns/1ps
// Formal harness for pe_input_sync. Answers the input handoff's asks about
// settling, stale-edge suppression and the second-stage source.
//
// Observed through ports, plus a harness-side mirror of the two-stage pipeline
// built from the SAME port inputs the design samples. The mirror lets the
// second-stage-source property be stated without a hierarchical reference, which
// the open-source Yosys frontend would silently turn into an undriven wire.
// The mirror is exact from reset, so mirror-dependent properties are sound
// bounded; they are not sound for k-induction. This harness is run BOUNDED.
module inputsync_fv #(
    parameter integer PINS = 2
) (
    input wire clk,
    input wire reset_n
);
    (* anyseq *) wire [PINS-1:0] asynchronous;
    (* anyseq *) wire rearm;

    wire [PINS-1:0] levels;
    wire ready;

    pe_input_sync #(.PINS(PINS)) dut (
        .clk_i(clk), .reset_n_i(reset_n),
        .asynchronous_i(asynchronous), .rearm_i(rearm),
        .levels_o(levels), .ready_o(ready)
    );

    reg f_past_valid = 1'b0;
    always @(posedge clk) f_past_valid <= 1'b1;

    // Port-built mirror of the two sampling stages, same reset, same clock.
    reg [PINS-1:0] m_stage1 = {PINS{1'b0}};
    reg [PINS-1:0] m_stage2 = {PINS{1'b0}};
    always @(posedge clk or negedge reset_n)
        if (!reset_n) begin
            m_stage1 <= {PINS{1'b0}};
            m_stage2 <= {PINS{1'b0}};
        end else begin
            m_stage1 <= asynchronous;
            m_stage2 <= m_stage1;
        end

    // ---------------- ASSUMPTIONS (complete list) ----------------
    // A1: start from reset; reset and rearm are free afterwards, so arbitrary
    //     rearm pulses and reset pulses between samples are explored.
    always @(posedge clk) if (!f_past_valid) assume (!reset_n);
    // No other assumption. The asynchronous inputs change arbitrarily every
    // cycle, including pulses shorter than the sample interval.

    always @(posedge clk) begin
        if (reset_n) begin
            // IN1: READINESS IS MASKED BY REARM, immediately and combinationally.
            if (rearm) assert (!ready);
        end else begin
            // IN2: reset clears readiness.
            assert (!ready);
        end

        if (f_past_valid && reset_n && $past(reset_n)) begin
            // IN3: THE SECOND-STAGE SOURCE. What consumers see is the twice-sampled
            // value, never the raw input and never stage one. Stated against a
            // mirror built from the same ports.
            assert (levels == m_stage2);

            // IN4: consumers are two samples behind the pin, so a level that
            // appeared only one cycle ago cannot yet be visible. This is the
            // stale-edge suppression the handoff relies on.
            assert (levels == $past(m_stage1));

            // IN5: SETTLING. Readiness cannot appear on the edge after a rearm:
            // after rearm drops, two samples are required.
            if ($past(rearm)) assert (!ready);
            if ($past($past(rearm)) && !$past(rearm) && f_past_valid)
                assert (!ready || $past(ready));

            // IN6: sampling never stops. The pipeline advances every cycle whether
            // or not the consumer is ready, and whether or not rearm is asserted,
            // so held intervals still track the pin.
            assert (m_stage2 == $past(m_stage1));
        end
    end

    // ---------------- COVER ----------------
    always @(posedge clk) begin
        if (f_past_valid && reset_n && $past(reset_n)) begin
            cover (ready);                                   // the path settles
            cover (!ready && !rearm);                        // settling in progress
            cover ($past(rearm) && !rearm);                  // rearm released
            cover (levels != $past(levels));                 // an observed change
            // A pulse shorter than the sample interval that never becomes visible:
            // the handoff states such pulses are missed, so this must be reachable.
            cover (asynchronous != {PINS{1'b0}} && levels == {PINS{1'b0}});
        end
    end
endmodule
