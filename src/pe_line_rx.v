`timescale 1ns/1ps
// Programmable packet line decoder for a two-wire pair: NRZ, NRZI and Manchester.
//
// Inputs must already be synchronized. A phase accumulator re-centres on every
// transition, so the sender's clock may differ from ours. Manchester bits come from
// pe_manchester_rx instead; the sync, CRC and byte logic is the same for all three.
module pe_line_rx #(
    parameter integer NCO_WIDTH = 24
) (
    input wire clk_i, input wire reset_n_i,
    input wire enable_i,              // low discards any packet in progress
    input wire pos_i, input wire neg_i,
    input wire [NCO_WIDTH-1:0] step_i,
    input wire nrzi_i,
    input wire manchester_i, input wire bit_valid_i, input wire bit_value_i, input wire bit_lost_i,
    input wire [2:0] stuff_i,         // drop the 0 after this many 1s; 0 disables
    input wire [7:0] sync_i,          // last eight bits before data, first bit in bit 0
    input wire [31:0] crc_residue_i,
    input wire [3:0] crc_skip_i,
    output reg valid_o, output wire [7:0] data_o,  // data_o holds the byte while valid_o
    output reg active_o,
    // One pulse per packet. ok_o covers the CRC, stuffing (also after the last bit) and whole bytes.
    output reg done_o, output reg ok_o,
    output wire low_sample_o,         // one pulse per cell while both wires are low
    // The CRC register, as in pe_line_tx. crc_i is read only inside a packet.
    input wire [31:0] crc_i,
    output wire crc_load_o, output wire crc_step_o, output wire crc_feed_o
`ifdef FORMAL
    , output wire [18:0] state_o      // for formal/line_rx_fv.sv to look at
`endif
);
    reg last_level_q, bit_level_q, stuff_error_q;
    reg [NCO_WIDTH-1:0] phase_q;
    reg [7:0] shift_q;
    reg [2:0] count_q, ones_q;
    reg [3:0] skip_q, seen_q;         // seen_q: line bits since the last restart, up to 8
    wire both_low = !pos_i && !neg_i;
    // Ignore the wires while they agree: that is an end marker or edge skew.
    wire level = (pos_i ^ neg_i) ? pos_i : last_level_q;
    wire moved = level != last_level_q;
    wire [NCO_WIDTH:0] phase_next = {1'b0, phase_q} + {1'b0, step_i};
    wire sample = phase_next[NCO_WIDTH] && !moved;
    assign low_sample_o = sample && both_low;
    // A transition is a cell boundary, so the next sample is half a cell on. The transition was
    // up to a clock before it was seen: half a clock on average, and a quarter more keeps
    // the sum clear of a whole number of clocks at 5 clocks a cell.
    wire [NCO_WIDTH-1:0] after_edge = {1'b1, {(NCO_WIDTH-1){1'b0}}} + {1'b0, step_i[NCO_WIDTH-1:1]} + {2'b0, step_i[NCO_WIDTH-1:2]};
    wire value = manchester_i ? bit_value_i : nrzi_i ? (level == bit_level_q) : level;
    wire take = manchester_i ? bit_valid_i : sample && !both_low;
    wire stop = manchester_i ? bit_lost_i : sample && both_low;
    // The level that ends a Manchester packet can look like one bit more, so the check at
    // the last whole byte is remembered for one bit.
    reg whole_ok_q;
    wire crc_ok = crc_i == crc_residue_i;
    wire [7:0] shifted = {value, shift_q[7:1]};
    wire drop = (stuff_i != 0) && (ones_q == stuff_i);
    wire bit_in = enable_i && !stop && take;
    // Eight real bits are needed, or stale state could look like a sync.
    wire found = shifted == sync_i && seen_q >= 7;
    assign data_o = shift_q;
    assign crc_load_o = bit_in && !active_o && found;
    assign crc_step_o = bit_in && active_o && !drop && skip_q == 0;
    assign crc_feed_o = crc_i[0] ^ value;

    always @(posedge clk_i or negedge reset_n_i) begin
        if (!reset_n_i) begin
            last_level_q <= 0; bit_level_q <= 0; stuff_error_q <= 0; phase_q <= 0;
            shift_q <= 0; count_q <= 0; ones_q <= 0; skip_q <= 0; seen_q <= 0; whole_ok_q <= 0;
            valid_o <= 0; active_o <= 0; done_o <= 0; ok_o <= 0;
        end else begin
            valid_o <= 0; done_o <= 0;
            last_level_q <= level;
            phase_q <= moved ? after_edge : phase_next[NCO_WIDTH-1:0];
            if (!enable_i) begin
                active_o <= 0; seen_q <= 0;
            end else if (stop) begin
                // Manchester silence also counts as a bad, empty packet. A program woken by noise,
                // a link pulse or a stuck wire is then never left waiting for a byte.
                if (active_o || manchester_i) begin
                    done_o <= 1;
                    ok_o <= active_o && !stuff_error_q && !drop && ((count_q == 0 && crc_ok) || (manchester_i && count_q == 1 && whole_ok_q));
                end
                active_o <= 0; seen_q <= 0;
            end else if (take) begin
                bit_level_q <= level;
                if (!active_o) begin
                    shift_q <= shifted;
                    if (seen_q != 8) seen_q <= seen_q + 1'b1;
                    if (found) begin
                        active_o <= 1; count_q <= 0; stuff_error_q <= 0;
                        ones_q <= {2'b0, value}; skip_q <= crc_skip_i;
                    end
                end else begin
                    ones_q <= value ? ones_q + 1'b1 : 3'd0;
                    if (stuff_i == 0) ones_q <= 0;
                    if (drop) begin
                        ones_q <= 0;
                        if (value) stuff_error_q <= 1;
                    end else begin
                        shift_q <= shifted; count_q <= count_q + 1'b1; whole_ok_q <= count_q == 0 && crc_ok;
                        if (count_q == 7) begin
                            valid_o <= 1;
                            if (skip_q != 0) skip_q <= skip_q - 1'b1;
                        end
                    end
                end
            end
        end
    end
`ifdef FORMAL
    assign state_o = {last_level_q, bit_level_q, whole_ok_q, stuff_error_q, seen_q, skip_q, ones_q, count_q, sample};
`endif
endmodule
