`timescale 1ns/1ps
// The packet decoder, for any settings and any wires. The sampling clock is taken as given (the tests cover its timing);
// from the samples on, a model written from the line codes' definitions keeps the bits since the start pattern,
// drops the stuffed ones and works the CRC out the other way round. Every byte and every verdict must be the model's.
module line_rx_fv (input wire clk_i, input wire reset_n_i, enable_i, pos_i, neg_i, bit_valid_i, bit_value_i, bit_lost_i);
    (* anyconst *) wire [23:0] step;
    (* anyconst *) wire nrzi, manchester;
    (* anyconst *) wire [2:0] stuff;
    (* anyconst *) wire [7:0] sync;
    (* anyconst *) wire [3:0] crc_skip;
    (* anyconst *) wire [31:0] poly, init, residue;
    wire valid, active, done, ok, low_sample, crc_load, crc_step, crc_feed;
    wire [7:0] data;
    wire [18:0] state;
    reg [31:0] crc;                     // as in pe_line_unit
    pe_line_rx rx (.clk_i(clk_i), .reset_n_i(reset_n_i), .enable_i(enable_i), .pos_i(pos_i), .neg_i(neg_i), .step_i(step),
        .nrzi_i(nrzi), .manchester_i(manchester), .bit_valid_i(bit_valid_i), .bit_value_i(bit_value_i), .bit_lost_i(bit_lost_i),
        .stuff_i(stuff), .sync_i(sync), .crc_residue_i(residue), .crc_skip_i(crc_skip), .valid_o(valid), .data_o(data),
        .active_o(active), .done_o(done), .ok_o(ok), .low_sample_o(low_sample),
        .crc_i(crc), .crc_load_o(crc_load), .crc_step_o(crc_step), .crc_feed_o(crc_feed), .state_o(state));
    always @(posedge clk_i)
        if (!reset_n_i) crc <= 0;
        else if (crc_load) crc <= init;
        else if (crc_step) crc <= {1'b0, crc[31:1]} ^ (crc_feed ? poly : 32'b0);

    wire last_level, bit_level, whole_ok, stuff_error, sample;
    wire [3:0] seen, skip;
    wire [2:0] ones, count;
    assign {last_level, bit_level, whole_ok, stuff_error, seen, skip, ones, count, sample} = state;

    reg started = 0;
    always @(posedge clk_i) started <= 1;
    always @* assume (reset_n_i == started);
    function [31:0] flip(input [31:0] x);
        integer n;
        for (n = 0; n < 32; n = n + 1) flip[n] = x[31 - n];
    endfunction

    // What the wires say in this clock.
    reg m_level, m_before;                         // the last level the pair agreed on, and the one at the last bit
    wire level = pos_i != neg_i ? pos_i : m_level;
    wire silent = !pos_i && !neg_i;
    wire stop = enable_i && (manchester ? bit_lost_i : sample && silent);
    wire bit_here = enable_i && !stop && (manchester ? bit_valid_i : sample && !silent);
    wire value = manchester ? bit_value_i : nrzi ? level == m_before : level;

    reg m_in;                                      // inside a packet
    reg [7:0] m_last;                              // the last eight bits kept, newest at the top
    reg [3:0] m_seen;                              // bits since the search began
    reg [2:0] m_count;                             // bits of the byte so far
    reg [6:0] m_ones;                              // the last seven bits, newest at the bottom
    reg m_bad, m_whole;                            // a stuffed bit was a 1; the CRC was right at the last whole byte
    reg [3:0] m_skip;
    reg [31:0] mirror;                             // the CRC, highest power at the top
    reg m_valid, m_done, m_ok;                     // what the decoder must say in the next clock
    wire [7:0] kept = {value, m_last[7:1]};
    wire [6:0] mask = ~(7'h7f << stuff);
    wire owed = stuff != 0 && (m_ones & mask) == mask;
    wire right = mirror == flip(residue);
    always @(posedge clk_i)
        if (!reset_n_i) begin
            m_level <= 0; m_before <= 0; m_in <= 0; m_last <= 0; m_seen <= 0; m_count <= 0; m_ones <= 0;
            m_bad <= 0; m_whole <= 0; m_skip <= 0; mirror <= 0; m_valid <= 0; m_done <= 0; m_ok <= 0;
        end else begin
            m_level <= level; m_valid <= 0; m_done <= 0;
            if (!enable_i) begin m_in <= 0; m_seen <= 0; end
            if (stop) begin
                m_in <= 0; m_seen <= 0; m_done <= m_in || manchester;
                m_ok <= m_in && !m_bad && !owed && (m_count == 0 ? right : manchester && m_count == 1 && m_whole);
            end
            if (bit_here) m_before <= level;
            if (bit_here && !m_in) begin
                m_last <= kept; if (m_seen < 8) m_seen <= m_seen + 1;
                if (m_seen >= 7 && kept == sync) begin
                    m_in <= 1; m_count <= 0; m_bad <= 0; m_ones <= value; m_skip <= crc_skip; mirror <= flip(init);
                end
            end
            if (bit_here && m_in && owed) begin m_ones <= 0; if (value) m_bad <= 1; end
            if (bit_here && m_in && !owed) begin
                m_ones <= value ? {m_ones[5:0], 1'b1} : 7'd0;
                m_last <= kept; m_count <= m_count + 1; m_valid <= m_count == 7; m_whole <= m_count == 0 && right;
                if (m_skip == 0) mirror <= {mirror[30:0], 1'b0} ^ ((mirror[31] ^ value) ? flip(poly) : 32'b0);
                if (m_count == 7 && m_skip != 0) m_skip <= m_skip - 1;
            end
        end

    always @* if (started) begin
        assert (valid == m_valid && done == m_done && active == m_in);
        if (valid) assert (data == m_last);
        if (done) assert (ok == m_ok);
        assert (!(valid && done));
        assert (low_sample == (sample && silent));
        // How the decoder's own registers stand for that history.
        assert (rx_same);
        if (m_in) assert (crc == flip(mirror) && count == m_count && skip == m_skip && stuff_error == m_bad);
        if (m_in && m_count == 1) assert (whole_ok == m_whole);
        if (m_in) assert (stuff == 0 ? ones <= 1 : ones <= stuff);
        if (m_in && stuff != 0) assert (m_ones == (~(7'h7f << ones) & 7'h7f));
    end
    wire rx_same = data == m_last && seen == m_seen && m_seen <= 8 && last_level == m_level && bit_level == m_before;
    always @* if (started) begin
        cover (done && ok && !manchester && nrzi && stuff == 6 && crc_skip == 1 && poly == 32'h14 && init == 32'h1f && residue != 0 && m_last[7:5] != 0);
        cover (done && !ok && m_bad && m_count == 0);
        cover (done && ok && manchester && m_count == 1);
    end
endmodule
