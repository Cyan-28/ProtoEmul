`timescale 1ns/1ps
// Programmable packet line decoder for a two-wire pair, NRZ and NRZI.
//
// Inputs must already be synchronized. A phase accumulator re-centres on every
// transition, so the sender's clock may differ from ours. Manchester reception
// needs a different sampling rule and is not implemented here.
module pe_line_rx #(
    parameter integer NCO_WIDTH = 24
) (
    input wire clk_i, input wire reset_n_i,
    input wire enable_i,              // low discards any packet in progress
    input wire pos_i, input wire neg_i,
    input wire [NCO_WIDTH-1:0] step_i,
    input wire nrzi_i,
    input wire [2:0] stuff_i,         // drop the 0 after this many 1s; 0 disables
    input wire [7:0] sync_i,          // last eight bits before data, first bit in bit 0
    input wire [31:0] crc_poly_i, input wire [31:0] crc_residue_i,
    input wire [31:0] crc_init_i,     // ones in the CRC's own width
    input wire [3:0] crc_skip_i,
    output reg valid_o, output reg [7:0] data_o,
    output reg active_o,
    // One pulse per packet. ok_o covers the CRC, stuffing (also after the last bit) and whole bytes.
    output reg done_o, output reg ok_o,
    output wire low_sample_o          // one pulse per cell while both wires are low
);
    reg last_level_q, bit_level_q, stuff_error_q;
    reg [NCO_WIDTH-1:0] phase_q;
    reg [7:0] shift_q;
    reg [2:0] count_q, ones_q;
    reg [3:0] skip_q, seen_q;         // seen_q: line bits since the last restart, up to 8
    reg [31:0] crc_q;
    wire both_low = !pos_i && !neg_i;
    // Ignore the wires while they agree: that is an end marker or edge skew.
    wire level = (pos_i ^ neg_i) ? pos_i : last_level_q;
    wire moved = level != last_level_q;
    wire [NCO_WIDTH:0] phase_next = {1'b0, phase_q} + {1'b0, step_i};
    wire sample = phase_next[NCO_WIDTH] && !moved;
    assign low_sample_o = sample && both_low;
    wire value = nrzi_i ? (level == bit_level_q) : level;
    wire [7:0] shifted = {value, shift_q[7:1]};
    wire drop = (stuff_i != 0) && (ones_q == stuff_i);

    always @(posedge clk_i or negedge reset_n_i) begin
        if (!reset_n_i) begin
            last_level_q <= 0; bit_level_q <= 0; stuff_error_q <= 0; phase_q <= 0;
            shift_q <= 0; count_q <= 0; ones_q <= 0; skip_q <= 0; crc_q <= 0; seen_q <= 0;
            valid_o <= 0; data_o <= 0; active_o <= 0; done_o <= 0; ok_o <= 0;
        end else begin
            valid_o <= 0; done_o <= 0;
            last_level_q <= level;
            // A transition is a cell boundary, so the next sample is half a cell on.
            phase_q <= moved ? {1'b1, {(NCO_WIDTH-1){1'b0}}} : phase_next[NCO_WIDTH-1:0];
            if (!enable_i) begin
                active_o <= 0; seen_q <= 0;
            end else if (sample && both_low) begin
                if (active_o) begin
                    done_o <= 1;
                    ok_o <= !stuff_error_q && !drop && count_q == 0 && crc_q == crc_residue_i;
                end
                active_o <= 0; seen_q <= 0;
            end else if (sample) begin
                bit_level_q <= level;
                if (!active_o) begin
                    shift_q <= shifted;
                    if (seen_q != 8) seen_q <= seen_q + 1'b1;
                    // Eight real bits are needed, or stale state could look like a sync.
                    if (shifted == sync_i && seen_q >= 7) begin
                        active_o <= 1; count_q <= 0; stuff_error_q <= 0;
                        ones_q <= {2'b0, value}; skip_q <= crc_skip_i; crc_q <= crc_init_i;
                    end
                end else begin
                    ones_q <= value ? ones_q + 1'b1 : 3'd0;
                    if (stuff_i == 0) ones_q <= 0;
                    if (drop) begin
                        ones_q <= 0;
                        if (value) stuff_error_q <= 1;
                    end else begin
                        shift_q <= shifted; count_q <= count_q + 1'b1;
                        if (skip_q == 0)
                            crc_q <= {1'b0, crc_q[31:1]} ^ ((crc_q[0] ^ value) ? crc_poly_i : 32'b0);
                        if (count_q == 7) begin
                            valid_o <= 1; data_o <= shifted;
                            if (skip_q != 0) skip_q <= skip_q - 1'b1;
                        end
                    end
                end
            end
        end
    end
endmodule
