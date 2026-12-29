`timescale 1ns/1ps
// One channel's host/program byte queues and frozen activation flush policy.
// Inputs are synchronous events, not SPI commands. See the queue handoff.
module pe_channel_queues #(
    parameter integer DEPTH = 4,
    parameter integer TENTATIVE = 0,
    parameter integer ADDR_WIDTH = (DEPTH <= 1) ? 1 : $clog2(DEPTH)
) (
    input wire clk_i, input wire reset_n_i,
    input wire commit_accept_i, input wire [1:0] commit_flush_i,
    input wire cancel_i,              // drop the pending update and its flush; state only
    input wire activation_success_i, input wire activation_abort_i,
    output wire update_pending_o, output wire [1:0] frozen_flush_o,
    output wire activation_consumed_o, output wire [1:0] flush_applied_o,
    input wire host_tx_push_i, input wire [7:0] host_tx_data_i,
    output wire host_tx_accept_o, output wire host_tx_retry_flush_o,
    output wire host_tx_would_block_o,
    input wire host_rx_pop_i, output wire [7:0] host_rx_data_o,
    output wire host_rx_accept_o, output wire host_rx_retry_flush_o,
    output wire host_rx_would_block_o,
    // Offered program effects and final permission from the safety arbiter.
    input wire program_allow_i,
    input wire program_tx_pop_i, output wire program_tx_ready_o,
    output wire program_tx_accept_o, output wire [7:0] program_tx_data_o,
    input wire program_rx_push_i, input wire [7:0] program_rx_data_i,
    output wire program_rx_ready_o, output wire program_rx_accept_o,
    output wire tx_empty_o, output wire tx_full_o,
    output wire rx_empty_o, output wire rx_full_o,
    output wire [ADDR_WIDTH:0] tx_count_o, output wire [ADDR_WIDTH:0] rx_count_o,
    // Tentative access, used only when TENTATIVE is set. Keep, rewind and drop
    // are accepted instructions already cleared by the safety arbiter.
    input wire program_tx_tentative_i, input wire program_tx_keep_i, input wire program_tx_rewind_i,
    input wire host_tx_clear_i,
    // program_allow_i stays low for a push that does not fit, because the arbiter
    // only sees effects that can happen. This one says the attempt itself counted.
    input wire program_running_i,
    input wire program_rx_tentative_i, input wire program_rx_keep_i, input wire program_rx_drop_i,
    output wire tx_any_o, output wire tx_packet_o, output wire rx_lost_o,
    // Long queues only: see pe_long_queues.v.
    input wire host_tx_hide_i, input wire host_tx_show_i, input wire counted_i,
    output wire tx_start_o, output wire [2:0] rx_ready_o,
    // The memory that holds long queues.
    output wire mem_read_o, mem_write_o, output wire [ADDR_WIDTH:0] mem_address_o,
    output wire [7:0] mem_data_o, input wire [7:0] mem_data_i
);
    reg pending_q;
    reg [1:0] flush_q;
    wire [7:0] tx_head, rx_head;
    wire tx_push_ready, rx_pop_ready;
    assign update_pending_o = pending_q;
    assign frozen_flush_o = flush_q;
    // Abort wins a conflicting success. No success without a pending commit.
    assign activation_consumed_o = pending_q &&
                                   activation_success_i && !activation_abort_i;
    assign flush_applied_o = {2{activation_consumed_o}} & flush_q;
    always @(posedge clk_i or negedge reset_n_i) begin
        if (!reset_n_i) begin
            pending_q <= 0; flush_q <= 0;
        end else if (pending_q) begin
            if (activation_abort_i || activation_consumed_o || cancel_i) begin
                pending_q <= 0; flush_q <= 0;
            end
        end else if (commit_accept_i && !activation_abort_i) begin
            pending_q <= 1; flush_q <= commit_flush_i;
        end
    end

    generate if (DEPTH > 64) begin : long_queues
        // The same rules as packet_queues below, with the bytes in a memory.
        reg lost_q;
        wire tx_space, tx_waiting, rx_space;
        assign tx_push_ready = tx_space && !flush_applied_o[0] && !host_tx_clear_i;
        assign program_tx_ready_o = tx_waiting && !host_tx_clear_i;
        assign rx_pop_ready = rx_ready_o != 0 && !flush_applied_o[1];
        assign host_tx_accept_o = host_tx_push_i && tx_push_ready;
        assign host_rx_accept_o = host_rx_pop_i && rx_pop_ready;
        assign program_tx_accept_o = program_tx_pop_i && program_allow_i && program_tx_ready_o;
        assign program_rx_ready_o = rx_space;
        assign program_rx_accept_o = program_rx_push_i && program_allow_i && rx_space;
        pe_long_queues #(.AW(ADDR_WIDTH)) queues (
            .clk_i(clk_i), .reset_n_i(reset_n_i), .counted_i(counted_i),
            .tx_flush_i(flush_applied_o[0] || host_tx_clear_i), .tx_push_i(host_tx_accept_o),
            .tx_hide_i(host_tx_hide_i), .tx_show_i(host_tx_show_i), .tx_data_i(host_tx_data_i),
            .tx_start_o(tx_start_o), .tx_space_o(tx_space), .tx_used_o(tx_count_o),
            .tx_take_i(program_tx_accept_o), .tx_tentative_i(program_tx_tentative_i),
            .tx_keep_i(program_tx_keep_i), .tx_rewind_i(program_tx_rewind_i || activation_consumed_o),
            .tx_ready_o(tx_waiting), .tx_any_o(tx_any_o), .tx_packet_o(tx_packet_o), .tx_head_o(tx_head),
            .rx_flush_i(flush_applied_o[1]), .rx_put_i(program_rx_accept_o), .rx_tentative_i(program_rx_tentative_i),
            .rx_data_i(program_rx_data_i), .rx_keep_i(program_rx_keep_i), .rx_drop_i(program_rx_drop_i || activation_consumed_o),
            .rx_space_o(rx_space), .rx_empty_o(rx_empty_o),
            .rx_take_i(host_rx_accept_o), .rx_ready_o(rx_ready_o), .rx_head_o(rx_head), .rx_count_o(rx_count_o),
            .mem_read_o(mem_read_o), .mem_write_o(mem_write_o), .mem_address_o(mem_address_o),
            .mem_data_o(mem_data_o), .mem_data_i(mem_data_i)
        );
        assign tx_empty_o = tx_count_o == 0;
        assign tx_full_o = !tx_space;
        assign rx_full_o = !rx_space;
        assign rx_lost_o = lost_q;
        always @(posedge clk_i or negedge reset_n_i) begin
            if (!reset_n_i) lost_q <= 0;
            else if (program_rx_keep_i || program_rx_drop_i || activation_consumed_o ||
                     (program_rx_accept_o && !program_rx_tentative_i)) lost_q <= 0;
            else if (program_rx_push_i && program_running_i && program_rx_tentative_i && !program_rx_accept_o)
                lost_q <= 1;
        end
    end else if (TENTATIVE != 0) begin : packet_queues
        assign {mem_read_o, mem_write_o, mem_address_o, mem_data_o} = 0;
        assign tx_start_o = 1'b0; assign rx_ready_o = 3'b0;  // the host works these out from the counts
        // A new program starts with nothing tentative: unconfirmed reads return
        // to the queue and unconfirmed writes are discarded.
        wire [ADDR_WIDTH:0] tx_unread, rx_used;
        reg lost_q;
        // The program cannot run while an activation completes, so only the host must be kept from
        // touching a queue in the clock of its flush. host_tx_clear_i can meet a running program.
        wire tx_space, tx_waiting, rx_waiting;
        assign tx_push_ready = tx_space && !flush_applied_o[0] && !host_tx_clear_i;
        assign program_tx_ready_o = tx_waiting && !host_tx_clear_i;
        assign rx_pop_ready = rx_waiting && !flush_applied_o[1];
        pe_packet_fifo #(.WIDTH(8), .DEPTH(DEPTH)) tx (
            .clk_i(clk_i), .reset_n_i(reset_n_i), .flush_i(flush_applied_o[0] || host_tx_clear_i),
            .push_i(host_tx_push_i && tx_push_ready), .push_tentative_i(1'b0), .push_data_i(host_tx_data_i),
            .push_keep_i(1'b0), .push_drop_i(1'b0),
            .pop_i(program_tx_pop_i && program_allow_i && !host_tx_clear_i), .pop_tentative_i(program_tx_tentative_i),
            .pop_keep_i(program_tx_keep_i), .pop_rewind_i(program_tx_rewind_i || activation_consumed_o),
            .push_ready_o(tx_space), .push_accept_o(host_tx_accept_o),
            .pop_ready_o(tx_waiting), .pop_accept_o(program_tx_accept_o),
            .head_o(tx_head), .count_o(tx_unread), .used_o(tx_count_o)
        );
        pe_packet_fifo #(.WIDTH(8), .DEPTH(DEPTH)) rx (
            .clk_i(clk_i), .reset_n_i(reset_n_i), .flush_i(flush_applied_o[1]),
            .push_i(program_rx_push_i && program_allow_i), .push_tentative_i(program_rx_tentative_i),
            .push_data_i(program_rx_data_i),
            .push_keep_i(program_rx_keep_i), .push_drop_i(program_rx_drop_i || activation_consumed_o),
            .pop_i(host_rx_pop_i && rx_pop_ready), .pop_tentative_i(1'b0), .pop_keep_i(1'b0), .pop_rewind_i(1'b0),
            .push_ready_o(program_rx_ready_o), .push_accept_o(program_rx_accept_o),
            .pop_ready_o(rx_waiting), .pop_accept_o(host_rx_accept_o),
            .head_o(rx_head), .count_o(rx_count_o), .used_o(rx_used)
        );
        assign tx_empty_o = tx_count_o == 0;
        assign tx_full_o = tx_count_o == DEPTH;
        assign rx_empty_o = rx_count_o == 0;
        assign rx_full_o = rx_used == DEPTH;
        assign tx_any_o = tx_unread != 0;
        // The byte at the head is a length and that many more bytes follow it.
        assign tx_packet_o = tx_any_o && ({{(8-ADDR_WIDTH){1'b0}}, tx_unread} > {1'b0, tx_head});
        // A tentative byte found no space, so the group must not be kept.
        assign rx_lost_o = lost_q;
        always @(posedge clk_i or negedge reset_n_i) begin
            if (!reset_n_i) lost_q <= 0;
            else if (program_rx_keep_i || program_rx_drop_i || activation_consumed_o ||
                     (program_rx_accept_o && !program_rx_tentative_i)) lost_q <= 0;
            else if (program_rx_push_i && program_running_i && program_rx_tentative_i && !program_rx_accept_o)
                lost_q <= 1;
        end
    end else begin : byte_queues
        assign {mem_read_o, mem_write_o, mem_address_o, mem_data_o} = 0;
        assign tx_start_o = 1'b0; assign rx_ready_o = 3'b0;
        pe_fifo #(.WIDTH(8), .DEPTH(DEPTH), .ADDR_WIDTH(ADDR_WIDTH)) tx (
            .clk_i(clk_i), .reset_n_i(reset_n_i), .flush_i(flush_applied_o[0]),
            .push_i(host_tx_push_i), .push_data_i(host_tx_data_i),
            .pop_i(program_tx_pop_i && program_allow_i),
            .push_ready_o(tx_push_ready), .pop_ready_o(program_tx_ready_o),
            .push_accept_o(host_tx_accept_o), .pop_accept_o(program_tx_accept_o),
            .head_o(tx_head), .empty_o(tx_empty_o), .full_o(tx_full_o), .count_o(tx_count_o)
        );
        pe_fifo #(.WIDTH(8), .DEPTH(DEPTH), .ADDR_WIDTH(ADDR_WIDTH)) rx (
            .clk_i(clk_i), .reset_n_i(reset_n_i), .flush_i(flush_applied_o[1]),
            .push_i(program_rx_push_i && program_allow_i), .push_data_i(program_rx_data_i),
            .pop_i(host_rx_pop_i),
            .push_ready_o(program_rx_ready_o), .pop_ready_o(rx_pop_ready),
            .push_accept_o(program_rx_accept_o), .pop_accept_o(host_rx_accept_o),
            .head_o(rx_head), .empty_o(rx_empty_o), .full_o(rx_full_o), .count_o(rx_count_o)
        );
        assign tx_any_o = !tx_empty_o;
        assign tx_packet_o = 1'b0;
        assign rx_lost_o = 1'b0;
    end endgenerate
    // Accept is also the read-payload-valid indication; rejected reads expose zero.
    assign program_tx_data_o = program_tx_accept_o ? tx_head : 8'b0;
    assign host_rx_data_o = host_rx_accept_o ? rx_head : 8'b0;
    assign host_tx_retry_flush_o = reset_n_i && host_tx_push_i && flush_applied_o[0];
    assign host_rx_retry_flush_o = reset_n_i && host_rx_pop_i && flush_applied_o[1];
    assign host_tx_would_block_o = reset_n_i && host_tx_push_i &&
                                  !flush_applied_o[0] && !tx_push_ready;
    assign host_rx_would_block_o = reset_n_i && host_rx_pop_i &&
                                  !flush_applied_o[1] && !rx_pop_ready;
endmodule
