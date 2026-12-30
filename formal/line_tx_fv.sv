`timescale 1ns/1ps
// The packet encoder, for any settings and any bytes. A decoder written from the line codes' definitions reads
// the wires, one cell at a time, and drops the stuffed bits. What is left must be the bytes that went in, lowest bit
// first, and then a CRC worked out the other way round. The settings are free but fixed.
module line_tx_fv (input wire clk_i, input wire reset_n_i, enable_i, valid_i, end_i, input wire [7:0] data_i, input wire [5:0] crc_bits_i);
    (* anyconst *) wire [23:0] step;
    (* anyconst *) wire [1:0] code;
    (* anyconst *) wire [2:0] stuff;
    (* anyconst *) wire idle_level, eop_level, invert;
    (* anyconst *) wire [3:0] eop_zero, eop_drive, crc_skip;
    reg [5:0] crc_bits;                 // chosen packet by packet: what the encoder saw when the bytes ran out
    (* anyconst *) wire [31:0] poly, init;
    wire ready, busy, underrun, pos, neg, oe, crc_load, crc_step, crc_feed;
    wire [37:0] state;
    reg [31:0] crc;                     // as in pe_line_unit
    pe_line_tx tx (.clk_i(clk_i), .reset_n_i(reset_n_i), .enable_i(enable_i), .step_i(step), .code_i(code), .stuff_i(stuff),
        .idle_level_i(idle_level), .eop_zero_i(eop_zero), .eop_drive_i(eop_drive), .eop_level_i(eop_level),
        .crc_invert_i(invert), .crc_bits_i(crc_bits_i), .crc_skip_i(crc_skip), .valid_i(valid_i), .data_i(data_i), .end_i(end_i),
        .ready_o(ready), .busy_o(busy), .underrun_o(underrun), .pos_o(pos), .neg_o(neg), .oe_o(oe),
        .crc_bit_i(crc[0]), .crc_load_o(crc_load), .crc_step_o(crc_step), .crc_feed_o(crc_feed), .state_o(state));
    always @(posedge clk_i)
        if (!reset_n_i) crc <= 0;
        else if (crc_load) crc <= init;
        else if (crc_step) crc <= {1'b0, crc[31:1]} ^ (crc_feed ? poly : 32'b0);

    localparam [1:0] IDLE = 0, DATA = 1, CRC = 2, EOP = 3;
    wire [1:0] now;
    wire tick, half, level;
    wire [7:0] shift;
    wire [3:0] left, skip, drive, zero;
    wire [2:0] ones;
    wire [5:0] crc_left;
    assign {zero, drive, crc_left, skip, ones, left, shift, level, half, tick, now} = state;

    reg started = 0;
    always @(posedge clk_i) started <= 1;
    always @* begin
        assume (reset_n_i == started);
        assume (crc_bits_i <= 32 && code != 3);
    end
    function [31:0] flip(input [31:0] x);
        integer n;
        for (n = 0; n < 32; n = n + 1) flip[n] = x[31 - n];
    endfunction

    // The wires show a new cell in the clock after a tick.
    reg cell_q;
    reg [1:0] was;
    always @(posedge clk_i) if (now == DATA) crc_bits <= crc_bits_i;
    always @(posedge clk_i) begin cell_q <= reset_n_i && enable_i && tick; was <= now; end
    wire sending = cell_q && oe && now != EOP;     // a cell of data or CRC, not of the end marker

    // The decoder. d_ is what it knew before this cell and n_ after it.
    reg d_level, d_half, d_first;                  // the last level; a Manchester bit is half sent, and its first half
    reg [6:0] d_ones;                              // the last seven bits, newest at the bottom
    reg [7:0] d_byte;                              // the byte that went in last
    reg [3:0] d_count;                             // its bits seen so far
    reg [5:0] d_tail;                              // bits seen of the CRC
    reg [3:0] d_skip;                              // bytes still left out of the CRC
    reg [31:0] mirror;                             // the CRC, highest power at the top
    wire whole = code != 2 || !d_half;               // a Manchester bit is read from its first half; the second is checked
    wire value = code == 1 ? pos == d_level : pos ^ (code == 2);
    wire [6:0] mask = ~(7'h7f << stuff);
    wire owed = stuff != 0 && (d_ones & mask) == mask;             // a stuffed 0 must come next
    wire real_bit = sending && whole && !owed;
    wire data_bit = real_bit && d_count != 8;
    wire n_level = sending ? pos : d_level;
    wire n_half = sending && code == 2 ? !d_half : d_half;
    wire [6:0] n_ones = sending && whole ? (value ? {d_ones[5:0], 1'b1} : 7'd0) : d_ones;
    wire [3:0] n_count = d_count + data_bit;
    wire [5:0] n_tail = d_tail + (real_bit && !data_bit);
    wire [3:0] n_skip = d_skip - (data_bit && n_count == 8 && d_skip != 0);
    wire [31:0] n_mirror = data_bit && d_skip == 0 ? {mirror[30:0], 1'b0} ^ ((mirror[31] ^ value) ? flip(poly) : 32'b0) :
                           real_bit && !data_bit ? {mirror[30:0], 1'b0} : mirror;
    wire accept = valid_i && ready;
    always @(posedge clk_i) begin
        d_level <= n_level; d_half <= n_half; d_ones <= n_ones; d_count <= n_count; d_tail <= n_tail; d_skip <= n_skip; mirror <= n_mirror;
        if (sending) d_first <= pos;
        if (accept) begin d_byte <= data_i; d_count <= 0; end
        if (accept && now == IDLE) begin d_level <= idle_level; d_half <= 0; d_ones <= 0; d_tail <= 0; d_skip <= crc_skip; mirror <= flip(init); end
        if (!reset_n_i) begin d_count <= 8; d_half <= 0; d_ones <= 0; d_tail <= 0; end
    end
    wire [2:0] place = d_count[2:0];
    wire over = cell_q && (now == EOP || now == IDLE);             // a cell of the end marker, or the release after it
    reg [5:0] d_end;                               // cells of the end marker so far
    wire [5:0] n_end = d_end + over;
    wire [5:0] marker = eop_zero + eop_drive;
    always @(posedge clk_i) d_end <= !reset_n_i || now == DATA || now == CRC ? 6'd0 : n_end;
    always @* if (started) begin
        // What may be on the wires.
        if (!oe) assert (!pos && !neg);
        if (oe && now != EOP) assert (pos != neg);
        if (sending && d_half) assert (pos != d_first);
        // What it must say.
        if (sending && whole && owed) assert (!value);
        if (data_bit) assert (value == d_byte[place]);
        if (real_bit && !data_bit) assert (value == mirror[31] ^ invert);
        // The end marker comes when all has been said, and no sooner.
        if (over && was != EOP) begin
            assert (n_count == 8 && !n_half && !(stuff != 0 && (n_ones & mask) == mask));
            assert (n_tail == crc_bits || (underrun && n_tail == 0));
        end
        // The marker: so many cells with both wires low, so many at the chosen level, then both let go.
        if (over) assert (oe == (n_end <= marker) && n_end <= marker + 1);
        if (over && oe) assert (n_end <= eop_zero ? !pos && !neg : pos == eop_level && neg != eop_level);
        if (now == IDLE) assert (!oe);
        if (accept && now != IDLE) assert (n_count == 8 && n_tail == 0);
        assert (n_tail <= crc_bits);
    end
    // How the encoder's own registers stand for that history.
    always @* if (started) begin
        if (now == IDLE) assert (!sending);
        if (now == EOP) assert (!half && oe && n_end != 0 && n_end <= marker && drive <= eop_drive && zero + drive + n_end == marker && zero == (n_end < eop_zero ? eop_zero - n_end : 0));
        if (now == DATA || now == CRC) assert (zero == eop_zero && drive == eop_drive);
        if (cell_q && now == IDLE) assert (was != IDLE);
        if (over && now == EOP) assert (was != IDLE);
        if ((now == DATA || now == CRC) && oe) assert (was != EOP);
        if (now == DATA || now == CRC) begin
            assert (busy && n_half == half && n_level == level && n_skip == skip);
            assert (crc == flip(n_mirror));
            assert (stuff == 0 ? ones == 0 : ones <= stuff);
            if (stuff != 0) begin
                assert ((n_ones & mask) == (mask & ~(7'h7f << ones)));
            end
            if (code != 2) assert (!half);
            if (half) assert (n_half && oe && (sending ? pos == level : d_first == level));
        end
        if (now == DATA) begin
            assert (n_count + left == 8 && left <= 8 && n_tail == 0);
            assert ((shift & ~(8'hff << left)) == (d_byte >> n_count));
        end
        if (now == DATA) assert (left == 8 ? !oe && tick && ones == 0 : oe);   // the first tick comes at once
        if (now == CRC) assert (oe && n_count == 8 && left == 0 && n_tail + crc_left == crc_bits && n_tail != 0);
        if (sending) assert (was == DATA || was == CRC);
        if (cell_q && (now == DATA || now == CRC)) assert (oe);          // a tick always sends something
    end
    always @* if (started) begin
        cover (now == EOP && was == CRC && cell_q && crc_bits == 5 && stuff == 6 && code == 1 && d_skip == 0 && step[23:20] == 4'hf);
        cover (now == EOP && was == CRC && cell_q && crc_bits == 3 && code == 2 && mirror != 0 && step[23:20] == 4'hf);
        cover (sending && whole && owed && stuff == 6 && now == CRC);
    end
endmodule
