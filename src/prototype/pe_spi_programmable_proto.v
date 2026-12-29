`timescale 1ns/1ps
// First pin-level SPI host integration, separate from the development-port top.
module pe_spi_programmable_proto #(
    parameter integer DEPTH=32, USE_LATCHES=0, IW=$clog2(DEPTH+5),
    parameter integer EXTENDED=0, FIFO_DEPTH=4, FW=$clog2(FIFO_DEPTH)+1
) (
    input wire clk_i, reset_n_i,
    input wire host_cs_n_i, host_sck_i, host_mosi_i,
    output wire host_miso_o, host_miso_oe_o,
    input wire [7:0] asynchronous_pins_i,
    output wire [7:0] pin_data_o, pin_oe_o,
    // One bit a channel, so that the host can wait for a wire instead of asking. With long queues only,
    // received_o says that a byte is there to read; empty_o, that the program has taken all it was sent.
    output reg [1:0] received_o, empty_o, fault_o
);
    wire command,load_command,ch,bank,load_accept,load_reject,load_retry;
    wire [63:0] request,response;
    wire [1:0] local_reset,enable,operation,commit,tx_push,rx_pop;
    wire [IW-1:0] index;
    wire [15:0] data,tag,crc,tx_data,rx_data;
    wire [31:0] timeout_budget;
    wire [3:0] flush;
    wire keep;
    wire [1:0] commit_accept,commit_reject,tx_accept,tx_retry,rx_accept,rx_retry;
    wire [1:0] active_bank,ready,valid,error,seq_fault,runtime_active,rx_overflow;
    wire [11:0] pc;
    wire [1:0] second;
    wire [2*FW-1:0] tx_count,rx_count;
    wire [1:0] tx_clear;
    wire line_config,line_config_accept;
    wire [3:0] line_index;
    wire [7:0] line_status;
    wire [31:0] resident_tag;
    wire [1:0] update_pending,timeout_event;
    wire append,append_flushed;
    wire [7:0] append_data;
    wire tx_hide;
    wire [1:0] tx_show,tx_start;
    wire [5:0] rx_ready;
    integer channel;
    always @(posedge clk_i or negedge reset_n_i)
        if (!reset_n_i) begin received_o<=0; empty_o<=0; fault_o<=0; end
        else for (channel=0; channel<2; channel=channel+1) begin
            received_o[channel]<=rx_ready[channel*3 +: 3]!=0;
            empty_o[channel]<=tx_count[channel*FW +: FW]==0;
            fault_o[channel]<=seq_fault[channel] || error[channel];
        end
    pe_spi_transport transport (
        .clk_i(clk_i),.reset_n_i(reset_n_i),.cs_n_i(host_cs_n_i),
        .sck_i(host_sck_i),.mosi_i(host_mosi_i),.miso_o(host_miso_o),.miso_oe_o(host_miso_oe_o),
        .command_o(command),.request_o(request),.response_i(response),
        .append_i(append),.append_flushed_i(append_flushed),.append_data_i(append_data)
    );
    pe_spi_host #(.DEPTH(DEPTH),.EXTENDED(EXTENDED),.FIFO_DEPTH(FIFO_DEPTH)) host (
        .clk_i(clk_i),.reset_n_i(reset_n_i),.command_i(command),.request_i(request),.response_o(response),
        .channel_reset_n_o(local_reset),.execution_enable_o(enable),
        .load_command_o(load_command),.channel_o(ch),.bank_o(bank),.operation_o(operation),
        .index_o(index),.data_o(data),.tag_o(tag),.crc_o(crc),
        .load_accept_i(load_accept),.load_reject_i(load_reject),.load_retry_i(load_retry),
        .commit_o(commit),.tx_push_o(tx_push),.rx_pop_o(rx_pop),.timeout_o(timeout_budget),
        .flush_o(flush),.keep_o(keep),.tx_data_o(tx_data),.commit_accept_i(commit_accept),.commit_reject_i(commit_reject),
        .tx_accept_i(tx_accept),.tx_retry_i(tx_retry),.rx_accept_i(rx_accept),.rx_retry_i(rx_retry),.rx_data_i(rx_data),
        .active_bank_i(active_bank),.ready_i(ready),.valid_i(valid),.error_i(error),.seq_fault_i(seq_fault),
        .runtime_active_i(runtime_active),.rx_overflow_i(rx_overflow),.pc_i(pc),.second_i(second),.tx_count_i(tx_count),
        .rx_count_i(rx_count),.resident_tag_i(resident_tag),.update_pending_i(update_pending),.timeout_i(timeout_event),
        .tx_clear_o(tx_clear),.line_config_o(line_config),.line_index_o(line_index),.line_config_accept_i(line_config_accept),.line_status_i(line_status),
        .append_o(append),.append_flushed_o(append_flushed),.append_data_o(append_data),
        .tx_hide_o(tx_hide),.tx_show_o(tx_show),.tx_start_i(tx_start),.rx_ready_i(rx_ready)
    );
    pe_programmable_proto #(.DEPTH(DEPTH),.USE_LATCHES(USE_LATCHES),.EXTENDED(EXTENDED),.FIFO_DEPTH(FIFO_DEPTH)) core (
        .clk_i(clk_i),.reset_n_i(reset_n_i),.channel_reset_n_i(local_reset),.execution_enable_i(enable),
        .command_i(load_command),.command_channel_i(ch),.command_bank_i(bank),.operation_i(operation),
        .index_i(index),.data_i(data),.tag_i(tag),.crc_i(crc),
        .load_accept_o(load_accept),.load_reject_o(load_reject),.load_retry_o(load_retry),
        .commit_i(commit),.timeout_i(timeout_budget),.flush_i(flush),.commit_keep_i(keep),
        .host_tx_push_i(tx_push),.host_rx_pop_i(rx_pop),.host_tx_data_i(tx_data),
        .host_tx_accept_o(tx_accept),.host_tx_retry_o(tx_retry),.host_rx_accept_o(rx_accept),.host_rx_retry_o(rx_retry),
        .host_rx_data_o(rx_data),.asynchronous_pins_i(asynchronous_pins_i),.pin_data_o(pin_data_o),.pin_oe_o(pin_oe_o),
        .bank_o(active_bank),.ready_o(ready),.valid_o(valid),.error_o(error),.seq_fault_o(seq_fault),
        .commit_accept_o(commit_accept),.commit_reject_o(commit_reject),.pc_o(pc),.second_o(second),.runtime_active_o(runtime_active),
        .tx_count_o(tx_count),.rx_overflow_o(rx_overflow),.rx_count_o(rx_count),
        .resident_tag_o(resident_tag),.update_pending_o(update_pending),.timeout_o(timeout_event),
        .host_tx_clear_i(tx_clear),.line_config_i(line_config),.line_index_i(line_index),.line_config_accept_o(line_config_accept),.line_status_o(line_status),
        .host_tx_hide_i(tx_hide),.host_tx_show_i(tx_show),.tx_start_o(tx_start),.rx_ready_o(rx_ready)
    );
endmodule
