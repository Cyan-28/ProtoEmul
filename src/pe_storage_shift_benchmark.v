`timescale 1ns/1ps
// Cell-area benchmark, not a Tiny Tapeout pad wrapper or complete channel.
// Keep every port unconstrained for measurement; see docs/gpt-benchmark-handoff.md.
module pe_storage_shift_benchmark #(
    parameter integer DEPTH = 32,
    parameter integer USE_LATCHES = 1
) (
    input wire clk_i, input wire reset_n_i,
    input wire write_valid_i, input wire write_channel_i,
    input wire [4:0] write_addr_i, input wire [15:0] write_data_i,
    output wire write_accept_o, output wire write_reject_o,
    output wire write_pending_o, output wire pending_channel_o,
    input wire [1:0] staging_locked_i, input wire [1:0] promote_i,
    output wire [1:0] promote_accept_o, output wire [1:0] active_bank_o,
    input wire [4:0] fetch_addr_0_i, input wire [4:0] fetch_addr_1_i,
    output wire [15:0] fetch_data_0_o, output wire [15:0] fetch_data_1_o,
    input wire [1:0] shift_width_i, input wire shift_lsb_first_i,
    input wire shift_tx_load_i, input wire [31:0] shift_tx_data_i,
    input wire shift_tx_advance_i, input wire shift_rx_clear_i,
    input wire shift_rx_sample_i, input wire shift_serial_i,
    output wire shift_serial_o,
    output wire [31:0] shift_tx_data_o, output wire [31:0] shift_rx_data_o
);
    pe_program_store #(.DEPTH(DEPTH), .USE_LATCHES(USE_LATCHES)) store (
        .clk_i(clk_i), .reset_n_i(reset_n_i),
        .write_valid_i(write_valid_i), .write_channel_i(write_channel_i),
        .write_addr_i(write_addr_i), .write_data_i(write_data_i),
        .write_accept_o(write_accept_o), .write_reject_o(write_reject_o),
        .write_pending_o(write_pending_o), .pending_channel_o(pending_channel_o),
        .staging_locked_i(staging_locked_i), .promote_i(promote_i),
        .promote_accept_o(promote_accept_o), .active_bank_o(active_bank_o),
        .fetch_addr_0_i(fetch_addr_0_i), .fetch_addr_1_i(fetch_addr_1_i),
        .fetch_data_0_o(fetch_data_0_o), .fetch_data_1_o(fetch_data_1_o)
    );
    pe_shift shift (
        .clk_i(clk_i), .reset_n_i(reset_n_i),
        .width_i(shift_width_i), .lsb_first_i(shift_lsb_first_i),
        .tx_load_i(shift_tx_load_i), .tx_data_i(shift_tx_data_i),
        .tx_advance_i(shift_tx_advance_i), .rx_clear_i(shift_rx_clear_i),
        .rx_sample_i(shift_rx_sample_i), .serial_i(shift_serial_i),
        .serial_o(shift_serial_o), .tx_data_o(shift_tx_data_o),
        .rx_data_o(shift_rx_data_o)
    );
endmodule
