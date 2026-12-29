`timescale 1ns/1ps
// A check over single bits, for programs that take a line apart themselves.
//
// CHECKBIT hands over a bit. If it only follows the stuffing rule, "a bit of the other level after so
// many equal ones", it is dropped. Any other bit goes into a CRC of up to 16 bits, lowest bit first out.
// The polynomial, its starting value, the residue and the run length are the line engine's settings.
module pe_bit_check (
    input wire clk_i, input wire reset_n_i,
    input wire new_i, input wire take_i, input wire bit_i,
    input wire [15:0] poly_i, init_i, residue_i, input wire [2:0] stuff_i,
    output wire drop_o,               // this bit is a stuffed one; combinational
    output reg stuffed_o,             // the last bit taken was
    output wire good_o,               // the CRC is right and no run was too long
    output wire [15:0] crc_o
`ifdef FORMAL
    , output wire [4:0] state_o       // for formal/bit_check_fv.sv to look at
`endif
);
    reg [15:0] crc_q;
    reg [2:0] run_q;
    reg last_q, broken_q;
    wire full = stuff_i != 0 && run_q == stuff_i;
    assign drop_o = full && bit_i != last_q;
    assign good_o = crc_q == residue_i && !broken_q;
    assign crc_o = crc_q;
    always @(posedge clk_i or negedge reset_n_i) begin
        if (!reset_n_i) begin crc_q <= 0; run_q <= 0; last_q <= 0; broken_q <= 0; stuffed_o <= 0; end
        else if (new_i) begin crc_q <= init_i; run_q <= 0; broken_q <= 0; stuffed_o <= 0; end
        else if (take_i) begin
            last_q <= bit_i;
            stuffed_o <= drop_o;
            // Seven is the longest run that can be asked for, so there the count can stop.
            if (run_q == 0 || bit_i != last_q) run_q <= 1;
            else if (!full && run_q != 7) run_q <= run_q + 1'b1;
            if (full && !drop_o) broken_q <= 1;
            if (!drop_o) crc_q <= {1'b0, crc_q[15:1]} ^ ((crc_q[0] ^ bit_i) ? poly_i : 16'b0);
        end
    end
`ifdef FORMAL
    assign state_o = {broken_q, last_q, run_q};
`endif
endmodule
