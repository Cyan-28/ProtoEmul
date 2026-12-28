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

    // Two reads of every word are most of this chip's wiring, and general gates need far more of
    // it than the library's four-way selectors. The layout asks for those with PE_WIDE_SELECT;
    // formal/wide_select.sby proves that they read the same words.
`ifdef PE_WIDE_SELECT
    wire [16*48-1:0] all_words;
    genvar flat_index;
    generate for (flat_index = 0; flat_index < 48; flat_index = flat_index + 1) begin : g_flat
        assign all_words[16*flat_index +: 16] = words[flat_index];
    end endgenerate
    pe_word_select_48 select_1 (.words_i(all_words), .addr_i(read_addr_i), .data_o(read_data_o));
    pe_word_select_48 select_2 (.words_i(all_words), .addr_i(read_addr_2_i), .data_o(read_data_2_o));
`else
    assign read_data_o = (read_addr_i < DEPTH) ? words[read_addr_i] : 16'b0;
    assign read_data_2_o = (read_addr_2_i < DEPTH) ? words[read_addr_2_i] : 16'b0;
`endif
endmodule

`ifdef PE_WIDE_SELECT
// One of 48 words, or zero past the end, from four-way selector cells. DEPTH must be 48.
module pe_word_select_48 (
    input wire [16*48-1:0] words_i, input wire [5:0] addr_i, output wire [15:0] data_o
);
    genvar data_bit, group;
    generate for (data_bit = 0; data_bit < 16; data_bit = data_bit + 1) begin : g_bit
        wire [11:0] of_4;
        wire [2:0] of_16;
        for (group = 0; group < 12; group = group + 1) begin : g_4
            sg13cmos5l_mux4_1 pick (.X(of_4[group]), .S0(addr_i[0]), .S1(addr_i[1]),
                .A0(words_i[64*group + data_bit]), .A1(words_i[64*group + 16 + data_bit]),
                .A2(words_i[64*group + 32 + data_bit]), .A3(words_i[64*group + 48 + data_bit]));
        end
        for (group = 0; group < 3; group = group + 1) begin : g_16
            sg13cmos5l_mux4_1 pick (.X(of_16[group]), .S0(addr_i[2]), .S1(addr_i[3]),
                .A0(of_4[4*group]), .A1(of_4[4*group + 1]), .A2(of_4[4*group + 2]), .A3(of_4[4*group + 3]));
        end
        sg13cmos5l_mux4_1 pick (.X(data_o[data_bit]), .S0(addr_i[4]), .S1(addr_i[5]),
            .A0(of_16[0]), .A1(of_16[1]), .A2(of_16[2]), .A3(1'b0));
    end endgenerate
endmodule
`endif
