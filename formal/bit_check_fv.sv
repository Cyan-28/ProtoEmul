`timescale 1ns/1ps
// The check over single bits, against its rules written from the history of bits rather than a run counter.
// The settings are free but fixed. The CRC is compared with one that shifts the other way.
module bit_check_fv (input wire clk_i, input wire reset_n_i, new_i, take_i, bit_i);
    (* anyconst *) wire [15:0] poly, init, residue;
    (* anyconst *) wire [2:0] stuff;
    wire drop, stuffed, good;
    wire [4:0] state;                   // broken, last, run
    wire [15:0] crc;
    pe_bit_check check (.clk_i(clk_i), .reset_n_i(reset_n_i), .new_i(new_i), .take_i(take_i), .bit_i(bit_i),
        .poly_i(poly), .init_i(init), .residue_i(residue), .stuff_i(stuff),
        .drop_o(drop), .stuffed_o(stuffed), .good_o(good), .crc_o(crc), .state_o(state));
    reg started = 0;
    always @(posedge clk_i) started <= 1;
    always @* assume (reset_n_i == started);

    // The last seven bits since the start or the last stuffed one, newest at the bottom.
    reg [6:0] seen, valid;
    reg broken, was_stuffed;
    reg [15:0] mirror;                  // highest power at the top, as textbooks draw it
    function [15:0] flip(input [15:0] x);
        integer n;
        for (n = 0; n < 16; n = n + 1) flip[n] = x[15 - n];
    endfunction
    // The newest n bits exist and are equal.
    function same(input [6:0] bits, input [6:0] there, input [2:0] n);
        integer k;
        begin
            same = n != 0;
            for (k = 0; k < 7; k = k + 1) if (k < n && (!there[k] || bits[k] != bits[0])) same = 0;
        end
    endfunction
    wire run = same(seen, valid, stuff);
    wire stuffing = run && bit_i != seen[0];
    always @(posedge clk_i) begin
        if (!reset_n_i) begin seen <= 0; valid <= 0; broken <= 0; was_stuffed <= 0; mirror <= 0; end
        else if (new_i) begin valid <= 0; broken <= 0; was_stuffed <= 0; mirror <= flip(init); end
        else if (take_i) begin
            seen <= {seen[5:0], bit_i};
            valid <= stuffing ? 7'd1 : {valid[5:0], 1'b1};
            was_stuffed <= stuffing;
            if (run && !stuffing) broken <= 1;
            if (!stuffing) mirror <= {mirror[14:0], 1'b0} ^ ((mirror[15] ^ bit_i) ? flip(poly) : 16'b0);
        end
    end
    // A CAN frame's end: the CRC was at work, a bit was stuffed, and all came out right.
    reg worked;
    always @(posedge clk_i) if (!reset_n_i || new_i) worked <= 0; else if (mirror != 0) worked <= 1;
    always @* if (started) begin
        assert (crc == flip(mirror));
        assert (stuffed == was_stuffed);
        assert (good == (mirror == flip(residue) && !broken));
        assert (state[4] == broken);
        if (stuff != 0) assert (drop == (run && bit_i != seen[0]));
        else assert (!drop && !broken);
        // How the counter stands for the history.
        if (state[2:0] == 0) assert (valid == 0);
        else assert (valid[0] && state[3] == seen[0] && same(seen, valid, state[2:0]));
        if (state[2:0] != 7 && !(stuff != 0 && state[2:0] == stuff)) assert (!same(seen, valid, state[2:0] + 3'd1));
        if (stuff != 0) assert (state[2:0] <= stuff);
        cover (stuff == 5 && was_stuffed && good && poly == 16'h4cd1 && init == 0 && residue == 0 && worked);
    end
endmodule
