`timescale 1ns/1ps
// Synthesizable integration fixture for flattened loop/driver/latch checks.
// The peer store channel remains accessible. Metadata inputs are loader stubs.
module pe_activation_fixture (
    input wire clk_i, input wire reset_n_i,
    input wire [1:0] channel_reset_n_i,
    input wire execution_enable_i, input wire quiescent_i, input wire safe_i,
    input wire pin_write_i, input wire autonomous_effect_i,
    input wire commit_i, input wire image_ready_i, input wire [15:0] timeout_i,
    input wire [15:0] expected_tag_i, input wire [15:0] resident_tag_i,
    input wire resident_valid_i, input wire fault_i, input wire [1:0] flush_i,
    input wire write_i, input wire write_channel_i, input wire [4:0] write_addr_i,
    input wire [15:0] write_data_i, input wire peer_promote_i, input wire peer_lock_i,
    input wire [4:0] fetch_addr_0_i, input wire [4:0] fetch_addr_1_i,
    input wire host_push_i, input wire [7:0] host_data_i, input wire host_pop_i,
    input wire program_pop_i, input wire program_push_i, input wire [7:0] program_data_i,
    input wire [3:0] pin_data_i, input wire [3:0] pin_oe_i, input wire [3:0] pin_od_i,
    output wire [15:0] fetch_data_0_o, output wire [15:0] fetch_data_1_o,
    output wire write_accept_o, output wire [1:0] bank_o,
    output wire commit_accept_o, output wire commit_reject_o,
    output wire initialize_o, output wire success_o, output wire error_o,
    output wire valid_o, output wire execution_o,
    output wire host_accept_o, output wire host_retry_o, output wire host_block_o,
    output wire host_rx_accept_o, output wire host_rx_retry_o, output wire [7:0] host_rx_data_o,
    output wire program_tx_accept_o, output wire [7:0] program_tx_data_o,
    output wire program_rx_accept_o, output wire [1:0] flush_applied_o,
    output wire [3:0] pin_data_o, output wire [3:0] pin_oe_o
);
    wire promote, lock, instruction_accept, pin_hold, abort_update;
    wire tx_ready, rx_ready;
    wire [1:0] promoted;
    wire control_reset_n = reset_n_i && channel_reset_n_i[0];
    pe_program_store_local #(.DEPTH(16), .USE_LATCHES(0)) store (.fetch_second_i(2'b0), 
        .clk_i(clk_i), .reset_n_i(reset_n_i), .channel_reset_n_i(channel_reset_n_i), .write_valid_i(write_i),
        .write_channel_i(write_channel_i), .write_addr_i(write_addr_i),
        .write_data_i(write_data_i), .write_accept_o(write_accept_o), .write_reject_o(),
        .write_pending_o(), .pending_channel_o(), .staging_locked_i({peer_lock_i,lock}),
        .promote_i({peer_promote_i,promote}), .promote_accept_o(promoted), .active_bank_o(bank_o),
        .fetch_addr_0_i(fetch_addr_0_i), .fetch_addr_0_bank_1_i(fetch_addr_0_i), .fetch_addr_1_i(fetch_addr_1_i), .fetch_addr_1_bank_1_i(fetch_addr_1_i),
        .away_addr_0_i(fetch_addr_0_i), .away_addr_1_i(fetch_addr_1_i), .away_far_i(2'b0), .away_data_0_o(), .away_data_1_o(),
        .fetch_data_0_o(fetch_data_0_o), .fetch_data_1_o(fetch_data_1_o)
    );
    pe_activation control (.keep_i(1'b0), .cancel_o(), .revoke_i(1'b0), 
        .clk_i(clk_i), .reset_n_i(control_reset_n), .execution_enable_i(execution_enable_i),
        .quiescent_i(quiescent_i), .safe_request_i(safe_i),
        .instruction_effect_i(pin_write_i || (program_pop_i && tx_ready) || (program_push_i && rx_ready)),
        .autonomous_effect_i(autonomous_effect_i), .instruction_effect_accept_o(instruction_accept),
        .autonomous_effect_accept_o(), .safe_accept_o(), .execution_allowed_o(execution_o),
        .commit_i(commit_i), .image_ready_i(image_ready_i), .timeout_i(timeout_i),
        .expected_tag_i(expected_tag_i), .commit_accept_o(commit_accept_o), .commit_reject_o(commit_reject_o),
        .active_bank_i(bank_o[0]), .promote_o(promote), .promote_accept_i(promoted[0]),
        .staging_locked_o(lock), .resident_valid_i(resident_valid_i), .resident_tag_i(resident_tag_i),
        .activation_fault_i(fault_i), .initialize_o(initialize_o), .activation_success_o(success_o),
        .activation_abort_o(abort_update), .boundary_capture_o(), .timeout_o(), .pin_hold_o(pin_hold),
        .active_valid_o(valid_o), .safe_o(), .drain_o(), .held_o(), .error_o(error_o),
        .target_bank_o(), .expected_tag_o()
    );
    pe_channel_queues queues (.cancel_i(1'b0), 
        .clk_i(clk_i), .reset_n_i(control_reset_n), .commit_accept_i(commit_accept_o),
        .commit_flush_i(flush_i), .activation_success_i(success_o), .activation_abort_i(abort_update),
        .update_pending_o(), .frozen_flush_o(), .activation_consumed_o(), .flush_applied_o(flush_applied_o),
        .host_tx_push_i(host_push_i), .host_tx_data_i(host_data_i),
        .host_tx_accept_o(host_accept_o), .host_tx_retry_flush_o(host_retry_o), .host_tx_would_block_o(host_block_o),
        .host_rx_pop_i(host_pop_i), .host_rx_data_o(host_rx_data_o), .host_rx_accept_o(host_rx_accept_o),
        .host_rx_retry_flush_o(host_rx_retry_o), .host_rx_would_block_o(),
        .program_allow_i(instruction_accept), .program_tx_pop_i(program_pop_i), .program_tx_ready_o(tx_ready),
        .program_tx_accept_o(program_tx_accept_o), .program_tx_data_o(program_tx_data_o),
        .program_rx_push_i(program_push_i), .program_rx_data_i(program_data_i),
        .program_rx_ready_o(rx_ready), .program_rx_accept_o(program_rx_accept_o),
        .tx_empty_o(), .tx_full_o(), .rx_empty_o(), .rx_full_o(), .tx_count_o(), .rx_count_o()
    );
    pe_pin_bank pins (
        .clk_i(clk_i), .reset_n_i(control_reset_n), .hold_i(pin_hold),
        .write_i(pin_write_i && instruction_accept), .mask_i(4'hf),
        .data_i(pin_data_i), .oe_i(pin_oe_i), .open_drain_i(pin_od_i),
        .write_accept_o(), .data_o(pin_data_o), .oe_o(pin_oe_o)
    );
endmodule
