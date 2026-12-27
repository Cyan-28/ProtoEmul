`timescale 1ns/1ps
// Channel-local boundary arbiter and watchdog, independent of instruction encoding.
// This is a component of the lifecycle, not the loader or activation sequencer.
module pe_safe_drain #(
    parameter integer WATCHDOG_WIDTH = 16
) (
    input  wire clk_i,
    input  wire reset_n_i,
    input  wire execution_enable_i,
    input  wire quiescent_i,
    input  wire safe_request_i,
    // Requests below represent resource-ready effects, before this arbiter.
    input  wire instruction_effect_i,
    input  wire autonomous_effect_i,
    // An accepted change that needs no permission of its own but still ends SAFE.
    // It already depends on execution_allowed_o, so it must not join the requests above.
    input  wire revoke_i,
    output wire instruction_effect_accept_o,
    output wire autonomous_effect_accept_o,
    output wire safe_accept_o,
    output wire execution_allowed_o,
    input  wire commit_i,
    input  wire image_ready_i,
    input  wire [WATCHDOG_WIDTH-1:0] timeout_i,
    // Captured with the commit: if no boundary comes in time, forget the update and
    // carry on (cancel_o) instead of stopping the channel (timeout_o).
    input  wire keep_i,
    output wire commit_accept_o,
    output wire commit_reject_o,
    output wire boundary_capture_o,
    output wire timeout_o,
    output wire cancel_o,
    // Activation completion/failure apply only after boundary capture.
    input  wire activation_complete_i,
    input  wire activation_failed_i,
    output wire release_o,
    output wire safe_o,
    output wire drain_o,
    output wire held_o,
    output wire error_o,
    output wire [WATCHDOG_WIDTH-1:0] remaining_o
);
    localparam [1:0] RUN = 2'd0, DRAIN = 2'd1, HELD = 2'd2, ERROR = 2'd3;
    reg [1:0] state_q;
    reg safe_q, keep_q;
    reg [WATCHDOG_WIDTH-1:0] remaining_q;
    wire live;
    wire fresh_safe;
    wire boundary_valid;
    wire accepted_effect;

    assign live = reset_n_i && ((state_q == RUN) || (state_q == DRAIN));
    // A SAFE with an attached effect cannot create a new usable declaration.
    // Quiescence describes pre-edge pending work, excluding new launch requests.
    assign fresh_safe = execution_enable_i && safe_request_i && quiescent_i &&
                        !instruction_effect_i && !autonomous_effect_i;
    assign boundary_valid = quiescent_i && (safe_q || fresh_safe);
    assign commit_accept_o = reset_n_i && (state_q == RUN) && commit_i &&
                             image_ready_i && (timeout_i != 0);
    assign commit_reject_o = reset_n_i && commit_i && !commit_accept_o;
    assign boundary_capture_o = live && boundary_valid &&
                                (commit_accept_o || (state_q == DRAIN));
    wire expired = reset_n_i && (state_q == DRAIN) && (remaining_q == 1) && !boundary_capture_o;
    assign timeout_o = expired && !keep_q;
    // A cancelled update disturbs nothing: no effect is refused on this edge.
    assign cancel_o = expired && keep_q;

    // Boundary capture and expiry both veto ALL old-program effects on that edge.
    // Autonomous work is not gated by the sequencer's execution enable.
    assign execution_allowed_o = live && !boundary_capture_o && !timeout_o;
    assign instruction_effect_accept_o = execution_allowed_o && execution_enable_i &&
                                         instruction_effect_i;
    assign autonomous_effect_accept_o = execution_allowed_o && autonomous_effect_i;
    assign accepted_effect = instruction_effect_accept_o || autonomous_effect_accept_o;
    // A just-retiring SAFE may supply the captured boundary on this same edge.
    assign safe_accept_o = live && fresh_safe && !timeout_o;
    assign release_o = reset_n_i && (state_q == HELD) &&
                       activation_complete_i && !activation_failed_i;

    assign safe_o = safe_q;
    assign drain_o = (state_q == DRAIN);
    assign held_o = (state_q == HELD) || (state_q == ERROR);
    assign error_o = (state_q == ERROR);
    assign remaining_o = remaining_q;

    always @(posedge clk_i or negedge reset_n_i) begin
        if (!reset_n_i) begin
            state_q <= RUN;
            safe_q <= 1'b0;
            keep_q <= 1'b0;
            remaining_q <= 0;
        end else begin
            if (!live || boundary_capture_o || timeout_o || !quiescent_i || accepted_effect || revoke_i)
                safe_q <= 1'b0;
            else if (safe_accept_o)
                safe_q <= 1'b1;

            case (state_q)
                RUN: begin
                    remaining_q <= 0;
                    if (commit_accept_o) begin
                        if (boundary_capture_o)
                            state_q <= HELD;
                        else begin
                            state_q <= DRAIN;
                            remaining_q <= timeout_i;
                            keep_q <= keep_i;
                        end
                    end
                end
                DRAIN: begin
                    if (boundary_capture_o) begin
                        state_q <= HELD;
                        remaining_q <= 0;
                    end else if (expired) begin
                        state_q <= keep_q ? RUN : ERROR;
                        remaining_q <= 0;
                    end else
                        remaining_q <= remaining_q - 1'b1;
                end
                HELD: begin
                    if (activation_failed_i)
                        state_q <= ERROR;
                    else if (release_o)
                        state_q <= RUN;
                end
                // ERROR is sticky; only this channel's reset exits it.
                ERROR: begin end
                default: begin
                    state_q <= ERROR;
                    safe_q <= 1'b0;
                    remaining_q <= 0;
                end
            endcase
        end
    end

`ifndef SYNTHESIS
    initial begin
        if (WATCHDOG_WIDTH < 1 || WATCHDOG_WIDTH > 32)
            $fatal(1, "WATCHDOG_WIDTH must be between 1 and 32");
    end
`endif
endmodule
