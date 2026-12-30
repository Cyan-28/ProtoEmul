`timescale 1ns/1ps
// The handshake between a program and the packet engine, with the real encoder and decoder behind it. Everything is free:
// settings, wires, when the program asks and for what, and the channel stopping at any moment.
//   Sending: the encoder gets each byte once, in order and unchanged; one packet's bytes never join another's; and after
//   a gap nothing more of that packet goes out.
//   Receiving: a packet reported good was read complete, in order and unchanged.
module line_unit_fv (input wire clk_i, input wire reset_n_i,
    input wire config_write_i, input wire [3:0] config_index_i, input wire [15:0] config_data_i,
    input wire channel_live_i, channel_init_i, put_i, end_i, end_crc_i, next_i, get_i, input wire [7:0] put_data_i,
    input wire [3:0] levels_i, pins_i);
    wire config_accept, enabled, counted, link, long_low, put_ready, end_ready, next_ready, get_ready, get_byte, get_end;
    wire good, underrun, busy, pos, neg, oe;
    wire [31:0] match;
    wire [15:0] check_poly, check_init, check_residue;
    wire [2:0] check_stuff;
    wire [7:0] get_data;
    wire [32:0] state;
    pe_line_unit unit (.clk_i(clk_i), .reset_n_i(reset_n_i), .config_write_i(config_write_i), .config_index_i(config_index_i),
        .config_data_i(config_data_i), .config_accept_o(config_accept), .enabled_o(enabled), .counted_o(counted), .link_o(link),
        .long_low_o(long_low), .match_o(match), .check_poly_o(check_poly), .check_init_o(check_init),
        .check_residue_o(check_residue), .check_stuff_o(check_stuff), .channel_live_i(channel_live_i), .channel_init_i(channel_init_i),
        .put_i(put_i), .put_data_i(put_data_i), .put_ready_o(put_ready), .end_i(end_i), .end_crc_i(end_crc_i), .end_ready_o(end_ready),
        .next_i(next_i), .next_ready_o(next_ready), .get_i(get_i), .get_ready_o(get_ready), .get_byte_o(get_byte), .get_data_o(get_data),
        .get_end_o(get_end), .good_o(good), .underrun_o(underrun), .busy_o(busy), .levels_i(levels_i), .pins_i(pins_i),
        .pos_o(pos), .neg_o(neg), .oe_o(oe), .state_o(state));
    wire [1:0] tx_state;
    wire late, ended, right, run, take, tx_busy, gap_now, held, ending, ending_crc, spoiled, rx_valid, rx_done, rx_ok, rx_active;
    wire [7:0] take_data, rx_data;
    assign {late, ended, right, tx_state, run, take, take_data, tx_busy, gap_now, held, ending, ending_crc, spoiled, rx_valid, rx_data, rx_done, rx_ok, rx_active} = state;

    reg started = 0;
    always @(posedge clk_i) started <= 1;
    always @* begin
        assume (reset_n_i == started);
        assume (put_i + end_i + next_i + get_i <= 1);              // one instruction at a time
        assume (!(channel_init_i && busy));                        // a swap waits until the engine is idle: see pe_channel
        assume (!(channel_init_i && (put_i || end_i || next_i || get_i)));
    end
    wire put = put_i && put_ready, done = end_i && end_ready, next = next_i && next_ready, get = get_i && get_ready;

    // Sending.
    reg waiting;                                   // a byte the program gave and the encoder must still take
    reg [7:0] waiting_data;
    reg fresh;                                     // the next byte given starts a new packet
    reg begun;                                     // the encoder has begun the packet that the program is giving
    reg gap;                                       // and that packet had a gap
    reg last_crc;
    wire gap_after = put && fresh ? 1'b0 : gap || gap_now;
    always @(posedge clk_i)
        if (!reset_n_i || !run) begin waiting <= 0; fresh <= 1; begun <= 0; gap <= 0; last_crc <= 0; end
        else begin
            if (take) begin waiting <= 0; begun <= 1; end
            if (put && !gap_after) begin waiting <= 1; waiting_data <= put_data_i; end
            if (gap_now) waiting <= 0;
            gap <= gap_after;
            if (put) fresh <= 0;
            if (put && fresh) begun <= 0;
            if (done) begin fresh <= 1; last_crc <= end_crc_i; end
            if (channel_init_i) fresh <= 1;
        end
    always @* if (started && run) begin
        if (take) assert (waiting && take_data == waiting_data);
        if (take) assert (begun == tx_busy);                       // its packet's first byte opens a packet, and no other does
        if (put && waiting) assert (take || gap_now);              // no byte is overwritten
        if (gap) assert (!waiting && !take && underrun);                       // the program can see it
        if (put && fresh) assert (!tx_busy && !waiting);           // the packet before has left the wires
        if (ending) assert (fresh && ending_crc == last_crc);
        if (oe) assert (busy);
        // How the hardware's own registers stand for that history.
        assert (held == waiting || gap_now);
        if (waiting) assert (held && take_data == waiting_data);
        if (tx_state != 0) assert (tx_busy);
        if (tx_busy) assert (begun && (!fresh || ending));
        if (tx_busy && tx_state != 1) assert (ending || gap || gap_now);
        if (begun && !tx_busy) assert (fresh || gap);
        if (gap || gap_now) assert (tx_state != 1);
        if (waiting && tx_busy) assert (tx_state == 1 || gap_now);
        if (gap_now) assert (tx_busy && !gap);
        assert (spoiled == (gap && !fresh));
    end

    // Receiving.
    reg unread;                                    // a byte that arrived and was not read
    reg [7:0] unread_data;
    reg lost;                                      // since the last LNEXT a byte came to a full place, or after the end
    reg over, over_ok;                             // a packet ended, and it was right
    always @(posedge clk_i)
        if (!reset_n_i || !run || next) begin unread <= 0; lost <= 0; over <= 0; over_ok <= 0; end
        else begin
            if (get) unread <= 0;
            if (rx_valid) begin unread <= 1; unread_data <= rx_data; if ((unread && !get) || over) lost <= 1; end
            if (rx_done && !over) begin over <= 1; over_ok <= rx_ok; end
        end
    always @* if (started && run) begin
        if (next) assert (!rx_active && !rx_valid && !rx_done);    // never in the middle of a packet, and nothing is dropped
        assert (get_ready == (unread || over));
        assert (get_byte == unread);
        if (unread) assert (get_data == unread_data);
        assert (good == (over && over_ok && !lost));
        if (get_end) assert (over);
        assert (late == lost && ended == over && (!over || right == over_ok));
    end
    always @* if (started) begin
        if (rx_valid) assert (rx_active || busy || !run);
        assert (!(rx_valid && rx_done));
        if (!run) assert (!oe && !busy && !put_ready && !end_ready && !next_ready && !get_ready);
    end
    always @* if (started) begin
        cover (run && gap && fresh && put);
        cover (run && take && !tx_busy && begun == 0 && last_crc);
        cover (run && gap_now && put_i);
    end
endmodule
