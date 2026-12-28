`timescale 1ns/1ps
// A long program runs its second half from the inactive bank, which is also the bank
// the host loads. This joins the real loader and store and shows, for every order of host
// commands, jumps and program changes, that a running second half
//   - is a complete image carrying the tag of the first half,
//   - is never written, not even by a write accepted just before the jump.
//
// The sequencer's rule and the activation order are modelled here: a jump away needs
// halves_match, a jump back does not, and a bank change happens with the program held and
// ends with the first half selected. seq_ext_fv and activation_fv check the real blocks.
module long_program_fv (input wire clk);
    localparam integer WORDS = 16, IW = 5;
    (* anyseq *) wire reset_n, command, command_bank, commit, want_jump;
    (* anyseq *) wire [1:0] operation;
    (* anyseq *) wire [IW-1:0] index;
    (* anyseq *) wire [15:0] data, tag, crc;
    reg started = 0;
    always @(posedge clk) started <= 1;
    always @* if (!started) assume (!reset_n);

    // held: a change was accepted and the program has stopped at its boundary.
    // draining: accepted, but the old program still runs to that boundary.
    (* anyseq *) wire boundary;
    reg draining, promoting, starting, running, second;
    wire commit_ok, ready, matches, accept, retry, reject, write, store_accept, pending, promoted;
    assign commit_ok = reset_n && commit && ready && !draining && !promoting && !starting;
    wire locked = draining || promoting || starting;
    wire [IW-1:0] write_index;
    wire [15:0] write_data;
    wire [1:0] active, valid;
    wire jump = running && want_jump && (second || matches);
    always @(posedge clk or negedge reset_n)
        if (!reset_n) begin draining<=0; promoting<=0; starting<=0; running<=0; second<=0; end
        else begin
            if (commit_ok) draining <= 1;
            else if (draining && boundary) begin draining<=0; promoting<=1; running<=0; end
            else if (promoting) begin promoting<=0; starting<=1; end
            else if (starting) begin starting<=0; running<=1; end
            if (starting) second <= 0;
            else if (jump) second <= !second;
        end

    pe_image_loader #(.CHANNEL_ID(0), .IMAGE_WORDS(WORDS)) loader (.cancel_i(1'b0), 
        .clk_i(clk), .reset_n_i(reset_n), .active_bank_i(active[0]), .staging_locked_i(locked),
        .commit_accept_i(commit_ok), .store_pending_i(pending),
        .second_running_i(second), .halves_match_o(matches),
        .command_i(command), .operation_i(operation), .command_bank_i(command_bank),
        .word_index_i(index), .word_data_i(data), .image_tag_i(tag), .expected_crc_i(crc),
        .command_accept_o(accept), .command_reject_o(reject), .command_retry_o(retry),
        .write_valid_o(write), .write_index_o(write_index), .write_data_o(write_data),
        .write_accept_i(store_accept), .image_ready_o(ready), .ready_tag_o(),
        .resident_valid_o(), .resident_tag_o(), .bank_valid_o(valid), .loading_o(), .failed_o(),
        .words_accepted_o(), .crc_o());
    pe_program_store_local #(.DEPTH(WORDS), .USE_LATCHES(0)) store (
        .clk_i(clk), .reset_n_i(reset_n), .channel_reset_n_i(2'b01),
        .write_valid_i(write), .write_channel_i(1'b0), .write_addr_i(write_index), .write_data_i(write_data),
        .write_accept_o(store_accept), .write_reject_o(), .write_pending_o(pending), .pending_channel_o(),
        .staging_locked_i({1'b1, locked || second}), .promote_i({1'b0, promoting}), .promote_accept_o(),
        .active_bank_o(active), .fetch_second_i({1'b0, second}),
        .fetch_addr_0_i(5'd0), .fetch_addr_0_bank_1_i(5'd0), .fetch_addr_1_i(5'd0), .fetch_addr_1_bank_1_i(5'd0),
        .away_addr_0_i(5'd0), .away_addr_1_i(5'd0), .away_far_i(2'b0), .away_data_0_o(), .away_data_1_o(), .fetch_data_0_o(), .fetch_data_1_o());

    // What each bank really holds: whole from an accepted FINISH until its next write.
    reg [1:0] whole;
    reg [15:0] held_tag[0:1], begun_tag;
    // The last write, for as long as its latch could still matter to a fetch.
    reg [1:0] age;
    reg written;
    always @(posedge clk or negedge reset_n)
        if (!reset_n) begin whole <= 0; age <= 0; end
        else begin
            if (accept && operation == 0) begun_tag <= tag;
            if (store_accept) begin whole[!active[0]] <= 0; written <= !active[0]; age <= 1; end
            else age <= (age == 1) ? 2'd2 : 2'd0;
            if (accept && operation == 2) begin whole[command_bank] <= 1; held_tag[command_bank] <= begun_tag; end
        end
    wire fetch_bank = active[0] ^ second;
    always @(posedge clk) if (started && reset_n) begin
        if (running) begin
            first_whole: assert (whole[active[0]]);
            fetched_whole: assert (whole[fetch_bank]);
            same_tag: assert (held_tag[fetch_bank] == held_tag[active[0]]);
            untouched: assert (age == 0 || written != fetch_bank);
        end
        // The first word of the other half is fetched in the clock of the jump itself.
        if (jump) begin
            target_whole: assert (whole[!fetch_bank] && held_tag[!fetch_bank] == held_tag[active[0]]);
            target_untouched: assert (age == 0 || written != !fetch_bank);
        end
        // The store's lock starts a clock after a commit, so the loader must hold off by itself.
        if (commit_ok) no_write_at_commit: assert (!write && !accept);
        if (second && !locked && !commit_ok && command) asked_to_retry: assert (retry && !accept && !reject);
        c_long: cover (second && running && active[0]);
        c_race: cover (second && running && !valid[!active[0]]);       // reload began on the same edge
        c_swap: cover (running && active == 2'b00 && $past(starting) && whole == 2'b11);
    end
endmodule
