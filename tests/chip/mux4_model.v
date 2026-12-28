`timescale 1ns/1ps
// The library's four-way selector, from its published function. For simulation only.
module sg13cmos5l_mux4_1 (output wire X, input wire A0, A1, A2, A3, S0, S1);
    assign X = S1 ? (S0 ? A3 : A2) : (S0 ? A1 : A0);
endmodule
