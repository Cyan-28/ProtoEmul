`timescale 1ns/1ps
// One channel's packet line engine: host settings, the encoder, the decoder and the
// byte handshake with the sequencer.
module pe_line_unit (
    input wire clk_i, input wire reset_n_i,
    // Host settings. Only the two match words and control may change while enabled.
    input wire config_write_i, input wire [3:0] config_index_i, input wire [15:0] config_data_i,
    output wire config_accept_o,
    output wire enabled_o,
    output reg counted_o,             // received groups start with their length
    output reg link_o,                // received bytes go to the other channel, not to the host
    output reg long_low_o,            // both wires stayed low for 16 cells; host clears
    output reg [31:0] match_o,
    output wire [15:0] check_poly_o, check_init_o, check_residue_o, output wire [2:0] check_stuff_o,  // for pe_bit_check
    // The channel. Requests are held until accepted; accepts are same-cycle.
    input wire channel_live_i, input wire channel_init_i,  // it is starting a new program
    input wire put_i, input wire [7:0] put_data_i, output wire put_ready_o,
    input wire end_i, input wire end_crc_i, output wire end_ready_o,
    input wire next_i, output wire next_ready_o,
    input wire get_i, output wire get_ready_o, output wire get_byte_o, output wire [7:0] get_data_o,
    output wire get_end_o,            // the latest get found the end, not a byte
    output wire good_o, output wire underrun_o, output wire busy_o,
    input wire [3:0] levels_i,        // the channel's pins, synchronized
    input wire [3:0] pins_i,          // the same pins straight from the pads
    output wire pos_o, output wire neg_o, output wire oe_o
`ifdef FORMAL
    , output wire [32:0] state_o      // for formal/line_unit_fv.sv to look at
`endif
);
    reg [15:0] cfg [0:7];
    reg enabled_q;
    wire control = config_index_i == 10;
    wire match_word = config_index_i == 8 || config_index_i == 9;
    assign config_accept_o = config_write_i && reset_n_i && config_index_i <= 10 &&
        (control || match_word || !enabled_q);
    assign enabled_o = enabled_q;
    integer word_index;
    always @(posedge clk_i or negedge reset_n_i) begin
        if (!reset_n_i) begin
            for (word_index = 0; word_index < 8; word_index = word_index + 1) cfg[word_index] <= 0;
            match_o <= 0; enabled_q <= 0; counted_o <= 0; link_o <= 0;
        end else if (config_accept_o) begin
            if (control) begin enabled_q <= config_data_i[0]; counted_o <= config_data_i[1]; link_o <= config_data_i[3]; end
            else if (config_index_i == 8) match_o[15:0] <= config_data_i;
            else if (config_index_i == 9) match_o[31:16] <= config_data_i;
            else cfg[config_index_i[2:0]] <= config_data_i;
        end
    end
    wire [23:0] step = {cfg[1][7:0], cfg[0]};
    wire [1:0] code = cfg[1][9:8];
    wire [2:0] stuff = cfg[1][12:10];
    wire idle_level = cfg[1][13], eop_level = cfg[1][14];
    wire high_pins = cfg[1][15];      // receive on pins 2 and 3 instead of 0 and 1
    wire [31:0] poly = {cfg[4], cfg[3]}, residue = {cfg[6], cfg[5]};
    wire [5:0] crc_bits = cfg[7][5:0];
    reg [31:0] init;
    integer bit_index;
    always @* for (bit_index = 0; bit_index < 32; bit_index = bit_index + 1)
        init[bit_index] = cfg[7][6] && (bit_index < crc_bits);

    assign {check_poly_o, check_init_o, check_residue_o, check_stuff_o} = {poly[15:0], init[15:0], residue[15:0], stuff};

    // Resetting the channel or clearing the enable stops everything and releases the wires.
    wire live = enabled_q && channel_live_i;
    reg run_q;
    always @(posedge clk_i or negedge reset_n_i)
        if (!reset_n_i) run_q <= 0; else run_q <= live;

    // Transmit: one waiting byte and one waiting end marker.
    reg held_q, ending_q, ending_crc_q, spoiled_q, underrun_q;
    assign underrun_o = run_q && underrun_q;
    reg [7:0] held_data_q;
    wire tx_ready, tx_busy, tx_underrun, tx_oe;
    // One CRC register for both directions. The decoder is deaf while busy_o, and the encoder
    // loads or shifts only then, so they never want it in the same clock. Either starts a
    // packet by loading it.
    reg [31:0] crc_q;
    wire tx_crc_load, tx_crc_step, tx_crc_feed, rx_crc_load, rx_crc_step, rx_crc_feed;
    wire crc_feed = tx_crc_step ? tx_crc_feed : rx_crc_feed;
    always @(posedge clk_i or negedge reset_n_i) begin
        if (!reset_n_i) crc_q <= 0;
        else if (tx_crc_load || rx_crc_load) crc_q <= init;
        else if (tx_crc_step || rx_crc_step) crc_q <= {1'b0, crc_q[31:1]} ^ (crc_feed ? poly : 32'b0);
    end
    assign oe_o = tx_oe && run_q;
    wire tx_take = tx_ready && held_q;
    assign busy_o = run_q && (held_q || ending_q || tx_busy);
    assign put_ready_o = run_q && !ending_q && (!held_q || tx_take);
    assign end_ready_o = run_q && !ending_q;
    always @(posedge clk_i or negedge reset_n_i) begin
        if (!reset_n_i) begin
            held_q <= 0; held_data_q <= 0; ending_q <= 0; ending_crc_q <= 0;
            spoiled_q <= 0; underrun_q <= 0;
        end else if (!run_q) begin
            held_q <= 0; ending_q <= 0; spoiled_q <= 0; underrun_q <= 0;
        end else begin
            if (tx_take) held_q <= 0;
            if (put_i && put_ready_o && !spoiled_q && !tx_underrun) begin
                held_q <= 1; held_data_q <= put_data_i;
                if (!tx_busy) underrun_q <= 0;
            end
            // After a gap the rest of that packet is swallowed, so its tail can
            // never go out looking like a new packet.
            // A byte or end marker accepted as the gap appeared belongs to this packet too.
            if (tx_underrun) begin held_q <= 0; spoiled_q <= !ending_q; underrun_q <= 1; end
            if (end_i && end_ready_o) begin
                ending_q <= 1; ending_crc_q <= end_crc_i; spoiled_q <= 0;
            end else if (ending_q && !held_q && !tx_busy) ending_q <= 0;
            if (channel_init_i) spoiled_q <= 0;
        end
    end
`ifdef FORMAL
    wire [37:0] tx_state;
