`timescale 1ns/1ps
// Program-only development image: DEPTH words plus loader-owned tag metadata.
// Not final complete-image serialization (banked configuration is still absent).
module pe_loader_fixture #(
    parameter integer DEPTH=32, USE_LATCHES=1,
    parameter integer IW=$clog2(DEPTH+1)
) (
    input wire clk_i, input wire reset_n_i, input wire [1:0] channel_reset_n_i,
    input wire command_i, input wire command_channel_i, input wire [1:0] operation_i,
    input wire command_bank_i, input wire [IW-1:0] index_i,
    input wire [15:0] data_i, input wire [15:0] tag_i, input wire [15:0] crc_i,
    input wire write_block_i,
    output wire accept_o, output wire reject_o, output wire retry_o,
    input wire [1:0] commit_i, input wire [1:0] safe_i, input wire [7:0] timeout_i,
    output wire [1:0] commit_accept_o, output wire [1:0] commit_reject_o,
    output wire [1:0] ready_o, output wire [1:0] loading_o, output wire [1:0] failed_o,
    output wire [1:0] bank_o, output wire [1:0] valid_o, output wire [1:0] error_o,
    output wire [1:0] initialize_o, output wire [1:0] success_o,
    output wire [3:0] bank_valid_o,
    output wire [15:0] crc_0_o, output wire [15:0] crc_1_o,
    output wire [IW-1:0] count_0_o, output wire [IW-1:0] count_1_o,
    input wire [4:0] fetch_addr_0_i, input wire [4:0] fetch_addr_1_i,
    output wire [15:0] fetch_0_o, output wire [15:0] fetch_1_o
);
    wire [1:0] live = {2{reset_n_i}} & channel_reset_n_i;
    wire [1:0] command_accept, command_reject, command_retry, word_valid, locked, promote, promoted;
    wire write_accept, pending, pending_channel;
    assign accept_o=command_accept[command_channel_i];
    assign retry_o=command_retry[command_channel_i];
    assign reject_o=command_reject[command_channel_i] ||
        (reset_n_i && command_i && !channel_reset_n_i[command_channel_i]);
    pe_program_store_local #(.DEPTH(DEPTH),.USE_LATCHES(USE_LATCHES)) store (.fetch_second_i(2'b0), 
        .clk_i(clk_i), .reset_n_i(reset_n_i), .channel_reset_n_i(channel_reset_n_i),
        .write_valid_i((|word_valid) && !write_block_i), .write_channel_i(command_channel_i),
        .write_addr_i(index_i[4:0]), .write_data_i(data_i), .write_accept_o(write_accept),
        .write_reject_o(), .write_pending_o(pending), .pending_channel_o(pending_channel),
        .staging_locked_i(locked), .promote_i(promote), .promote_accept_o(promoted), .active_bank_o(bank_o),
        .fetch_addr_0_i(fetch_addr_0_i), .fetch_addr_0_bank_1_i(fetch_addr_0_i), .fetch_addr_1_i(fetch_addr_1_i), .fetch_addr_1_bank_1_i(fetch_addr_1_i),
        .away_addr_0_i(fetch_addr_0_i), .away_addr_1_i(fetch_addr_1_i), .away_far_i(2'b0), .away_data_0_o(), .away_data_1_o(),
        .fetch_data_0_o(fetch_0_o), .fetch_data_1_o(fetch_1_o)
    );
    genvar g;
    generate for(g=0;g<2;g=g+1) begin: channels
        wire resident_valid;
        wire [15:0] ready_tag, resident_tag, crc;
        wire [IW-1:0] count;
        pe_image_loader #(.CHANNEL_ID(g), .IMAGE_WORDS(DEPTH)) loader (.cancel_i(1'b0), .second_running_i(1'b0), .halves_match_o(), 
            .clk_i(clk_i), .reset_n_i(live[g]), .active_bank_i(bank_o[g]), .staging_locked_i(locked[g]),
            .commit_accept_i(commit_accept_o[g]), .store_pending_i(pending && pending_channel==g),
            .command_i(command_i && command_channel_i==g), .operation_i(operation_i),
            .command_bank_i(command_bank_i), .word_index_i(index_i), .word_data_i(data_i),
            .image_tag_i(tag_i), .expected_crc_i(crc_i),
            .command_accept_o(command_accept[g]), .command_reject_o(command_reject[g]), .command_retry_o(command_retry[g]),
            .write_valid_o(word_valid[g]), .write_index_o(), .write_data_o(),
            .write_accept_i(write_accept && command_channel_i==g),
            .image_ready_o(ready_o[g]), .ready_tag_o(ready_tag),
            .resident_valid_o(resident_valid), .resident_tag_o(resident_tag), .bank_valid_o(bank_valid_o[2*g +: 2]),
            .loading_o(loading_o[g]), .failed_o(failed_o[g]), .words_accepted_o(count), .crc_o(crc)
        );
        if(g==0) begin assign crc_0_o=crc; assign count_0_o=count; end
        else begin assign crc_1_o=crc; assign count_1_o=count; end
        pe_activation #(.WATCHDOG_WIDTH(8)) control (.keep_i(1'b0), .cancel_o(), .revoke_i(1'b0), 
            .clk_i(clk_i), .reset_n_i(live[g]), .execution_enable_i(1'b1), .quiescent_i(1'b1),
            .safe_request_i(safe_i[g]), .instruction_effect_i(1'b0), .autonomous_effect_i(1'b0),
            .instruction_effect_accept_o(), .autonomous_effect_accept_o(), .safe_accept_o(), .execution_allowed_o(),
            .commit_i(commit_i[g]), .image_ready_i(ready_o[g]), .timeout_i(timeout_i), .expected_tag_i(ready_tag),
            .commit_accept_o(commit_accept_o[g]), .commit_reject_o(commit_reject_o[g]),
            .active_bank_i(bank_o[g]), .promote_o(promote[g]), .promote_accept_i(promoted[g]), .staging_locked_o(locked[g]),
            .resident_valid_i(resident_valid), .resident_tag_i(resident_tag), .activation_fault_i(1'b0),
            .initialize_o(initialize_o[g]), .activation_success_o(success_o[g]), .activation_abort_o(),
            .boundary_capture_o(), .timeout_o(), .pin_hold_o(), .active_valid_o(valid_o[g]),
            .safe_o(), .drain_o(), .held_o(), .error_o(error_o[g]), .target_bank_o(), .expected_tag_o()
        );
    end endgenerate
endmodule
