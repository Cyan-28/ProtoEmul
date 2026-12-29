`timescale 1ns/1ps
// One channel's generic fixed-length word loader and banked identity/validity.
// Development CRC envelope only; not the final SPI or complete-image encoding.
module pe_image_loader #(
    parameter integer CHANNEL_ID=0,
    parameter integer IMAGE_WORDS=32,
    parameter integer INDEX_WIDTH=$clog2(IMAGE_WORDS+1),
    parameter [15:0] CRC_POLY=16'h1021,
    parameter [15:0] CRC_INIT=16'hffff
) (
    input wire clk_i, input wire reset_n_i,
    input wire active_bank_i, input wire staging_locked_i, input wire commit_accept_i,
    input wire cancel_i,              // the committed update was dropped and may be tried again
    input wire store_pending_i,
    input wire second_running_i,      // the inactive bank is in use: ask the host to retry
    output wire halves_match_o,       // both banks are valid and carry the same tag
    input wire command_i, input wire [1:0] operation_i,
    input wire command_bank_i, input wire [INDEX_WIDTH-1:0] word_index_i,
    input wire [15:0] word_data_i, input wire [15:0] image_tag_i,
    input wire [15:0] expected_crc_i,
    output wire command_accept_o, output wire command_reject_o, output wire command_retry_o,
    output wire write_valid_o, output wire [INDEX_WIDTH-1:0] write_index_o,
    output wire [15:0] write_data_o, input wire write_accept_i,
    output wire image_ready_o, output wire [15:0] ready_tag_o,
    output wire resident_valid_o, output wire [15:0] resident_tag_o,
    output wire [1:0] bank_valid_o, output wire loading_o, output wire failed_o,
    output wire [INDEX_WIDTH-1:0] words_accepted_o, output wire [15:0] crc_o
);
    localparam [1:0] BEGIN_IMAGE=0, WRITE_WORD=1, FINISH_IMAGE=2, ABORT_IMAGE=3;
    localparam [15:0] IMAGE_LENGTH=IMAGE_WORDS;
    reg loading_q, ready_q, failed_q, target_q;
    reg [INDEX_WIDTH-1:0] count_q;
    reg [15:0] crc_q, expected_crc_q;
    reg [1:0] valid_q;
    reg [15:0] tag_0_q, tag_1_q;
    function [15:0] crc_word;
        input [15:0] prior, value;
        reg [15:0] work;
        integer b;
        begin
            work=prior;
            for(b=15;b>=0;b=b-1)
                work={work[14:0],1'b0} ^ ((work[15] ^ value[b]) ? CRC_POLY : 16'b0);
            crc_word=work;
        end
    endfunction
    // MSB-first words: domain/channel/bank, total word count, tag, then payload.
    wire [15:0] identity_word = 16'ha100 | (CHANNEL_ID << 1) | {15'b0,command_bank_i};
    wire [15:0] head_crc = crc_word(crc_word(CRC_INIT,identity_word),IMAGE_LENGTH);
    // One CRC step, for the tag of BEGIN and for each word.
    wire beginning = operation_i == BEGIN_IMAGE;
    wire [15:0] next_crc = crc_word(beginning ? head_crc : crc_q, beginning ? image_tag_i : word_data_i);
    wire unlocked = reset_n_i && !staging_locked_i && !commit_accept_i;
    wire available = unlocked && !second_running_i;
    assign halves_match_o = (&valid_q) && tag_0_q == tag_1_q;
    wire target_matches = command_bank_i == target_q && target_q != active_bank_i;
    wire begin_ok = command_bank_i != active_bank_i;
    wire word_ok = loading_q && target_matches && count_q < IMAGE_WORDS && word_index_i == count_q;
    wire finish_ok = loading_q && target_matches && count_q == IMAGE_WORDS && crc_q == expected_crc_q;
    wire abort_ok = (loading_q || ready_q) && target_matches;
    wire request = available && command_i;
    assign write_valid_o = request && operation_i == WRITE_WORD && word_ok;
    assign write_index_o = word_index_i;
    assign write_data_o = word_data_i;
    assign command_accept_o = request &&
        ((operation_i==BEGIN_IMAGE && begin_ok) ||
         (operation_i==WRITE_WORD && word_ok && write_accept_i) ||
         (operation_i==FINISH_IMAGE && finish_ok && !store_pending_i) ||
         (operation_i==ABORT_IMAGE && abort_ok));
    assign command_retry_o = (unlocked && command_i && second_running_i) || (request &&
        ((operation_i==WRITE_WORD && word_ok && !write_accept_i) ||
         (operation_i==FINISH_IMAGE && finish_ok && store_pending_i)));
    assign command_reject_o = reset_n_i && command_i && !command_accept_o && !command_retry_o;
    // Readiness must not depend on lock/commit: the activation controller uses
    // this output to generate same-edge commit acceptance and the write lock.
    assign image_ready_o = ready_q && target_q != active_bank_i && valid_q[target_q];
    assign ready_tag_o = target_q ? tag_1_q : tag_0_q;
    assign resident_valid_o = valid_q[active_bank_i];
    assign resident_tag_o = active_bank_i ? tag_1_q : tag_0_q;
    assign bank_valid_o = valid_q;
    assign loading_o = loading_q;
    assign failed_o = failed_q;
    assign words_accepted_o = count_q;
    assign crc_o = crc_q;
    always @(posedge clk_i or negedge reset_n_i) begin
        if(!reset_n_i) begin
            loading_q<=0; ready_q<=0; failed_q<=0; target_q<=0; count_q<=0;
            crc_q<=CRC_INIT; expected_crc_q<=0; valid_q<=0; tag_0_q<=0; tag_1_q<=0;
        end else if(commit_accept_i) begin
            // Consume transfer readiness, but keep resident metadata for CHECK.
            loading_q<=0; ready_q<=0;
        end else if(cancel_i) begin
            // The bank has been locked since the commit, so it still holds that image.
            ready_q<=1;
        end else if(command_accept_o) begin
            case(operation_i)
                BEGIN_IMAGE: begin
                    loading_q<=1; ready_q<=0; failed_q<=0; target_q<=command_bank_i;
                    count_q<=0; crc_q<=next_crc; expected_crc_q<=expected_crc_i;
                    valid_q[command_bank_i]<=0;
                    if(command_bank_i) tag_1_q<=image_tag_i; else tag_0_q<=image_tag_i;
                end
                WRITE_WORD: begin count_q<=count_q+1'b1; crc_q<=next_crc; end
                FINISH_IMAGE: begin loading_q<=0; ready_q<=1; valid_q[target_q]<=1; end
                ABORT_IMAGE: begin loading_q<=0; ready_q<=0; failed_q<=0; valid_q[target_q]<=0; end
            endcase
        end else if(command_reject_o && available) begin
            // A malformed unlocked stream poisons its pending image, including
            // an extra word after FINISH. A locked rejection cannot alter it.
            failed_q<=1;
            if(loading_q || ready_q) valid_q[target_q]<=0;
            loading_q<=0; ready_q<=0;
        end
    end
`ifndef SYNTHESIS
    initial begin
        if(CHANNEL_ID<0 || CHANNEL_ID>1) $fatal(1,"CHANNEL_ID must be 0 or 1");
        if(IMAGE_WORDS<1 || IMAGE_WORDS>65535 || INDEX_WIDTH<$clog2(IMAGE_WORDS+1))
            $fatal(1,"Invalid image length/index width");
    end
`endif
endmodule
