`timescale 1ns/1ps
// Formal harness for pe_safe_drain.
//
// Syntax note: the open-source Yosys frontend has no concurrent SVA. Every
// property below is an immediate assert/assume/cover inside a clocked always
// block, using $past guarded by f_past_valid. Do not rewrite these as
// `assert property (... |-> ...)`; that form needs the proprietary Verific
// frontend and will not parse here.
//
// Free inputs are declared (* anyseq *), so the proofs hold for every input
// sequence, including malformed and racing requests. Assumptions are listed
// explicitly in section ASSUMPTIONS below and nowhere else.
module guard_fv #(
    parameter integer WATCHDOG_WIDTH = 3
) (
    input wire clk,
    input wire reset_n
);
    (* anyseq *) wire execution_enable;
    (* anyseq *) wire quiescent;
    (* anyseq *) wire safe_request;
    (* anyseq *) wire instruction_effect;
    (* anyseq *) wire autonomous_effect;
    (* anyseq *) wire revoke;
    (* anyseq *) wire commit;
    (* anyseq *) wire image_ready;
    (* anyseq *) wire [WATCHDOG_WIDTH-1:0] timeout;
    (* anyseq *) wire keep;
    wire cancel;
    (* anyseq *) wire activation_complete;
    (* anyseq *) wire activation_failed;

    wire instr_acc, auto_acc, safe_acc, exec_allowed;
    wire commit_acc, commit_rej, capture, timed_out, rel;
    wire safe_s, drain_s, held_s, error_s;
    wire [WATCHDOG_WIDTH-1:0] remaining;

    pe_safe_drain #(.WATCHDOG_WIDTH(WATCHDOG_WIDTH)) dut (.keep_i(keep), .cancel_o(cancel), .revoke_i(revoke), 
        .clk_i(clk), .reset_n_i(reset_n),
        .execution_enable_i(execution_enable), .quiescent_i(quiescent),
        .safe_request_i(safe_request),
        .instruction_effect_i(instruction_effect),
        .autonomous_effect_i(autonomous_effect),
        .instruction_effect_accept_o(instr_acc),
        .autonomous_effect_accept_o(auto_acc),
        .safe_accept_o(safe_acc), .execution_allowed_o(exec_allowed),
        .commit_i(commit), .image_ready_i(image_ready), .timeout_i(timeout),
        .commit_accept_o(commit_acc), .commit_reject_o(commit_rej),
        .boundary_capture_o(capture), .timeout_o(timed_out),
        .activation_complete_i(activation_complete),
        .activation_failed_i(activation_failed),
        .release_o(rel), .safe_o(safe_s), .drain_o(drain_s),
        .held_o(held_s), .error_o(error_s), .remaining_o(remaining)
    );

    // What the host asked for with the update now pending.
    reg f_keep = 1'b0;
    always @(posedge clk) if (commit_acc && !capture) f_keep <= keep;
    reg f_past_valid = 1'b0;
    always @(posedge clk) f_past_valid <= 1'b1;

    // ---------------- ASSUMPTIONS (complete list) ----------------
    // A1: the design starts from its reset state. Reset is asserted for the
    //     first cycle and then left free, so later resets are still explored.
    always @(posedge clk) begin
        if (!f_past_valid) assume (!reset_n);
    end
    // No other assumption is made. Every request input, including simultaneous
    // commit/effect/SAFE races, malformed commits with image_ready low, a zero
    // timeout, and activation responses outside HELD, remains unconstrained.

    // Is a SAFE in force? Written from the rule in docs/instruction-set.md: SAFE holds from the clock it
    // is accepted until the program or its transfer does anything, or the channel stops running.
    reg f_declared = 1'b0;
    always @(posedge clk or negedge reset_n)
        if (!reset_n) f_declared <= 1'b0;
        else if (instr_acc || auto_acc || revoke || !quiescent || capture || timed_out || held_s) f_declared <= 1'b0;
        else if (safe_acc) f_declared <= 1'b1;

    // ---------------- SAFETY PROPERTIES ----------------
    always @(posedge clk) begin
        if (reset_n) begin
            // P_EXCL: a capture and an expiry can never be decided on one edge.
            assert (!(capture && timed_out));

            // P9a: nothing that changes observable state may be accepted on the
            // edge that captures the boundary or expires the deadline.
            if (capture || timed_out) begin
                assert (!instr_acc);
                assert (!auto_acc);
                assert (!exec_allowed);
            end

            // P_KEEP: the deadline does what the commit asked for, one thing only.
            if (drain_s && remaining == 1 && !capture) begin
                assert (cancel == f_keep);
                assert (timed_out == !f_keep);
            end else assert (!cancel && !timed_out);
            // Cancelling refuses nothing the old program does on that edge.
            if (cancel) assert (exec_allowed && instr_acc == (instruction_effect && execution_enable) &&
                                auto_acc == autonomous_effect);

            // P9b: a boundary is only ever captured while autonomous work is
            // quiescent, so activation cannot land on top of pending work.
            if (capture) assert (quiescent);

            // P_SAFE: the promise of the whole design. A swap happens only while a SAFE is in
            // force, and as soon as one is. Nothing else sets or keeps the flag.
            if (drain_s) assert (capture == (quiescent && (f_declared || safe_acc)));
            assert (safe_s == f_declared);
            if (safe_acc) assert (safe_request && execution_enable && quiescent);

            // P9c: capture only happens for an accepted update, never idly.
            // The commit's own clock is too early: see pe_safe_drain.
            if (capture) assert (drain_s && !commit_acc);

            // P3a: a draining channel always holds a positive countdown, so
            // DRAIN can never sit forever at zero.
            assert (!(drain_s && remaining == 0));

            // P_ERR_EXCL: ERROR and DRAIN are distinct states.
            assert (!(drain_s && error_s));

            // P_EXEC: no old-program execution is permitted once held or failed.
            if (held_s || error_s) assert (!exec_allowed);

            // P_COMMIT: accept and reject are mutually exclusive.
            assert (!(commit_acc && commit_rej));
        end

        if (f_past_valid && reset_n && $past(reset_n)) begin
            // P4: ERROR is sticky while this channel is not reset.
            if ($past(error_s)) assert (error_s);

            // P_KEEP2: afterwards the channel is running, not held or failed.
            if ($past(cancel)) assert (!drain_s && !held_s && !error_s);

            // P3b: consecutive draining edges strictly decrement the deadline,
            // which with P3a bounds the drain without a liveness engine.
            if ($past(drain_s) && drain_s)
                assert (remaining == $past(remaining) - 1'b1);

            // P3c: a rejected commit cannot reload or extend a running deadline.
            if ($past(drain_s) && $past(commit_rej) && drain_s)
                assert (remaining == $past(remaining) - 1'b1);

            // P9d: the SAFE flag can only be set by an accepted SAFE retirement.
            if (!$past(safe_s) && safe_s) assert ($past(safe_acc));
            // An accepted KEEPTX or KEEPRX ends any earlier SAFE.
            if ($past(revoke)) assert (!safe_s);
        end
    end

    reg f_cancelled = 1'b0;
    always @(posedge clk) f_cancelled <= reset_n && (f_cancelled || cancel);
    // ---------------- COVER (non-vacuity / meaningful activity) ----------------
    // Each cover must produce a trace showing the scenario is reachable, so a
    // passing assert set cannot be vacuous.
    always @(posedge clk) begin
        if (f_past_valid && reset_n && $past(reset_n)) begin
            // C1: a real drain that ends in ERROR.
            cover ($past(drain_s) && error_s);
            // C2: a boundary captured exactly on the expiry edge. Capture is
            // combinational and coincides with the draining cycle in which
            // remaining == 1, so this must not be written with $past.
            cover (drain_s && remaining == 1 && capture);
            // C3: a swap that captures in the clock after its commit, the soonest it can.
            cover ($past(commit_acc) && capture);
            // C4: a successful activation returning to RUN.
            cover ($past(rel) && !held_s && !error_s);
            // C6: a cancelled update, and a later one that succeeds.
            cover ($past(cancel));
            cover ($past(rel) && f_cancelled);
            // C5: a persistent SAFE surviving an idle stall then capturing.
            cover ($past(safe_s) && !$past(safe_acc) && capture);
        end
    end
endmodule
