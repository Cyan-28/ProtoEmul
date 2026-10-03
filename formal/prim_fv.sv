`timescale 1ns/1ps
// Formal harness for pe_cnt. Answers the primitives handoff request:
// "Prove CNT cannot underflow and issues done only on its last accepted event."
//
// Immediate assertions only; the installed open-source Yosys frontend has no
// concurrent SVA. Free inputs are (* anyseq *), so every launch/stop/event race
// is explored, including invalid and busy launches.
module cnt_fv #(
    parameter integer WIDTH = 4
) (
    input wire clk,
    input wire reset_n
);
    (* anyseq *) wire start;
    (* anyseq *) wire stop;
    (* anyseq *) wire [WIDTH-1:0] count;
    (* anyseq *) wire event_in;

    wire start_accept, start_reject, event_accept, done, active;
    wire [WIDTH-1:0] remaining;

    pe_cnt #(.WIDTH(WIDTH)) dut (
        .clk_i(clk), .reset_n_i(reset_n),
        .start_i(start), .stop_i(stop), .count_i(count), .event_i(event_in),
        .start_accept_o(start_accept), .start_reject_o(start_reject),
        .event_accept_o(event_accept), .done_o(done),
        .active_o(active), .remaining_o(remaining)
    );

    reg f_past_valid = 1'b0;
    always @(posedge clk) f_past_valid <= 1'b1;

    // ---------------- ASSUMPTIONS (complete list) ----------------
    // A1: start from reset; reset free afterwards.
    always @(posedge clk) if (!f_past_valid) assume (!reset_n);
    // No other assumption. count may be zero, start may collide with stop and
    // with events, and events may arrive while idle.

    always @(posedge clk) begin
        if (reset_n) begin
            // CNT1: THE UNDERFLOW INVARIANT. An active counter always has at
            // least one event left, so the decrement can never wrap.
            if (active) assert (remaining != 0);
            // CNT2: an inactive counter holds zero, so a stray event cannot
            // decrement a stale value.
            if (!active) assert (remaining == 0);
            // CNT3: done is raised only together with an accepted event whose
            // remaining count is exactly one, i.e. only on the LAST event.
            if (done) begin
                assert (event_accept);
                assert (remaining == 1);
            end
            // CNT4: events are only accepted while active and not stopping.
            if (event_accept) begin
                assert (active);
                assert (!stop);
                assert (event_in);
            end
            // CNT5: a launch is accepted only when idle with a nonzero count and
            // no competing stop; acceptance and rejection are exclusive.
            if (start_accept) begin
                assert (!active);
                assert (count != 0);
                assert (!stop);
            end
            assert (!(start_accept && start_reject));
            // CNT6: stop wins over everything on its edge.
            if (stop) begin
                assert (!event_accept);
                assert (!done);
                assert (!start_accept);
            end
        end

        if (f_past_valid && reset_n && $past(reset_n)) begin
            // CNT7: after the final event the counter is idle, so there is no
            // same-edge restart and no continued counting.
            if ($past(done)) begin
                assert (!active);
                assert (remaining == 0);
            end
            // CNT8: remaining decreases by exactly one per accepted event and is
            // otherwise unchanged, unless a launch or stop intervened.
            if (!$past(stop) && !$past(start_accept) && $past(active)) begin
                if ($past(event_accept))
                    assert (remaining == $past(remaining) - 1'b1);
                else
                    assert (remaining == $past(remaining));
            end
            // CNT9: an accepted launch loads exactly the offered count.
            if ($past(start_accept) && !$past(stop))
                assert (remaining == $past(count) && active);
        end
    end

    // ---------------- COVER ----------------
    always @(posedge clk) begin
        if (f_past_valid && reset_n && $past(reset_n)) begin
            cover (done);                                   // a transfer completes
            cover ($past(done) && start_accept);            // relaunch after done
            cover ($past(active) && stop && !active);       // cancellation
            cover (start_reject && active);                 // busy launch rejected
            cover (start_reject && !active && start);       // zero-count launch rejected
        end
    end
endmodule
