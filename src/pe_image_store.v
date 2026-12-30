`timescale 1ns/1ps
// Four private images: program banks plus an opaque configuration tail.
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
    // Settings are the words after the program, and are written in the same way: one at a time, into
    // latches of the bank that is not running.
    wire [1:0] window_0,window_1;
    wire [INDEX_WIDTH-1:0] window_index;
    wire [15:0] window_data;
    pe_program_store_local #(.DEPTH(PROGRAM_WORDS),.USE_LATCHES(USE_LATCHES),.EXTRA(CONFIG_WORDS),.WAW(INDEX_WIDTH)) program_store (
        .clk_i(clk_i),.reset_n_i(reset_n_i),.channel_reset_n_i(channel_reset_n_i),
        .write_valid_i(write_valid_i),.write_channel_i(write_channel_i),
        .write_addr_i(write_index_i),.write_data_i(write_data_i),
        .write_accept_o(write_accept_o),.write_reject_o(write_reject_o),.write_pending_o(write_pending_o),.pending_channel_o(pending_channel_o),
        .window_0_o(window_0),.window_1_o(window_1),.window_addr_o(window_index),.window_data_o(window_data),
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
            wire open=(bank==0) ? window_0[channel] : window_1[channel];
            for(word_index=0;word_index<CONFIG_WORDS;word_index=word_index+1) begin:g_word
                // Not reset: loader validity is the authority on usable images.
                pe_setting_word #(.USE_LATCHES(USE_LATCHES)) word (.clk_i(clk_i),
                    .write_i(open && window_index==PROGRAM_WORDS+word_index),.data_i(window_data),
                    .data_o(config_bank[bank][16*word_index +: 16]));
            end
        end
        if(channel==0) begin
            assign config_0_o=config_bank[active_bank_o[channel]];
        end else begin
            assign config_1_o=config_bank[active_bank_o[channel]];
        end
    end endgenerate
`ifndef SYNTHESIS
    initial begin
        if(PROGRAM_WORDS!=16 && PROGRAM_WORDS!=32 && PROGRAM_WORDS!=48 && PROGRAM_WORDS!=56 && PROGRAM_WORDS!=64) $fatal(1,"PROGRAM_WORDS must be 16, 32, 48 or 64");
        if(CONFIG_WORDS<1 || CONFIG_WORDS>16) $fatal(1,"CONFIG_WORDS must be 1..16");
        if(INDEX_WIDTH<$clog2(PROGRAM_WORDS+CONFIG_WORDS+1)) $fatal(1,"INDEX_WIDTH too small");
    end
`endif
endmodule

// One word, in low-phase latches like those of pe_program_bank. src/project.sdc covers both.
module pe_setting_word #(
    parameter integer USE_LATCHES=1
) (
    input wire clk_i, input wire write_i, input wire [15:0] data_i, output wire [15:0] data_o
);
    reg [15:0] value;
    assign data_o=value;
`ifdef PE_SIM_FLOP_STORE
    always @(posedge clk_i) if(write_i) value<=data_i;
`else
    generate if(USE_LATCHES!=0) begin:g_latch
        always @* if(!clk_i && write_i) value<=data_i;
    end else begin:g_dff
        always @(posedge clk_i) if(write_i) value<=data_i;
    end endgenerate
`endif
endmodule
