`timescale 1ns/1ps
// Fixed 8N1 receive demonstration, not the final programmable sequencer.
// Reacquisition requires ten complete bit periods of synchronized idle high.
module pe_uart_rx_demo #(
    parameter integer FIFO_DEPTH=4,
    parameter integer FIFO_ADDR_WIDTH=(FIFO_DEPTH<=1)?1:$clog2(FIFO_DEPTH)
) (
    input wire clk_i, input wire reset_n_i, input wire execution_enable_i,
    input wire asynchronous_rx_i, input wire [15:0] bit_clocks_i,
    input wire host_pop_i, output wire [7:0] host_data_o,
    output wire host_accept_o, output wire host_retry_flush_o, output wire host_would_block_o,
    output wire [FIFO_ADDR_WIDTH:0] rx_count_o,
    input wire commit_i, input wire image_ready_i, input wire [15:0] timeout_i,
    input wire flush_rx_i, input wire activation_complete_i, input wire activation_failed_i,
    output wire commit_accept_o, output wire commit_reject_o, output wire boundary_capture_o,
    output wire held_o, output wire error_o, output wire safe_o, output wire timeout_o,
    output wire input_ready_o, output wire armed_o, output wire frame_active_o,
    output wire frame_start_o, output wire frame_done_o, output wire byte_accept_o,
    output wire false_start_o, output wire framing_error_o, output wire overrun_o,
    output wire invalid_baud_o
);
    localparam [1:0] QUALIFY=0, ARMED=1, FRAME=2;
    reg [1:0] state_q;
    reg [19:0] idle_clocks_q;
    reg [15:0] qualification_baud_q;
    wire serial, falling, timer_active, count_active, tick_valid, tick_accept;
    wire [5:0] remaining;
    wire [31:0] rx_data;
    wire instruction_grant, autonomous_grant, safe_accept, release_event;
    wire rx_ready, launch_request, launch, good_stop, bad_start;
    wire quiescent=(state_q!=FRAME) && !timer_active && !count_active;
    wire [19:0] idle_required=({4'b0,bit_clocks_i}<<3)+({4'b0,bit_clocks_i}<<1);
    assign invalid_baud_o=(bit_clocks_i<16'd8);
    assign armed_o=reset_n_i && state_q==ARMED && input_ready_o && !held_o &&
                   !invalid_baud_o && bit_clocks_i==qualification_baud_q;
    assign frame_active_o=reset_n_i && state_q==FRAME && !held_o;
    assign launch_request=armed_o && falling && quiescent;
    assign launch=launch_request && instruction_grant;
    assign frame_start_o=launch;
    assign frame_done_o=tick_accept && remaining==1;
    assign bad_start=tick_accept && remaining==10 && serial;
    assign false_start_o=bad_start;
    assign good_stop=frame_done_o && serial;
    assign framing_error_o=frame_done_o && !serial;
    assign overrun_o=good_stop && !rx_ready;

    pe_input_sync #(.PINS(1)) input_path (
        .clk_i(clk_i),.reset_n_i(reset_n_i),.asynchronous_i(asynchronous_rx_i),
        .rearm_i(held_o),.levels_o(serial),.ready_o(input_ready_o)
    );
    pe_edge #(.PINS(1)) edge_history (
        .clk_i(clk_i),.reset_n_i(reset_n_i),.sample_enable_i(1'b1),
        .rearm_i(held_o || !input_ready_o),.levels_i(serial),
        .rising_o(),.falling_o(falling),.history_valid_o()
    );
    pe_safe_drain guard (.keep_i(1'b0), .cancel_o(), .revoke_i(1'b0), 
        .clk_i(clk_i),.reset_n_i(reset_n_i),.execution_enable_i(execution_enable_i),
        .quiescent_i(quiescent),.safe_request_i(state_q!=FRAME),
        .instruction_effect_i(launch_request),.autonomous_effect_i(tick_valid),
        .instruction_effect_accept_o(instruction_grant),.autonomous_effect_accept_o(autonomous_grant),
        .safe_accept_o(safe_accept),.execution_allowed_o(),
        .commit_i(commit_i),.image_ready_i(image_ready_i),.timeout_i(timeout_i),
        .commit_accept_o(commit_accept_o),.commit_reject_o(commit_reject_o),
        .boundary_capture_o(boundary_capture_o),.timeout_o(timeout_o),
        .activation_complete_i(activation_complete_i),.activation_failed_i(activation_failed_i),
        .release_o(release_event),.safe_o(safe_o),.drain_o(),.held_o(held_o),.error_o(error_o),.remaining_o()
    );
    pe_div timer (
        .clk_i(clk_i),.reset_n_i(reset_n_i),.start_i(launch),.stop_i(held_o),
        .first_delay_i({1'b0,bit_clocks_i[15:1]}),.period_i(bit_clocks_i),.periodic_i(1'b1),
        .enable_i(1'b1),.event_ready_i(autonomous_grant && count_active),
        // Early false-start termination uses last_event, not stop: stop would
        // feed back through timer_valid into bad_start and create a loop.
        .last_event_i(remaining==1 || (remaining==10 && serial)),
        .start_accept_o(),.start_reject_o(),.event_valid_o(tick_valid),.event_accept_o(tick_accept),
        .active_o(timer_active),.remaining_o()
    );
    pe_cnt counter (
        .clk_i(clk_i),.reset_n_i(reset_n_i),.start_i(launch),.stop_i(held_o || bad_start),
        .count_i(6'd10),.event_i(tick_accept),.start_accept_o(),.start_reject_o(),
        .event_accept_o(),.done_o(),.active_o(count_active),.remaining_o(remaining)
    );
    pe_shift shift (
        .clk_i(clk_i),.reset_n_i(reset_n_i),.width_i(2'b00),.lsb_first_i(1'b1),
        .tx_load_i(1'b0),.tx_data_i(32'b0),.tx_advance_i(1'b0),
        .rx_clear_i(launch || held_o),.rx_sample_i(tick_accept && remaining>=2 && remaining<=9),
        .serial_i(serial),.serial_o(),.tx_data_o(),.rx_data_o(rx_data)
    );
    pe_channel_queues #(.DEPTH(FIFO_DEPTH),.ADDR_WIDTH(FIFO_ADDR_WIDTH)) queues (.cancel_i(1'b0), 
        .clk_i(clk_i),.reset_n_i(reset_n_i),.commit_accept_i(commit_accept_o),.commit_flush_i({flush_rx_i,1'b0}),
        .activation_success_i(release_event),.activation_abort_i(error_o || (held_o && activation_failed_i)),
        .update_pending_o(),.frozen_flush_o(),.activation_consumed_o(),.flush_applied_o(),
        .host_tx_push_i(1'b0),.host_tx_data_i(8'b0),.host_tx_accept_o(),.host_tx_retry_flush_o(),.host_tx_would_block_o(),
        .host_rx_pop_i(host_pop_i),.host_rx_data_o(host_data_o),.host_rx_accept_o(host_accept_o),
        .host_rx_retry_flush_o(host_retry_flush_o),.host_rx_would_block_o(host_would_block_o),
        // Input cannot be stalled: a full FIFO drops this entire frame and
        // reports overrun. A same-edge host pop can make room for the byte.
        .program_allow_i(autonomous_grant),.program_tx_pop_i(1'b0),.program_tx_ready_o(),
        .program_tx_accept_o(),.program_tx_data_o(),.program_rx_push_i(good_stop),
        .program_rx_data_i(rx_data[7:0]),.program_rx_ready_o(rx_ready),.program_rx_accept_o(byte_accept_o),
        .tx_empty_o(),.tx_full_o(),.rx_empty_o(),.rx_full_o(),.tx_count_o(),.rx_count_o(rx_count_o)
    );
    always @(posedge clk_i or negedge reset_n_i) begin
        if(!reset_n_i) begin state_q<=QUALIFY; idle_clocks_q<=0; qualification_baud_q<=0; end
        else if(held_o || boundary_capture_o || timeout_o || release_event || !input_ready_o) begin
            state_q<=QUALIFY; idle_clocks_q<=0; qualification_baud_q<=bit_clocks_i;
        end else if(state_q!=FRAME && (invalid_baud_o || bit_clocks_i!=qualification_baud_q)) begin
            state_q<=QUALIFY; idle_clocks_q<=0; qualification_baud_q<=bit_clocks_i;
        end else case(state_q)
            QUALIFY: begin
                if(!serial) idle_clocks_q<=0;
                else begin
                    if(idle_clocks_q<idle_required) idle_clocks_q<=idle_clocks_q+1'b1;
                    // N+1 high observations span N complete clock intervals.
                    if(idle_clocks_q>=idle_required && safe_accept) state_q<=ARMED;
                end
            end
            ARMED: begin
                if(launch) state_q<=FRAME;
                // A start missed with execution disabled must not turn a later
                // data edge into a frame start. Reacquire from an idle gap.
                else if(falling) begin state_q<=QUALIFY; idle_clocks_q<=0; end
            end
            FRAME: begin
                if(bad_start || framing_error_o) begin state_q<=QUALIFY; idle_clocks_q<=0; end
                else if(good_stop) state_q<=ARMED;
            end
            default: begin state_q<=QUALIFY; idle_clocks_q<=0; end
        endcase
    end
endmodule
