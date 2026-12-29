`timescale 1ns/1ps
// pe_long_queues, 256 bytes each way, with its memory. The names are those of the queues' own pins.
module tb_long_queues (
    input wire clk_i, reset_n_i, counted_i,
    input wire tx_flush_i, tx_push_i, tx_hide_i, tx_show_i, input wire [7:0] tx_data_i,
    output wire tx_start_o, tx_space_o, output wire [8:0] tx_used_o,
    input wire tx_take_i, tx_tentative_i, tx_keep_i, tx_rewind_i,
    output wire tx_ready_o, tx_any_o, tx_packet_o, output wire [7:0] tx_head_o,
    input wire rx_flush_i, rx_put_i, rx_tentative_i, input wire [7:0] rx_data_i,
    input wire rx_keep_i, rx_drop_i, output wire rx_space_o, rx_empty_o,
    input wire rx_take_i, output wire [2:0] rx_ready_o, output wire [7:0] rx_head_o, output wire [8:0] rx_count_o
);
    wire mem_read, mem_write;
    wire [8:0] mem_address;
    wire [7:0] mem_in, mem_out;
    pe_long_queues #(.AW(8)) queues (
        .mem_read_o(mem_read), .mem_write_o(mem_write), .mem_address_o(mem_address), .mem_data_o(mem_in), .mem_data_i(mem_out), .*
    );
    pe_queue_memory #(.AW(9)) memory (
        .clk_i(clk_i), .read_i(mem_read), .write_i(mem_write), .address_i(mem_address), .data_i(mem_in), .data_o(mem_out)
    );
endmodule