`endif
    pe_line_tx tx (
        .clk_i(clk_i), .reset_n_i(reset_n_i), .enable_i(run_q), .step_i(step), .code_i(code), .stuff_i(stuff),
        .idle_level_i(idle_level), .eop_zero_i(cfg[2][3:0]), .eop_drive_i(cfg[2][7:4]),
        .eop_level_i(eop_level), .crc_invert_i(cfg[7][7]),
        .crc_bits_i(ending_crc_q ? crc_bits : 6'd0), .crc_skip_i(cfg[2][11:8]),
        .valid_i(held_q), .data_i(held_data_q), .end_i(ending_q),
        .ready_o(tx_ready), .busy_o(tx_busy), .underrun_o(tx_underrun),
        .pos_o(pos_o), .neg_o(neg_o), .oe_o(tx_oe),
        .crc_bit_i(crc_q[0]), .crc_load_o(tx_crc_load), .crc_step_o(tx_crc_step), .crc_feed_o(tx_crc_feed)
`ifdef FORMAL
        , .state_o(tx_state)
`endif
    );

    // Receive: deaf while sending, so our own packet is never taken as input.
    wire pos = high_pins ? levels_i[2] : levels_i[0], neg = high_pins ? levels_i[3] : levels_i[1];
    // Manchester also needs the level half a clock later. These have no reset: a pin reset
    // reaching a falling-edge register would have only half a clock to get there.
    (* ASYNC_REG = "TRUE" *) reg [1:0] fall_meta_q;
    (* ASYNC_REG = "TRUE" *) reg [1:0] fall_q;
`ifdef FORMAL                         // the proof lets the pins do anything, so one edge will do for it
    always @(posedge clk_i) fall_meta_q <= high_pins ? pins_i[3:2] : pins_i[1:0];
