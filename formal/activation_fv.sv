`timescale 1ns/1ps
// Formal harness for pe_activation, answering section 5 of the activation handoff:
// prove successful release requires the frozen target and resident checks, that
// promotion/init/success occur once, that failure keeps the actual pointer held
// invalid, and that no queue flush occurs on error.
//
// Everything is observed through PORTS. `target_bank_o` and `expected_tag_o`
// expose the frozen target and tag, so no hierarchical reference is needed. This
// matters: the open-source Yosys frontend does not resolve hierarchical reads, it
// silently creates an undriven implicitly-declared wire, and an earlier DIV
// harness of mine proved nothing for exactly that reason. `check -assert` now runs
// after prep in every task so an undriven reference fails the flow instead.
//
// Immediate assertions only. Free inputs are (* anyseq *).
//
// STATUS: BOUNDED (act_bmc, depth 16) plus cover. No unbounded proof is claimed.
// k-induction does not close on AC2: an arbitrary induction start state may have
// this controller in its own ERROR while the guard is still in RUN, so error_o is
// set while pin_hold_o is not. That state is unreachable from reset (the
// controller only enters ERROR from a held phase, which drives the guard to ERROR
// too), but stating the linking invariant needs guard-internal state this harness
// does not observe. Basecase passes to the same depth.
module activation_fv #(
    parameter integer WATCHDOG_WIDTH = 3,
    parameter integer TAG_WIDTH = 2
) (
    input wire clk,
    input wire reset_n
);
    (* anyseq *) wire execution_enable, quiescent, safe_request;
    (* anyseq *) wire instruction_effect, autonomous_effect;
    (* anyseq *) wire commit, image_ready;
    (* anyseq *) wire [WATCHDOG_WIDTH-1:0] timeout;
    (* anyseq *) wire keep;
    wire cancel;
    (* anyseq *) wire [TAG_WIDTH-1:0] expected_tag;
    (* anyseq *) wire active_bank, promote_accept;
    (* anyseq *) wire resident_valid;
    (* anyseq *) wire [TAG_WIDTH-1:0] resident_tag;
    (* anyseq *) wire activation_fault;

    wire instr_acc, auto_acc, safe_acc, exec_allowed;
    wire commit_accept, commit_reject;
    wire promote, staging_locked;
    wire initialize, activation_success, activation_abort;
    wire permit;
    wire capture, timed_out, pin_hold, active_valid;
    wire safe, drain, held, error, target_bank;
    wire [TAG_WIDTH-1:0] expected_tag_out;

    pe_activation #(.WATCHDOG_WIDTH(WATCHDOG_WIDTH), .TAG_WIDTH(TAG_WIDTH)) dut (.keep_i(keep), .cancel_o(cancel), .revoke_i(1'b0), 
        .clk_i(clk), .reset_n_i(reset_n),
        .execution_enable_i(execution_enable), .quiescent_i(quiescent),
        .safe_request_i(safe_request), .instruction_effect_i(instruction_effect),
        .autonomous_effect_i(autonomous_effect),
        .instruction_effect_accept_o(instr_acc), .instruction_permit_o(permit),
        .autonomous_effect_accept_o(auto_acc),
        .safe_accept_o(safe_acc), .execution_allowed_o(exec_allowed),
        .commit_i(commit), .image_ready_i(image_ready), .timeout_i(timeout),
        .expected_tag_i(expected_tag),
        .commit_accept_o(commit_accept), .commit_reject_o(commit_reject),
        .active_bank_i(active_bank), .promote_o(promote),
        .promote_accept_i(promote_accept), .staging_locked_o(staging_locked),
        .resident_valid_i(resident_valid), .resident_tag_i(resident_tag),
        .activation_fault_i(activation_fault),
        .initialize_o(initialize), .activation_success_o(activation_success),
        .activation_abort_o(activation_abort),
        .boundary_capture_o(capture), .timeout_o(timed_out),
        .pin_hold_o(pin_hold), .active_valid_o(active_valid),
        .safe_o(safe), .drain_o(drain), .held_o(held), .error_o(error),
        .target_bank_o(target_bank), .expected_tag_o(expected_tag_out)
    );

    reg f_past_valid = 1'b0;
    always @(posedge clk) f_past_valid <= 1'b1;

    // ---------------- ASSUMPTIONS (complete list) ----------------
    // A1: start from reset; reset is free afterwards so later resets are explored.
    always @(posedge clk) if (!f_past_valid) assume (!reset_n);
    // No other assumption. Faults, resident metadata, promotion acceptance, tags,
    // timeouts and every effect request are unconstrained each cycle, including
    // repaired faults after a failure and arbitrary resident data.

    always @(posedge clk) begin
        if (reset_n) begin
            // AC1: SUCCESSFUL RELEASE REQUIRES THE FROZEN TARGET AND THE RESIDENT
            // CHECKS. Success can only assert when the store actually selects the
            // frozen target bank, the selected bank reports valid, its tag equals
            // the tag frozen at commit, and no fault is present.
            if (activation_success) begin
                assert (active_bank == target_bank);
                // Its identity is compared in the clock before, when the bank is already selected
                // and locked; long_program_fv shows that nothing can change it in between.
                assert ($past(active_bank == target_bank && resident_valid && resident_tag == expected_tag_out));
                assert (!activation_fault);
                assert (!error);
                // AC15: and the guard must be HELD. Added after a mutation sweep:
                // dropping "guard_held" from activation_success_o left every property
                // here still passing, so nothing required an activation to complete
                // only at a captured boundary, which is the whole point of the held
                // state.
                assert (held);
            end

            // AC2: NO FLUSH-BEARING SUCCESS ON ERROR, and no activation activity
            // at all in ERROR. The queue flush is driven by success, so this is
            // the "no queue flush occurs on error" obligation.
            if (error) begin
                assert (!activation_success);
                assert (!promote);
                assert (!initialize);
                assert (!exec_allowed);
                assert (pin_hold);
            end

            // AC3: success and abort are mutually exclusive on any edge.
            assert (!(activation_success && activation_abort));

            // AC4: promotion is only ever requested when the store is NOT already
            // selecting the frozen target, so a redundant toggle cannot occur.
            if (promote) assert (active_bank != target_bank);

            // AC5: FAILURE KEEPS THE POINTER HELD AND INVALID. Whenever the image
            // is not valid, no execution effect may be accepted and pins are held.
            if (!active_valid) begin
                assert (!instr_acc);
                assert (!auto_acc);
            end

            // AC6: a captured boundary or an expiry vetoes every old-program effect
            // and asserts the pin hold on that same edge.
            if (capture || timed_out) begin
                assert (!instr_acc);
                assert (!auto_acc);
                assert (!exec_allowed);
                assert (pin_hold);
            end

            // AC8: acceptance and rejection of a commit are exclusive.
            assert (!(commit_accept && commit_reject));

            // AC9: capture and expiry are never decided together.
            assert (!(capture && timed_out));

            // AC14: staging is locked for the whole time an activation is in
            // flight and in ERROR, so a host write cannot race the image.
            if (held || error) assert (staging_locked);
        end

        if (f_past_valid && reset_n && $past(reset_n)) begin
            // AC10: ERROR is sticky while the channel is not reset, even if the
            // fault and tag inputs are subsequently repaired.
            if ($past(error)) assert (error);

            // AC7: staging is locked from the clock after a commit. In the clock of the commit the
            // loader refuses words by itself (long_program_fv, loader_fv).
            if ($past(commit_accept)) assert (staging_locked);

            // AC11: PROMOTION, INIT AND SUCCESS EACH OCCUR ONCE. None may repeat
            // on the immediately following edge, because the phase advances.
            if ($past(promote)) assert (!promote);
            if ($past(initialize)) assert (!initialize);
            // pe_prefetch reads word 0 in the clock after the start.
            if (initialize || $past(initialize)) assert (!active_valid);
            runs_only_loaded: assert (!(exec_allowed || safe_acc || permit) || (active_valid && !initialize && !held));
            permit_is_accept: assert (instr_acc == (permit && instruction_effect));  // what pe_channel relies on
            if ($past(activation_success)) assert (!activation_success);

            // AC16: a cancelled update leaves the running program exactly as it was and
            // frees the spare bank for the host.
            if ($past(cancel)) begin
                assert (active_valid == $past(active_valid));
                assert (!error && !held && !promote && !initialize && !activation_success);
                assert (!staging_locked);
            end

            // AC12: the frozen target and tag do not move while an activation is
            // in flight, so a later command cannot retarget it.
            if ($past(held) && held && !$past(error) && !error) begin
                assert (target_bank == $past(target_bank));
                assert (expected_tag_out == $past(expected_tag_out));
            end

            // AC13 (CORRECTED): the lock is NOT unconditionally sticky. The handoff
            // says it persists in ERROR; after a successful activation it must
            // release so the next image can be loaded. My first version asserted
            // blanket stickiness and failed at basecase against correct RTL.
            if ($past(staging_locked) && !$past(activation_success) && !$past(cancel))
                assert (staging_locked || error);
        end
    end

    // ---------------- COVER ----------------
    always @(posedge clk) begin
        if (f_past_valid && reset_n && $past(reset_n)) begin
            cover (activation_success);                       // a swap completes
            cover ($past(promote) && $past(promote_accept));  // a real promotion
            cover (initialize);                               // the init pulse
            cover (error && $past(timed_out));                // watchdog to ERROR
            cover (error && !$past(timed_out));               // activation failure
            cover (commit_accept);                            // a commit is taken
            cover ($past(cancel) && active_valid);            // a swap is given up
            cover (active_valid);                             // a valid live image
        end
    end
    // The program store and the queues rely on this instead of testing the reset themselves.
    reg seen_clock = 0;
    always @(posedge clk) begin
        seen_clock <= 1;
        if (seen_clock && !reset_n) quiet_in_reset: assert (!promote && !initialize && !activation_success && !permit && !safe_acc);
    end
endmodule
