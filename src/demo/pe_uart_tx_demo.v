`timescale 1ns/1ps
// Fixed 8N1 framing controller for integration demonstration ONLY.
// This is not the final programmable sequencer or an implementation of image swap.
module pe_uart_tx_demo #(
    parameter integer FIFO_DEPTH = 4,
    parameter integer FIFO_ADDR_WIDTH = (FIFO_DEPTH <= 1) ? 1 : $clog2(FIFO_DEPTH)
) (
    input wire clk_i, input wire reset_n_i, input wire execution_enable_i,
    input wire [15:0] bit_clocks_i,
    input wire host_push_i, input wire [7:0] host_data_i,
    output wire host_accept_o, output wire host_retry_flush_o, output wire host_would_block_o,
    output wire [FIFO_ADDR_WIDTH:0] tx_count_o,
    input wire commit_i, input wire image_ready_i, input wire [15:0] timeout_i,
    input wire flush_tx_i, input wire activation_complete_i, input wire activation_failed_i,
    output wire commit_accept_o, output wire commit_reject_o, output wire boundary_capture_o,
    output wire held_o, output wire error_o, output wire safe_o,
    output wire frame_start_o, output wire frame_done_o, output wire invalid_baud_o,
    output wire tx_data_o, output wire tx_oe_o
);
    localparam [1:0] INIT = 0, DECLARE_SAFE = 1, WAIT_BYTE = 2, FRAME = 3;
    reg [1:0] state_q;
    wire timer_active, count_active, tick_valid, tick_accept, count_done;
    wire [5:0] remaining;
    wire serial, pop_ready, pop_accept;
    wire [7:0] byte_data;
    wire launch_request, instruction_request, instruction_grant, autonomous_grant;
    wire safe_accept, timeout_event, release_event, init_accept, launch;
    wire quiescent, pin_write, pin_value;

    assign quiescent = !timer_active && !count_active && state_q != FRAME;
    assign invalid_baud_o = (bit_clocks_i == 0);
    // Validate the complete launch before requesting any effect. All operands
    // other than bit_clocks are fixed legal constants in this demonstration.
    assign launch_request = state_q == WAIT_BYTE && pop_ready && quiescent && !invalid_baud_o;
    assign instruction_request = state_q == INIT || launch_request;
    assign init_accept = instruction_grant && state_q == INIT;
    assign launch = instruction_grant && launch_request;
    assign frame_start_o = launch;
    assign frame_done_o = count_done;

    pe_safe_drain guard (.keep_i(1'b0), .cancel_o(), .revoke_i(1'b0), 
        .clk_i(clk_i), .reset_n_i(reset_n_i), .execution_enable_i(execution_enable_i),
        .quiescent_i(quiescent), .safe_request_i(state_q == DECLARE_SAFE),
        .instruction_effect_i(instruction_request), .autonomous_effect_i(tick_valid),
        .instruction_effect_accept_o(instruction_grant), .autonomous_effect_accept_o(autonomous_grant),
        .safe_accept_o(safe_accept), .execution_allowed_o(), .commit_i(commit_i), .image_ready_i(image_ready_i),
        .timeout_i(timeout_i), .commit_accept_o(commit_accept_o), .commit_reject_o(commit_reject_o),
        .boundary_capture_o(boundary_capture_o), .timeout_o(timeout_event),
        .activation_complete_i(activation_complete_i), .activation_failed_i(activation_failed_i),
        .release_o(release_event), .safe_o(safe_o), .drain_o(), .held_o(held_o), .error_o(error_o), .remaining_o()
    );
    pe_channel_queues #(.DEPTH(FIFO_DEPTH), .ADDR_WIDTH(FIFO_ADDR_WIDTH)) queues (.cancel_i(1'b0), 
        .clk_i(clk_i), .reset_n_i(reset_n_i), .commit_accept_i(commit_accept_o), .commit_flush_i({1'b0,flush_tx_i}),
        // Registered ERROR breaks feedback through queue readiness and timeout.
        .activation_success_i(release_event), .activation_abort_i(error_o || (held_o && activation_failed_i)),
        .update_pending_o(), .frozen_flush_o(), .activation_consumed_o(), .flush_applied_o(),
        .host_tx_push_i(host_push_i), .host_tx_data_i(host_data_i), .host_tx_accept_o(host_accept_o),
        .host_tx_retry_flush_o(host_retry_flush_o), .host_tx_would_block_o(host_would_block_o),
        .host_rx_pop_i(1'b0), .host_rx_data_o(), .host_rx_accept_o(), .host_rx_retry_flush_o(), .host_rx_would_block_o(),
        .program_allow_i(instruction_grant), .program_tx_pop_i(launch_request), .program_tx_ready_o(pop_ready),
        .program_tx_accept_o(pop_accept), .program_tx_data_o(byte_data),
        .program_rx_push_i(1'b0), .program_rx_data_i(8'b0), .program_rx_ready_o(), .program_rx_accept_o(),
        .tx_empty_o(), .tx_full_o(), .rx_empty_o(), .rx_full_o(), .tx_count_o(tx_count_o), .rx_count_o()
    );
    pe_div timer (
        .clk_i(clk_i), .reset_n_i(reset_n_i), .start_i(launch), .stop_i(held_o),
        .first_delay_i(bit_clocks_i), .period_i(bit_clocks_i), .periodic_i(1'b1),
        .enable_i(1'b1), .event_ready_i(autonomous_grant && count_active), .last_event_i(remaining == 1),
        .start_accept_o(), .start_reject_o(), .event_valid_o(tick_valid), .event_accept_o(tick_accept),
        .active_o(timer_active), .remaining_o()
    );
    pe_cnt counter (
        .clk_i(clk_i), .reset_n_i(reset_n_i), .start_i(launch), .stop_i(held_o), .count_i(6'd10),
        .event_i(tick_accept), .start_accept_o(), .start_reject_o(), .event_accept_o(), .done_o(count_done),
        .active_o(count_active), .remaining_o(remaining)
    );
    pe_shift shift (
        .clk_i(clk_i), .reset_n_i(reset_n_i), .width_i(2'b00), .lsb_first_i(1'b1),
        .tx_load_i(launch), .tx_data_i({24'b0,byte_data}), .tx_advance_i(tick_accept && remaining > 2),
        .rx_clear_i(launch), .rx_sample_i(1'b0), .serial_i(1'b0), .serial_o(serial), .tx_data_o(), .rx_data_o()
    );
    assign pin_write = init_accept || launch || (tick_accept && remaining > 1);
    assign pin_value = init_accept ? 1'b1 : launch ? 1'b0 : remaining > 2 ? serial : 1'b1;
    pe_pin_bank #(.PINS(1), .RESET_DATA(1'b1)) pins (
        .clk_i(clk_i), .reset_n_i(reset_n_i), .hold_i(held_o || boundary_capture_o || timeout_event),
        .write_i(pin_write), .mask_i(1'b1), .data_i(pin_value), .oe_i(1'b1), .open_drain_i(1'b0),
        .write_accept_o(), .data_o(tx_data_o), .oe_o(tx_oe_o)
    );
    always @(posedge clk_i or negedge reset_n_i) begin
        if (!reset_n_i) state_q <= INIT;
        else if (release_event) state_q <= DECLARE_SAFE;
        else case (state_q)
            INIT: if (init_accept) state_q <= DECLARE_SAFE;
            DECLARE_SAFE: if (safe_accept) state_q <= WAIT_BYTE;
            WAIT_BYTE: if (launch) state_q <= FRAME;
            FRAME: if (count_done) state_q <= DECLARE_SAFE;
            default: state_q <= INIT;
        endcase
    end
endmodule
