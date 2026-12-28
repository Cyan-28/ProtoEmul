`timescale 1ns/1ps
// Proof model of pe_program_bank for a read address that never changes. Only the word at
// that address can reach the output, so only that word is kept. bank_slice_fv.sv proves
// that this is exact, for every address and every write.
module pe_program_bank_slice #(
    parameter integer DEPTH = 32,
    parameter integer USE_LATCHES = 1,
    parameter integer AW = (DEPTH > 32) ? 6 : 5
) (
    input  wire        clk_i,
    input  wire        write_enable_i,
    input  wire [AW-1:0] write_addr_i,
    input  wire [15:0] write_data_i,
    input  wire [AW-1:0] read_addr_i,
    output wire [15:0] read_data_o,
    input  wire [AW-1:0] read_addr_2_i,
    output wire [15:0] read_data_2_o
);
    reg [15:0] word;
    generate if (USE_LATCHES != 0) begin : g_latch
        always @* if (!clk_i && write_enable_i && write_addr_i == read_addr_i) word <= write_data_i;
    end else begin : g_dff
        always @(posedge clk_i) if (write_enable_i && write_addr_i == read_addr_i) word <= write_data_i;
    end endgenerate
    assign read_data_o = (read_addr_i < DEPTH) ? word : 16'b0;
    assign read_data_2_o = read_data_o;   // only for a second address equal to the first
endmodule
`ifdef SLICE_AS_BANK
module pe_program_bank #(
    parameter integer DEPTH = 32,
    parameter integer USE_LATCHES = 1,
    parameter integer AW = (DEPTH > 32) ? 6 : 5
) (
    input  wire        clk_i,
    input  wire        write_enable_i,
    input  wire [AW-1:0] write_addr_i,
    input  wire [15:0] write_data_i,
    input  wire [AW-1:0] read_addr_i,
    output wire [15:0] read_data_o,
    input  wire [AW-1:0] read_addr_2_i,
    output wire [15:0] read_data_2_o
);
    pe_program_bank_slice #(.DEPTH(DEPTH), .USE_LATCHES(USE_LATCHES)) slice (.*);
endmodule
`endif
