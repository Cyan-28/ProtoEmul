`timescale 1ns/1ps
// Synthesizable integration fixture. Pointer/tag inputs stand in for the already
// tested program store; no sequencer, image loader or protocol framing is modeled.
module pe_runtime_fixture (
    input wire clk_i, input wire reset_n_i,
    input wire execution_enable_i, input wire safe_i,
    input wire commit_i, input wire image_ready_i, input wire [7:0] timeout_i,
    input wire [15:0] expected_tag_i, input wire [15:0] resident_tag_i,
    input wire resident_valid_i, input wire active_bank_i, input wire promote_accept_i,
    input wire fault_i, input wire [1:0] flush_i,
    output wire promote_o, output wire lock_o, output wire capture_o, output wire timeout_o,
    output wire initialize_o, output wire success_o, output wire error_o, output wire valid_o,
    output wire commit_accept_o, output wire commit_reject_o,
    input wire launch_i, input wire [1:0] width_i, input wire lsb_first_i,
    input wire [31:0] tx_data_i, input wire [5:0] count_i,
    input wire [7:0] first_delay_i, input wire [7:0] period_i, input wire serial_i,
    input wire [3:0] levels_i,
    output wire launch_accept_o, output wire event_accept_o, output wire done_o,
    output wire active_o, output wire [31:0] shift_tx_o, output wire [31:0] shift_rx_o,
    output wire [3:0] rising_o, output wire [3:0] falling_o,
    input wire host_push_i, input wire [7:0] host_data_i, input wire host_pop_i,
    input wire program_rx_push_i, input wire [7:0] program_rx_data_i,
    input wire program_tx_pop_i,
    output wire host_accept_o, output wire host_retry_o,
    output wire rx_accept_o, output wire [7:0] rx_data_o,
    output wire tx_accept_o, output wire [7:0] tx_data_o,
    output wire [2:0] tx_count_o, output wire [2:0] rx_count_o,
    output wire [3:0] pin_data_o, output wire [3:0] pin_oe_o
);
    wire instruction_accept, autonomous_accept, execution;
    wire launch_effect, event_effect, quiescent, hold_pins, abort_update;
    wire tx_ready, rx_ready, serial;
    pe_activation #(.WATCHDOG_WIDTH(8)) control (.keep_i(1'b0), .cancel_o(), .revoke_i(1'b0), 
        .clk_i(clk_i), .reset_n_i(reset_n_i), .execution_enable_i(execution_enable_i),
        .quiescent_i(quiescent), .safe_request_i(safe_i),
        .instruction_effect_i(launch_effect || (program_rx_push_i && rx_ready) || (program_tx_pop_i && tx_ready)),
        .autonomous_effect_i(event_effect), .instruction_effect_accept_o(instruction_accept),
        .autonomous_effect_accept_o(autonomous_accept), .safe_accept_o(), .execution_allowed_o(execution),
        .commit_i(commit_i), .image_ready_i(image_ready_i), .timeout_i(timeout_i),
        .expected_tag_i(expected_tag_i), .commit_accept_o(commit_accept_o), .commit_reject_o(commit_reject_o),
        .active_bank_i(active_bank_i), .promote_o(promote_o), .promote_accept_i(promote_accept_i),
        .staging_locked_o(lock_o), .resident_valid_i(resident_valid_i), .resident_tag_i(resident_tag_i),
        .activation_fault_i(fault_i), .initialize_o(initialize_o), .activation_success_o(success_o),
        .activation_abort_o(abort_update), .boundary_capture_o(capture_o), .timeout_o(timeout_o),
        .pin_hold_o(hold_pins), .active_valid_o(valid_o), .safe_o(), .drain_o(), .held_o(), .error_o(error_o),
        .target_bank_o(), .expected_tag_o()
    );
    pe_transfer_engine #(.DIV_WIDTH(8)) runtime (
        .clk_i(clk_i), .reset_n_i(reset_n_i), .initialize_i(initialize_o),
        // valid_o depends on registers. Combinational timeout/capture must not
        // suppress the very offered event used by the safety arbiter.
        .hold_i(!valid_o), .timer_enable_i(1'b1), .launch_i(launch_i),
        .instruction_allow_i(instruction_accept), .first_delay_i(first_delay_i), .period_i(period_i),
        .count_i(count_i), .width_i(width_i), .lsb_first_i(lsb_first_i), .tx_data_i(tx_data_i), .serial_i(serial_i),
        .launch_ready_o(), .launch_effect_o(launch_effect), .launch_accept_o(launch_accept_o), .launch_invalid_o(),
        .event_effect_o(event_effect), .autonomous_allow_i(autonomous_accept), .event_accept_o(event_accept_o),
        .done_o(done_o), .quiescent_o(quiescent), .active_o(active_o), .serial_o(serial),
        .tx_data_o(shift_tx_o), .rx_data_o(shift_rx_o), .delay_remaining_o(), .count_remaining_o(),
        .levels_i(levels_i), .rising_o(rising_o), .falling_o(falling_o),
        .stop_i(1'b0),.paired_i(1'b0),.paired_o(),.phase_o()
    );
    pe_channel_queues queues (.cancel_i(1'b0), 
        .clk_i(clk_i), .reset_n_i(reset_n_i), .commit_accept_i(commit_accept_o), .commit_flush_i(flush_i),
        .activation_success_i(success_o), .activation_abort_i(abort_update), .update_pending_o(),
        .frozen_flush_o(), .activation_consumed_o(), .flush_applied_o(),
        .host_tx_push_i(host_push_i), .host_tx_data_i(host_data_i), .host_tx_accept_o(host_accept_o),
        .host_tx_retry_flush_o(host_retry_o), .host_tx_would_block_o(),
        .host_rx_pop_i(host_pop_i), .host_rx_data_o(rx_data_o), .host_rx_accept_o(rx_accept_o),
        .host_rx_retry_flush_o(), .host_rx_would_block_o(),
        .program_allow_i(instruction_accept), .program_tx_pop_i(program_tx_pop_i),
        .program_tx_ready_o(tx_ready), .program_tx_accept_o(tx_accept_o), .program_tx_data_o(tx_data_o),
        .program_rx_push_i(program_rx_push_i), .program_rx_data_i(program_rx_data_i),
        .program_rx_ready_o(rx_ready), .program_rx_accept_o(),
        .tx_empty_o(), .tx_full_o(), .rx_empty_o(), .rx_full_o(), .tx_count_o(tx_count_o), .rx_count_o(rx_count_o)
    );
    pe_pin_bank pins (
        .clk_i(clk_i), .reset_n_i(reset_n_i), .hold_i(hold_pins),
        .write_i(event_accept_o), .mask_i(4'b0001), .data_i({3'b0,serial}),
        .oe_i(4'b0001), .open_drain_i(4'b0), .write_accept_o(), .data_o(pin_data_o), .oe_o(pin_oe_o)
    );
endmodule
