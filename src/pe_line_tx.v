`timescale 1ns/1ps
// Programmable packet line encoder for a two-wire pair.
//
// Bytes go out least significant bit first, optionally followed by a reflected
// CRC, through optional bit stuffing and one of three line codes. Nothing here
// names a protocol: low-speed USB and 10BASE-T are settings of the same ports.
// Configuration must stay stable from packet start until busy_o falls.
module pe_line_tx #(
    parameter integer NCO_WIDTH = 24
) (
    input wire clk_i, input wire reset_n_i,
    input wire enable_i,              // low drops the packet and releases the wires
    // Cells per clock, as a fraction of 2^NCO_WIDTH. For Manchester a cell is
    // half a bit. All ones means one cell every clock, for up to 65536 cells a packet.
    input wire [NCO_WIDTH-1:0] step_i,
    input wire [1:0] code_i,          // 0 NRZ, 1 NRZI (0 toggles), 2 Manchester
    input wire [2:0] stuff_i,         // insert a 0 after this many 1s; 0 disables
    input wire idle_level_i,          // pair level before the first bit
    input wire [3:0] eop_zero_i,      // cells with both wires low
    input wire [3:0] eop_drive_i,     // then cells driven at eop_level_i
    input wire eop_level_i,
    input wire crc_invert_i,          // send the CRC inverted
    input wire [5:0] crc_bits_i,      // appended bits, 0..32
    input wire [3:0] crc_skip_i,      // leading bytes left out of the CRC
    // Byte stream. When a byte is needed and none is valid, end_i finishes the
    // packet with its CRC; without end_i the gap cuts it short and pulses underrun_o.
    // end_i and crc_bits_i need only be settled before the last byte has gone out.
    input wire valid_i, input wire [7:0] data_i, input wire end_i,
    output wire ready_o,
    output reg busy_o, output reg underrun_o,
    output reg pos_o, output reg neg_o, output reg oe_o,
    // The CRC register is outside, shared with the decoder: load crc_init, or shift once
    // and add the polynomial if crc_feed_o. crc_bit_i is its lowest bit, read only while a packet goes out.
    input wire crc_bit_i,
    output wire crc_load_o, output wire crc_step_o, output wire crc_feed_o
`ifdef FORMAL
    , output wire [37:0] state_o      // for formal/line_tx_fv.sv to look at
