`timescale 1ns/1ps
// One channel's activation ordering, including an explicit reset-only bootstrap.
// Image loading/CRC, metadata storage and local execution reset remain external.
module pe_activation #(
    parameter integer WATCHDOG_WIDTH = 16,
    parameter integer TAG_WIDTH = 16
) (
    input wire clk_i, input wire reset_n_i,
    input wire execution_enable_i, input wire quiescent_i,
    input wire safe_request_i, input wire instruction_effect_i,
    input wire autonomous_effect_i, input wire revoke_i,
    output wire instruction_effect_accept_o, output wire autonomous_effect_accept_o,
    output wire instruction_permit_o,
    output wire safe_accept_o, output wire execution_allowed_o,
    input wire commit_i, input wire image_ready_i,
    input wire [WATCHDOG_WIDTH-1:0] timeout_i, input wire keep_i,
    input wire [TAG_WIDTH-1:0] expected_tag_i,
    output wire commit_accept_o, output wire commit_reject_o,
    // Store owns the pointer. Only this controller may request its promotion.
    input wire active_bank_i, output wire promote_o, input wire promote_accept_i,
    output wire staging_locked_o,
    // These describe the selected bank, not the host's live command fields.
    input wire resident_valid_i, input wire [TAG_WIDTH-1:0] resident_tag_i,
    input wire activation_fault_i,
    output wire initialize_o, output wire activation_success_o,
    output wire activation_abort_o,
    output wire boundary_capture_o, output wire timeout_o, output wire cancel_o,
    output wire pin_hold_o, output wire active_valid_o,
    output wire safe_o, output wire drain_o, output wire held_o, output wire error_o,
    output wire target_bank_o, output wire [TAG_WIDTH-1:0] expected_tag_o
);
    localparam [2:0] COLD=0, RUN=1, DRAIN=2, PROMOTE=3, INIT=4, CHECK=5, ERROR=6;
    reg [2:0] state_q;
    reg target_q, valid_q;
    reg [TAG_WIDTH-1:0] tag_q;
    wire cold = (state_q == COLD);
    wire running = (state_q == RUN) || (state_q == DRAIN);
    wire guard_execution, guard_held, guard_error, guard_release;
    wire guard_instruction, guard_autonomous, guard_safe;
    wire phase_held = (state_q == PROMOTE) || (state_q == INIT) || (state_q == CHECK);
    wire selection_ok = (active_bank_i == target_q);
    // The new bank is selected from INIT on and its identity is locked, so CHECK can use the
    // comparison made in INIT. Comparing in CHECK itself would put a sixteen-bit comparison in
    // front of the queues and so of every instruction.
    reg resident_ok_q;
    always @(posedge clk_i or negedge reset_n_i)
        if (!reset_n_i) resident_ok_q <= 0;
        else resident_ok_q <= selection_ok && resident_valid_i && (resident_tag_i == tag_q);
    wire phase_failed = phase_held && (activation_fault_i ||
        ((state_q == PROMOTE) && (selection_ok || !promote_accept_i)) ||
        ((state_q == INIT) && !selection_ok) ||
        ((state_q == CHECK) && !(selection_ok && resident_ok_q)));

    // No feedback from acceptance to the request. A rejected promotion fails
    // closed; this fixed-latency local interface does not support backpressure.
    // Reset is not repeated in these or in the other handshakes of a channel: every register
    // they reach is held by the same reset, and mixing it in made it a slow path of its own.
    assign promote_o = (state_q == PROMOTE) && guard_held &&
                       !guard_error && !activation_fault_i && !selection_ok;
    // Not held back by phase_failed, a slow signal in front of every instruction: if INIT fails,
    // the channel goes to ERROR with this clock, and clearing the program's state does no harm.
    assign initialize_o = (state_q == INIT) && guard_held && !guard_error && !activation_fault_i;
    // The part of phase_failed that applies in CHECK, to keep the promotion out of this path.
    assign activation_success_o = (state_q == CHECK) && guard_held && !guard_error &&
                                  !activation_fault_i && selection_ok && resident_ok_q;
    // REGISTERED error only: never wire combinational timeout into queue abort.
    // A failed activation reaches ERROR, and so this output, one clock later.
    assign activation_abort_o = error_o;
    // From registers only. The loader itself refuses a word in the clock of the commit, so the
    // commit is not repeated here, where it would add a long path through the promotion check.
    assign staging_locked_o = (!cold && (state_q != RUN)) || error_o;
    assign active_valid_o = valid_q && !error_o;
    assign target_bank_o = target_q;
    assign expected_tag_o = tag_q;
    assign error_o = guard_error || (state_q == ERROR);
    assign held_o = guard_held;
    assign pin_hold_o = !reset_n_i || cold || guard_held || boundary_capture_o || timeout_o;
    assign execution_allowed_o = guard_execution && running && valid_q;
    assign instruction_effect_accept_o = guard_instruction && running && valid_q;
    // For requesters that test their own request as well, to leave the search for any effect
    // at all out of their path. With a request the two are the same.
    assign instruction_permit_o = execution_allowed_o && execution_enable_i;
    assign autonomous_effect_accept_o = guard_autonomous && running && valid_q;
    assign safe_accept_o = guard_safe && running && valid_q;

    pe_safe_drain #(.WATCHDOG_WIDTH(WATCHDOG_WIDTH)) guard (
        .clk_i(clk_i), .reset_n_i(reset_n_i),
        // Bootstrap is available only before the first activation after reset.
        // It is not exposed as an instruction SAFE retirement.
        .execution_enable_i(cold || execution_enable_i),
        .quiescent_i(cold || quiescent_i), .safe_request_i(cold || safe_request_i),
        .instruction_effect_i(running && valid_q && instruction_effect_i),
        .autonomous_effect_i(running && valid_q && autonomous_effect_i),
        .revoke_i(running && valid_q && revoke_i),
        .instruction_effect_accept_o(guard_instruction),
        .autonomous_effect_accept_o(guard_autonomous), .safe_accept_o(guard_safe),
        .execution_allowed_o(guard_execution), .commit_i(commit_i),
        .image_ready_i(image_ready_i && (cold || (state_q == RUN))),
        .timeout_i(timeout_i), .keep_i(keep_i), .cancel_o(cancel_o), .commit_accept_o(commit_accept_o),
        .commit_reject_o(commit_reject_o), .boundary_capture_o(boundary_capture_o),
        .timeout_o(timeout_o), .activation_complete_i(activation_success_o),
        .activation_failed_i(phase_failed), .release_o(guard_release),
        .safe_o(safe_o), .drain_o(drain_o), .held_o(guard_held), .error_o(guard_error),
        .remaining_o()
    );

    always @(posedge clk_i or negedge reset_n_i) begin
        if (!reset_n_i) begin
            state_q <= COLD; target_q <= 0; tag_q <= 0; valid_q <= 0;
        end else begin
            if (commit_accept_o) begin
                target_q <= !active_bank_i;
                tag_q <= expected_tag_i;
            end
            if (boundary_capture_o || timeout_o || phase_failed || error_o)
                valid_q <= 0;
            else if (guard_release)
                valid_q <= 1;

            if (error_o || timeout_o || phase_failed)
                state_q <= ERROR;
            else case (state_q)
                COLD, RUN: if (commit_accept_o)
                    state_q <= boundary_capture_o ? PROMOTE : DRAIN;
                DRAIN: if (boundary_capture_o) state_q <= PROMOTE; else if (cancel_o) state_q <= RUN;
                PROMOTE: state_q <= INIT;
                INIT: state_q <= CHECK;
                CHECK: if (guard_release) state_q <= RUN;
                ERROR: begin end
                default: state_q <= ERROR;
            endcase
        end
    end
`ifndef SYNTHESIS
    initial if (TAG_WIDTH < 1) $fatal(1, "TAG_WIDTH must be positive");
`endif
endmodule