`else
    always @(negedge clk_i) fall_meta_q <= high_pins ? pins_i[3:2] : pins_i[1:0];
`endif
    always @(posedge clk_i) fall_q <= fall_meta_q;
    reg level_q;                      // ignore the wires while they agree
    wire first = (pos ^ neg) ? pos : level_q;
    wire second = (fall_q[0] ^ fall_q[1]) ? fall_q[0] : first;
    always @(posedge clk_i or negedge reset_n_i)
        if (!reset_n_i) level_q <= 0; else level_q <= second;
    wire bit_valid, bit_value, bit_lost;
    pe_manchester_rx manchester (
        .clk_i(clk_i), .reset_n_i(reset_n_i), .enable_i(run_q && !busy_o && code == 2),
        .first_i(first), .second_i(second), .step_i(step[23:13]),
        .valid_o(bit_valid), .value_o(bit_value), .lost_o(bit_lost)
    );
    reg byte_q, late_q, done_q, ok_q, get_end_q;
    reg [7:0] byte_data_q;
    wire rx_valid, rx_active, rx_done, rx_ok, rx_low;
    wire [7:0] rx_data;
    pe_line_rx rx (
        .clk_i(clk_i), .reset_n_i(reset_n_i), .enable_i(run_q && !busy_o), .pos_i(pos), .neg_i(neg),
        .manchester_i(code == 2), .bit_valid_i(bit_valid), .bit_value_i(bit_value), .bit_lost_i(bit_lost),
        .step_i(step), .nrzi_i(code == 1), .stuff_i(stuff), .sync_i(cfg[7][15:8]),
        .crc_residue_i(residue), .crc_skip_i(cfg[2][15:12]),
        .valid_o(rx_valid), .data_o(rx_data), .active_o(rx_active), .done_o(rx_done), .ok_o(rx_ok),
        .low_sample_o(rx_low),
        .crc_i(crc_q), .crc_load_o(rx_crc_load), .crc_step_o(rx_crc_step), .crc_feed_o(rx_crc_feed)
    );
    assign next_ready_o = run_q && !busy_o && !rx_active && !rx_done && !bit_lost;
    assign get_byte_o = byte_q;
    assign get_data_o = byte_data_q;
    assign get_ready_o = run_q && (byte_q || done_q);
    assign good_o = run_q && done_q && ok_q && !late_q;
    assign get_end_o = run_q && get_end_q;
    reg [4:0] low_q;
    always @(posedge clk_i or negedge reset_n_i) begin
        if (!reset_n_i) begin
            byte_q <= 0; byte_data_q <= 0; late_q <= 0; done_q <= 0; ok_q <= 0; get_end_q <= 0;
            low_q <= 0; long_low_o <= 0;
        end else if (!run_q) begin
            byte_q <= 0; late_q <= 0; done_q <= 0; get_end_q <= 0; low_q <= 0; long_low_o <= 0;
        end else begin
            if (next_i && next_ready_o) begin
                byte_q <= 0; late_q <= 0; done_q <= 0; get_end_q <= 0;
            end else begin
                if (get_i && get_ready_o) begin
                    byte_q <= 0; get_end_q <= !byte_q;
                end
                if (rx_valid) begin
                    byte_q <= 1; byte_data_q <= rx_data;
                    // Unread data, including a packet nobody asked for yet.
                    if (byte_q && !(get_i && get_ready_o)) late_q <= 1;
                    if (done_q) late_q <= 1;
                end
                if (rx_done && !done_q) begin done_q <= 1; ok_q <= rx_ok; end  // an idle Manchester line repeats it
            end
            if (pos || neg) low_q <= 0;
            else if (rx_low && !low_q[4]) low_q <= low_q + 1'b1;
            if (low_q[4]) long_low_o <= 1;
            else if (config_accept_o && control && config_data_i[2]) long_low_o <= 0;
        end
    end
`ifdef FORMAL
    assign state_o = {late_q, done_q, ok_q, tx_state[1:0], run_q, tx_take, held_data_q, tx_busy, tx_underrun, held_q, ending_q, ending_crc_q, spoiled_q,
                      rx_valid, rx_data, rx_done, rx_ok, rx_active};
`endif
endmodule