`endif
);
    localparam [1:0] S_IDLE=0, S_DATA=1, S_CRC=2, S_EOP=3;
    localparam [1:0] MANCHESTER=2;
    // A small head start, 1/256 of a cell, covers what the all-ones rate loses each clock.
    localparam [NCO_WIDTH-1:0] HEAD_START = 1 << (NCO_WIDTH-8);
    reg [1:0] state_q;
    reg [NCO_WIDTH-1:0] phase_q;
    reg tick_q, second_half_q, level_q;
    reg [7:0] shift_q;
    reg [3:0] left_q;                 // bits still held in shift_q
    reg [2:0] ones_q;
    reg [3:0] skip_q, zero_q, drive_q;
    reg [5:0] crc_left_q;

    wire [NCO_WIDTH:0] phase_next = {1'b0, phase_q} + {1'b0, step_i};
    wire manchester = (code_i == MANCHESTER);
    // One decision per bit; Manchester spends its second cell on the inverse.
    wire bit_slot = tick_q && !(manchester && second_half_q);
    wire stuff_now = (stuff_i != 0) && (ones_q == stuff_i);
    wire need_byte = (state_q == S_DATA) && (left_q == 0);
    wire starting = (state_q == S_IDLE) && !busy_o && valid_i;
    assign ready_o = enable_i && (starting || (bit_slot && need_byte && !stuff_now));

    wire take = need_byte && valid_i;
    wire data_bit = (left_q != 0) ? shift_q[0] : data_i[0];
    wire have_data = (state_q == S_DATA) && ((left_q != 0) || take);
    wire data_done = need_byte && !valid_i && end_i;
    wire crc_bit_now = (data_done && crc_bits_i != 0) || (state_q == S_CRC && crc_left_q != 0);
    wire next_bit = stuff_now ? 1'b0 : (have_data ? data_bit : (crc_bit_i ^ crc_invert_i));
    wire send_bit = stuff_now || have_data || crc_bit_now;
    // A byte loaded on this edge counts against the skip total on this edge.
    wire crc_skip_now = (skip_q != 0);
    wire next_level = (code_i == 1) ? (next_bit ? level_q : !level_q) :
                      (manchester ? !next_bit : next_bit);
    wire sending = enable_i && state_q != S_IDLE && bit_slot && state_q != S_EOP && send_bit;
    assign crc_load_o = enable_i && starting;
    assign crc_step_o = sending && !stuff_now && !(have_data && crc_skip_now);
    assign crc_feed_o = have_data && (crc_bit_i ^ data_bit);

    always @(posedge clk_i or negedge reset_n_i) begin
        if (!reset_n_i) begin
            state_q <= S_IDLE; phase_q <= 0; tick_q <= 0; second_half_q <= 0;
            level_q <= 0; shift_q <= 0; left_q <= 0; ones_q <= 0;
            skip_q <= 0; zero_q <= 0; drive_q <= 0; crc_left_q <= 0;
            busy_o <= 0; underrun_o <= 0; pos_o <= 0; neg_o <= 0; oe_o <= 0;
        end else if (!enable_i) begin
            state_q <= S_IDLE; busy_o <= 0; underrun_o <= 0; pos_o <= 0; neg_o <= 0; oe_o <= 0;
        end else if (state_q == S_IDLE) begin
            underrun_o <= 0;
            busy_o <= 0; oe_o <= 0; tick_q <= 0; phase_q <= HEAD_START; second_half_q <= 0;
            if (starting) begin
                state_q <= S_DATA; busy_o <= 1; tick_q <= 1;
                level_q <= idle_level_i; ones_q <= 0;
                shift_q <= data_i; left_q <= 8;
                skip_q <= crc_skip_i;
                zero_q <= eop_zero_i; drive_q <= eop_drive_i;
            end
        end else begin
            {tick_q, phase_q} <= phase_next; underrun_o <= 0;
            if (tick_q && manchester && second_half_q) begin
                second_half_q <= 0;
                level_q <= !level_q; pos_o <= !level_q; neg_o <= level_q;
            end else if (bit_slot && state_q != S_EOP && send_bit) begin
                level_q <= next_level; pos_o <= next_level; neg_o <= !next_level;
                oe_o <= 1; second_half_q <= manchester;
                ones_q <= next_bit ? ones_q + 1'b1 : 3'd0;
                if (stuff_i == 0) ones_q <= 0;
                if (!stuff_now && have_data) begin
                    if (left_q != 0) begin
                        shift_q <= {1'b0, shift_q[7:1]}; left_q <= left_q - 1'b1;
                    end else begin
                        shift_q <= {1'b0, data_i[7:1]}; left_q <= 7;
                    end
                    if (left_q == 1 && crc_skip_now) skip_q <= skip_q - 1'b1;
                end else if (!stuff_now) begin
                    state_q <= S_CRC;
                    crc_left_q <= (data_done ? crc_bits_i : crc_left_q) - 1'b1;
                end
            end else if (tick_q) begin
                // No bit left to send, including any trailing stuffed bit.
                if (need_byte && !end_i) underrun_o <= 1;
                state_q <= S_EOP; second_half_q <= 0;
                if (zero_q != 0) begin
                    zero_q <= zero_q - 1'b1; pos_o <= 0; neg_o <= 0;
                end else if (drive_q != 0) begin
                    drive_q <= drive_q - 1'b1; pos_o <= eop_level_i; neg_o <= !eop_level_i;
                end else begin
                    state_q <= S_IDLE; oe_o <= 0; pos_o <= 0; neg_o <= 0;
                end
            end
        end
    end
`ifdef FORMAL
    assign state_o = {zero_q, drive_q, crc_left_q, skip_q, ones_q, left_q, shift_q, level_q, second_half_q, tick_q && state_q != S_IDLE, state_q};
`endif
endmodule
