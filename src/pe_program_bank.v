`timescale 1ns/1ps
// Program words are deliberately not reset. Image validity belongs to the loader.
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
    input  wire [AW-1:0] read_addr_2_i,   // a second, independent read
    output wire [15:0] read_data_2_o
);
    reg [15:0] words [0:DEPTH-1];
`ifdef PE_SIM_FLOP_STORE
    // Same behaviour as g_dff in one process; long simulations run far faster.
    always @(posedge clk_i) if (write_enable_i) words[write_addr_i] <= write_data_i;
`else
    genvar word_index;
    generate
        for (word_index = 0; word_index < DEPTH; word_index = word_index + 1) begin : g_word
            if (USE_LATCHES != 0) begin : g_latch
                // Intentional low-phase transparent latches. The store registers
                // write_enable/address/data on the rising edge before this phase.
                always @* begin
                    if (!clk_i && write_enable_i && write_addr_i == word_index)
                        words[word_index] <= write_data_i;
                end
            end else begin : g_dff
                always @(posedge clk_i) begin
                    if (write_enable_i && write_addr_i == word_index)
                        words[word_index] <= write_data_i;
                end
            end
        end
    endgenerate
`endif

    assign read_data_o = (read_addr_i < DEPTH) ? words[read_addr_i] : 16'b0;
    assign read_data_2_o = (read_addr_2_i < DEPTH) ? words[read_addr_2_i] : 16'b0;
endmodule
