`timescale 1ns/1ps
// Formal harness for pe_image_loader: the P8 admission obligation. Nothing may be
// offered as a ready image unless it was completely and correctly transferred.
//
// Observed through PORTS only. Where internal captured state is needed (the
// expected CRC latched at BEGIN), it is MIRRORED from the ports that carry it,
// using the same enable the design uses. No hierarchical references: the
// open-source Yosys frontend turns those into undriven implicitly-declared wires,
// so `check -assert` runs after prep in this task.
//
// The mirror is exact from reset, so mirror-dependent properties are sound for a
// BOUNDED check but not for k-induction, whose arbitrary start state may have the
// mirror disagreeing with the design.
module loader_fv #(
    parameter integer CHANNEL_ID  = 0,
    parameter integer IMAGE_WORDS = 4,
    parameter integer INDEX_WIDTH = $clog2(IMAGE_WORDS+1)
) (
    input wire clk,
    input wire reset_n
);
    localparam [1:0] BEGIN_IMAGE=0, WRITE_WORD=1, FINISH_IMAGE=2, ABORT_IMAGE=3;

    (* anyseq *) wire active_bank, staging_locked, commit_accept, store_pending;
    (* anyseq *) wire command;
    (* anyseq *) wire [1:0] operation;
    (* anyseq *) wire command_bank;
    (* anyseq *) wire [INDEX_WIDTH-1:0] word_index;
    (* anyseq *) wire [15:0] word_data, image_tag, expected_crc;
    (* anyseq *) wire write_accept;

    wire command_accept, command_reject, command_retry;
    wire write_valid;
    wire [INDEX_WIDTH-1:0] write_index;
    wire [15:0] write_data;
    wire image_ready;
    wire [15:0] ready_tag, resident_tag, crc;
    wire resident_valid, loading, failed;
    wire [1:0] bank_valid;
    wire [INDEX_WIDTH-1:0] words_accepted;

    pe_image_loader #(.CHANNEL_ID(CHANNEL_ID), .IMAGE_WORDS(IMAGE_WORDS)) dut (.cancel_i(1'b0), .second_running_i(1'b0), .halves_match_o(), 
        .clk_i(clk), .reset_n_i(reset_n),
        .active_bank_i(active_bank), .staging_locked_i(staging_locked),
        .commit_accept_i(commit_accept), .store_pending_i(store_pending),
        .command_i(command), .operation_i(operation),
        .command_bank_i(command_bank), .word_index_i(word_index),
        .word_data_i(word_data), .image_tag_i(image_tag),
        .expected_crc_i(expected_crc),
        .command_accept_o(command_accept), .command_reject_o(command_reject),
        .command_retry_o(command_retry),
        .write_valid_o(write_valid), .write_index_o(write_index),
        .write_data_o(write_data), .write_accept_i(write_accept),
        .image_ready_o(image_ready), .ready_tag_o(ready_tag),
        .resident_valid_o(resident_valid), .resident_tag_o(resident_tag),
        .bank_valid_o(bank_valid), .loading_o(loading), .failed_o(failed),
        .words_accepted_o(words_accepted), .crc_o(crc)
    );

    reg f_past_valid = 1'b0;
    always @(posedge clk) f_past_valid <= 1'b1;

    // Port mirror of the expected CRC captured at an accepted BEGIN.
    reg [15:0] shadow_expected = 16'b0;
    always @(posedge clk or negedge reset_n)
        if (!reset_n) shadow_expected <= 16'b0;
        else if (command_accept && operation == BEGIN_IMAGE)
            shadow_expected <= expected_crc;

    // The CRC of everything accepted since BEGIN, worked out here one byte at a time in the usual
    // software form of CRC-16/CCITT, not with the loader's own function.
    function [15:0] crc_byte(input [15:0] crc_in, input [7:0] value);
        reg [7:0] x;
        begin
            x = crc_in[15:8] ^ value;
            x = x ^ (x >> 4);
            crc_byte = {crc_in[7:0], 8'b0} ^ {x[3:0], 12'b0} ^ {3'b0, x, 5'b0} ^ {8'b0, x};
        end
    endfunction
    function [15:0] crc_16(input [15:0] crc_in, input [15:0] value);
        crc_16 = crc_byte(crc_byte(crc_in, value[15:8]), value[7:0]);
    endfunction
    wire [15:0] identity = {8'ha1, 6'b0, CHANNEL_ID[0], command_bank};
    wire [15:0] length = IMAGE_WORDS;
    reg [15:0] shadow_crc = 16'hffff;
    always @(posedge clk or negedge reset_n)
        if (!reset_n) shadow_crc <= 16'hffff;
        else if (command_accept && operation == BEGIN_IMAGE)
            shadow_crc <= crc_16(crc_16(crc_16(16'hffff, identity), length), image_tag);
        else if (command_accept && operation == WRITE_WORD)
            shadow_crc <= crc_16(shadow_crc, word_data);

    // ---------------- ASSUMPTIONS (complete list) ----------------
    // A1: start from reset; reset is free afterwards.
    always @(posedge clk) if (!f_past_valid) assume (!reset_n);
    // No other assumption. Commands, operations, banks, indices, payloads, tags,
    // expected CRCs, store acceptance, locks and commits are all unconstrained,
    // including out-of-order writes, repeated FINISH and commands during a lock.

    always @(posedge clk) begin
        if (reset_n) begin
            // LD1: THE P8 CORE. An image is never offered as ready unless the
            // full declared length was accepted.
            if (image_ready) assert (words_accepted == IMAGE_WORDS[INDEX_WIDTH-1:0]);

            // LD2: the accepted word count can never exceed the declared length,
            // so an overlong transfer cannot be admitted.
            assert (words_accepted <= IMAGE_WORDS[INDEX_WIDTH-1:0]);

            // LD11: AN ACCEPTED WORD WRITE TARGETS EXACTLY THE NEXT INDEX, so words
            // cannot be stored out of order or to a repeated address. Added after a
            // mutation sweep: dropping "word_index_i == count_q" from the loader's
            // word_ok guard left every property here still passing, which means no
            // property constrained WHERE an accepted word lands. That matters for P8,
            // because the CRC is computed over the data stream and is independent of
            // the index, so a correct CRC could accompany words written to the wrong
            // addresses.
            if (write_valid) assert (write_index == words_accepted);

            // LD3: command outcomes are mutually exclusive, so the host can never
            // read a rejection as an acceptance.
            assert (!(command_accept && command_reject));
            assert (!(command_accept && command_retry));
            assert (!(command_reject && command_retry));
            if (!command) begin
                assert (!command_accept);
                assert (!command_reject);
                assert (!command_retry);
            end

            // LD4: a REJECTED command never produces a store write.
            if (command_reject) assert (!write_valid);

            // LD5: a failed transfer is never simultaneously ready.
            if (failed) assert (!image_ready);

            // LD6: residency reports the bank the store actually selects, so an
            // old validity cannot stand in for the selected one.
            if (resident_valid) assert (bank_valid[active_bank]);
        end

        if (f_past_valid && reset_n && $past(reset_n)) begin
            // LD7: CRC AND COUNT MOVE ONLY ON AN ACCEPTED COMMAND. A rejected or
            // retried command preserves transfer state, so retries are safe.
            if (!$past(command_accept)) begin
                assert (crc == $past(crc));
                assert (words_accepted == $past(words_accepted));
            end

            // LD8: the count advances by at most one per accepted command.
            if ($past(command_accept))
                assert (words_accepted == $past(words_accepted)
                        || words_accepted == $past(words_accepted) + 1'b1
                        || words_accepted == 0);

            // LD9: readiness requires the CRC to equal the value captured at
            // BEGIN. Uses the port mirror, hence bounded only.
            if (image_ready && !$past(image_ready))
                assert (crc == shadow_expected);
            // LD12: and that CRC really covers the bank, the length, the tag and every word accepted.
            assert (crc == shadow_crc);
        end

        // LD10: reset invalidates both banks, so nothing survives a local reset
        // as a usable image.
        if (f_past_valid && !reset_n) begin
            assert (bank_valid == 2'b00);
            assert (!image_ready);
            assert (!resident_valid);
        end
    end

    // ---------------- COVER ----------------
    always @(posedge clk) begin
        if (f_past_valid && reset_n && $past(reset_n)) begin
            cover (image_ready);                                  // a complete image
            cover (failed);                                       // a failed transfer
            cover (loading);                                      // a transfer running
            cover (command_reject);                               // a rejected command
            cover (command_retry);                                // a retried command
            cover (write_valid && write_accept);                  // a real store write
            cover (words_accepted == IMAGE_WORDS[INDEX_WIDTH-1:0]); // full length
            cover (resident_valid);                               // a valid resident image
        end
    end
endmodule
