`timescale 1ns/1ps
// Four private images: program banks plus an opaque DFF configuration tail.
// A SINGLE program-store pointer selects both components of each channel image.
module pe_image_store #(
    parameter integer PROGRAM_WORDS=32, CONFIG_WORDS=4, USE_LATCHES=1,
    parameter integer INDEX_WIDTH=$clog2(PROGRAM_WORDS+CONFIG_WORDS+1),
    parameter integer AW=(PROGRAM_WORDS>32) ? 6 : 5
) (
    input wire clk_i, input wire reset_n_i, input wire [1:0] channel_reset_n_i,
    input wire write_valid_i, input wire write_channel_i,
    input wire [INDEX_WIDTH-1:0] write_index_i, input wire [15:0] write_data_i,
    output wire write_accept_o, output wire write_reject_o,
    output wire write_pending_o, output wire pending_channel_o,
    input wire [1:0] staging_locked_i, input wire [1:0] promote_i,
    output wire [1:0] promote_accept_o, output wire [1:0] active_bank_o,
    input wire [1:0] fetch_second_i,  // instructions only; configuration stays with the active bank
    input wire [AW-1:0] fetch_addr_0_i, input wire [AW-1:0] fetch_addr_1_i,
    input wire [AW-1:0] fetch_addr_0_bank_1_i, input wire [AW-1:0] fetch_addr_1_bank_1_i,
    output wire [15:0] fetch_data_0_o, output wire [15:0] fetch_data_1_o,
    input wire [AW-1:0] away_addr_0_i, input wire [AW-1:0] away_addr_1_i, input wire [1:0] away_far_i,
    output wire [15:0] away_data_0_o, output wire [15:0] away_data_1_o,
    output wire [16*CONFIG_WORDS-1:0] config_0_o,
    output wire [16*CONFIG_WORDS-1:0] config_1_o
);
    wire [1:0] live={2{reset_n_i}} & channel_reset_n_i;
    wire program_address=write_index_i<PROGRAM_WORDS;
    wire config_address=write_index_i>=PROGRAM_WORDS && write_index_i<PROGRAM_WORDS+CONFIG_WORDS;
    wire program_accept;
    wire config_accept=write_valid_i && config_address && live[write_channel_i] &&
        !staging_locked_i[write_channel_i] && !promote_i[write_channel_i];
    assign write_accept_o=program_accept || config_accept;
    assign write_reject_o=reset_n_i && write_valid_i && !write_accept_o;
    pe_program_store_local #(.DEPTH(PROGRAM_WORDS),.USE_LATCHES(USE_LATCHES)) program_store (
        .clk_i(clk_i),.reset_n_i(reset_n_i),.channel_reset_n_i(channel_reset_n_i),
        .write_valid_i(write_valid_i && program_address),.write_channel_i(write_channel_i),
        .write_addr_i(write_index_i[AW-1:0]),.write_data_i(write_data_i),
        .write_accept_o(program_accept),.write_reject_o(),.write_pending_o(write_pending_o),.pending_channel_o(pending_channel_o),
        .staging_locked_i(staging_locked_i),.promote_i(promote_i),.promote_accept_o(promote_accept_o),.active_bank_o(active_bank_o),
        .fetch_second_i(fetch_second_i),.fetch_addr_0_i(fetch_addr_0_i),.fetch_addr_1_i(fetch_addr_1_i),
        .fetch_addr_0_bank_1_i(fetch_addr_0_bank_1_i),.fetch_addr_1_bank_1_i(fetch_addr_1_bank_1_i),.fetch_data_0_o(fetch_data_0_o),.fetch_data_1_o(fetch_data_1_o),
        .away_addr_0_i(away_addr_0_i),.away_addr_1_i(away_addr_1_i),.away_far_i(away_far_i),
        .away_data_0_o(away_data_0_o),.away_data_1_o(away_data_1_o)
    );
    genvar channel,bank,word_index;
    generate for(channel=0;channel<2;channel=channel+1) begin:g_channel
        wire [16*CONFIG_WORDS-1:0] config_bank[0:1];
        for(bank=0;bank<2;bank=bank+1) begin:g_bank
            for(word_index=0;word_index<CONFIG_WORDS;word_index=word_index+1) begin:g_word
                // Not reset: loader validity is the authority on usable images.
                reg [15:0] value_q;
                always @(posedge clk_i)
                    if(config_accept && write_channel_i==channel && active_bank_o[channel]!=bank &&
                       write_index_i==PROGRAM_WORDS+word_index)
                        value_q<=write_data_i;
                assign config_bank[bank][16*word_index +: 16]=value_q;
            end
        end
        if(channel==0) begin
            assign config_0_o=!live[channel] ? {16*CONFIG_WORDS{1'b0}} : config_bank[active_bank_o[channel]];
        end else begin
            assign config_1_o=!live[channel] ? {16*CONFIG_WORDS{1'b0}} : config_bank[active_bank_o[channel]];
        end
    end endgenerate
`ifndef SYNTHESIS
    initial begin
        if(PROGRAM_WORDS!=16 && PROGRAM_WORDS!=32 && PROGRAM_WORDS!=48 && PROGRAM_WORDS!=64) $fatal(1,"PROGRAM_WORDS must be 16, 32, 48 or 64");
        if(CONFIG_WORDS<1 || CONFIG_WORDS>16) $fatal(1,"CONFIG_WORDS must be 1..16");
        if(INDEX_WIDTH<$clog2(PROGRAM_WORDS+CONFIG_WORDS+1)) $fatal(1,"INDEX_WIDTH too small");
    end
`endif
endmodule
