`timescale 1ns/1ps
// The four-way selector cells used in the layout read the same word as the plain description
// of a program bank, for every address and all contents. The cell is modelled below from the
// library's own function, (A0 !S0 !S1) (A1 S0 !S1) (A2 !S0 S1) (A3 S0 S1).
module sg13cmos5l_mux4_1 (output wire X, input wire A0, A1, A2, A3, S0, S1);
    assign X = S1 ? (S0 ? A3 : A2) : (S0 ? A1 : A0);
endmodule
module wide_select_fv #(parameter integer WORDS = 56) (input wire [1023:0] words, input wire [5:0] addr);
    wire [15:0] data;
    // The bank gives 0 for the places past its last word.
    wire [1023:0] held = words & (WORDS == 64 ? ~1024'b0 : (1024'b1 << 16*WORDS) - 1);
    pe_word_select #(.WORDS(WORDS)) dut (.words_i(held), .addr_i(addr), .data_o(data));
    wire [15:0] plain = (addr >= WORDS) ? 16'b0 : words[16*addr +: 16];
    always @* same_word: assert (data == plain);
endmodule
