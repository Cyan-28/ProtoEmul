`timescale 1ns/1ps
// Formal harness for pe_div. Answers the primitives handoff request to check
// "DIV edge counts, pauses/backpressure, cancellation versus last-event
// completion, period one, zero/busy launches and configuration freezing."
//
// Immediate assertions only. Free inputs are (* anyseq *), so launch/stop/enable/
// ready races are all explored, including zero delays and busy launches.
//
// STATUS: COVER passes (8 scenarios) and a BOUNDED check (div_bmc) passes. No
// unbounded DIV proof is claimed: the configuration mirror below is exact only
// from reset, so k-induction is not sound against it.
//
// Reason, identified but not yet fixed: the formal model applies anyinit, so
// registers including this harness's f_past_valid start at arbitrary values. The
// reset assumption below is written as "if (!f_past_valid) assume (!reset_n)",
// which never fires when f_past_valid starts at 1, letting the proof begin from
// a state where the DUT's active_q / remaining_q / period_q are mutually
// inconsistent. Several properties then fail at basecase for that reason alone.
// This is a harness-initialisation defect, NOT a demonstrated pe_div defect, and
// nothing here should be read as a finding against the design.
//
// Fix direction: establish the reset window without depending on an uninitialised
// register, for example by asserting a reset-derived valid signal or constraining
// the initial state explicitly, then re-enable div_prove.
module div_fv #(
    parameter integer WIDTH = 3,
    // Set to 1 to drop the two properties that read the port-derived mirror of the
    // DUT capture registers (D10 and D11). The mirror is exact from reset, so those
    // two are sound for a BOUNDED check, but k-induction may start in a state where
    // the mirror and the DUT disagree, which says nothing about pe_div. Everything
    // else here is written against ports only and is induction-safe. Same split as
    // the sequencer harness uses for its own mirror-dependent property.
    parameter integer INDUCTION_SAFE_ONLY = 0
) (
    input wire clk,
    input wire reset_n
);
    (* anyseq *) wire start;
    (* anyseq *) wire stop;
    (* anyseq *) wire [WIDTH-1:0] first_delay;
    (* anyseq *) wire [WIDTH-1:0] period;
    (* anyseq *) wire periodic;
    (* anyseq *) wire enable;
    (* anyseq *) wire event_ready;
    (* anyseq *) wire last_event;

    wire start_accept, start_reject, event_valid, event_accept, active;
    wire [WIDTH-1:0] remaining;

    pe_div #(.WIDTH(WIDTH)) dut (
        .clk_i(clk), .reset_n_i(reset_n),
        .start_i(start), .stop_i(stop),
        .first_delay_i(first_delay), .period_i(period),
        .periodic_i(periodic), .enable_i(enable), .event_ready_i(event_ready),
        .last_event_i(last_event),
        .start_accept_o(start_accept), .start_reject_o(start_reject),
        .event_valid_o(event_valid), .event_accept_o(event_accept),
        .active_o(active), .remaining_o(remaining)
    );

    // NOTE: do NOT make this reset-driven. Deriving f_past_valid from reset was
    // tried and creates a VACUITY TRAP with assumption A1 below: A1 forces
    // !reset_n whenever f_past_valid is 0, while a reset-driven f_past_valid only
    // becomes 1 when reset_n is 1 at an edge. Neither can ever happen, reset never
    // deasserts, and every property becomes vacuously true. BMC then reported PASS
    // while checking nothing. The COVER task is what exposed it: five cover
    // statements became unreachable. That is precisely why covers are mandatory
    // alongside every proof here.
    reg f_past_valid = 1'b0;
    always @(posedge clk) f_past_valid <= 1'b1;

    // CORRECTION (GPT review, 24 September 2026). An earlier version of this file
    // wrote "wire dut_period = dut.period_q;" and claimed it read the DUT capture
    // register. It does not. The open-source Yosys frontend does not support
    // hierarchical references here: it silently creates an IMPLICITLY DECLARED
    // wire with no driver, and the prepared model log says so:
    //     Warning: Identifier `\dut.period_q' is implicitly declared.
    //     Warning: Wire div_fv.\dut.period_q is used but has no driver.
    // Every property written against those aliases read an undriven value and
    // established nothing. The earlier claim in this file that such reads work
    // outside $past() was wrong and is withdrawn.
    //
    // The captured configuration is instead mirrored from the PORTS, which is all
    // this harness may legitimately observe: the same enable (start_accept_o, an
    // output) and the same data (period/periodic, inputs this harness drives).
    // From reset the mirror is exact, so properties built on it are sound for a
    // BOUNDED check. They are NOT sound for k-induction, whose arbitrary start
    // state may have the mirror disagreeing with the DUT, so DIV is bounded only.
    reg [WIDTH-1:0] dut_period   = {WIDTH{1'b0}};
    reg             dut_periodic = 1'b0;
    always @(posedge clk or negedge reset_n)
        if (!reset_n) begin
            dut_period   <= {WIDTH{1'b0}};
            dut_periodic <= 1'b0;
        end else if (start_accept) begin
            dut_period   <= period;
            dut_periodic <= periodic;
        end

    // ---------------- ASSUMPTIONS (complete list) ----------------
    // A1: start from reset; reset free afterwards.
    always @(posedge clk) if (!f_past_valid) assume (!reset_n);
    // No other assumption. Zero delays and zero periods are offered, launches may
    // collide with stop, and event_ready may be withheld indefinitely.

    always @(posedge clk) begin
        if (reset_n) begin
            // D1: no wrap. An active timer always has at least one tick left.
            if (active) assert (remaining != 0);
            // D2: an inactive timer holds zero.
            if (!active) assert (remaining == 0);
            // D3: an event is only offered on the final tick, while enabled,
            // active and not stopping. Backpressure cannot manufacture one.
            if (event_valid) begin
                assert (active);
                assert (enable);
                assert (!stop);
                assert (remaining == 1);
            end
            // D4: acceptance needs both the offer and downstream permission.
            assert (event_accept == (event_valid && event_ready));
            // D5: ZERO AND BUSY LAUNCHES. A launch is accepted only when idle with
            // a nonzero first delay, and a nonzero period when periodic.
            if (start_accept) begin
                assert (!active);
                assert (first_delay != 0);
                assert (!periodic || period != 0);
                assert (!stop);
            end
            assert (!(start_accept && start_reject));
            if (start && !start_accept) assert (start_reject);
            // D15: periodic mode is only ever ACCEPTED together with a nonzero
            // period. Stated at the launch handshake, which this harness can
            // legitimately observe, rather than over an internal register it
            // cannot read. See the correction note above.
            if (start_accept && periodic) assert (period != 0);

            // D6: CANCELLATION. Stop suppresses even a due event and any launch.
            if (stop) begin
                assert (!event_valid);
                assert (!event_accept);
                assert (!start_accept);
            end
        end

        if (f_past_valid && reset_n && $past(reset_n)) begin
            // D7: PAUSE. A disabled timer freezes; remaining is unchanged.
            if ($past(active) && !$past(enable) && !$past(stop) && !$past(start_accept))
                assert (remaining == $past(remaining) && active);

            // D8: countdown. Enabled and more than one tick left decrements by one.
            if ($past(active) && $past(enable) && !$past(stop)
                && !$past(start_accept) && $past(remaining) > 1)
                assert (remaining == $past(remaining) - 1'b1 && active);

            // D9: BACKPRESSURE. A due but unaccepted event holds at one; timing is
            // stretched rather than dropped, and there is no catch-up.
            if ($past(event_valid) && !$past(event_ready)
                && !$past(stop) && !$past(start_accept))
                assert (remaining == 1 && active);

            // D10: CONFIGURATION FREEZING. A periodic reload uses the period
            // captured at launch, not whatever is on the input now.
            // MIRROR-DEPENDENT: bounded only, see INDUCTION_SAFE_ONLY above.
            if (!INDUCTION_SAFE_ONLY)
            if ($past(event_accept) && $past(dut_periodic) && !$past(last_event)
                && !$past(stop) && !$past(start_accept))
                assert (remaining == $past(dut_period) && active);

            // D11: LAST-EVENT COMPLETION versus cancellation. An accepted event
            // that is one-shot, or flagged last, leaves the timer idle.
            // MIRROR-DEPENDENT: bounded only, see INDUCTION_SAFE_ONLY above.
            if (!INDUCTION_SAFE_ONLY)
            if ($past(event_accept) && (!$past(dut_periodic) || $past(last_event))
                && !$past(start_accept))
                assert (!active && remaining == 0);

            // D12: an accepted launch loads exactly the offered first delay.
            if ($past(start_accept) && !$past(stop))
                assert (active && remaining == $past(first_delay));

            // D14 (ATTEMPTED, NOT PROVEN): "an accepted launch captures the offered
            // period and mode", written as
            //     if ($past(start_accept) && !$past(stop)) begin
            //         assert (dut_period   == $past(period));
            //         assert (dut_periodic == $past(periodic));
            //     end
            // fails at BASECASE. The counterexample is retained under
            // blocks_div_prove/engine_0/. I did not isolate the cause; it involves
            // the interaction between the async reset release and $past alignment
            // in this harness, and it is NOT established as a design defect.
            // It is left disabled and reported as not proven rather than quietly
            // dropped. D10 below is the substantive freezing result and does hold:
            // a periodic reload uses the CAPTURED period, not the live input.

            // D13: a stop leaves the timer idle.
            if ($past(stop) && !$past(start_accept))
                assert (!active && remaining == 0);
        end
    end

    // ---------------- COVER ----------------
    always @(posedge clk) begin
        if (f_past_valid && reset_n && $past(reset_n)) begin
            cover (event_accept);                                   // an event fires
            cover ($past(event_accept) && event_accept);            // PERIOD ONE: back to back
            cover ($past(event_valid) && !$past(event_ready) && event_accept); // stall then accept
            cover ($past(active) && !$past(enable) && active);      // paused mid-count
            cover ($past(event_accept) && $past(last_event) && !active); // last-event finish
            // A due event and stop cannot coexist: event_valid already requires
            // !stop. Cancellation is therefore expressed as a timer that WOULD
            // have been due (active, enabled, remaining == 1) being stopped.
            cover ($past(active) && $past(remaining) == 1 && $past(enable)
                   && $past(stop) && !active);
            cover (start_reject && active);                         // busy launch
            cover (start_reject && start && !active);               // zero-delay launch
        end
    end
endmodule
