`timescale 1ns/1ps
// Two loaded instruction sequencers and the real private stores/channels.
// Development host interface only; no SPI frontend or board pin assignments.
module pe_programmable_proto #(
    parameter integer DEPTH=16, USE_LATCHES=0,
    parameter integer IW=$clog2(DEPTH+5)
) (
    input wire clk_i, reset_n_i,
    input wire [1:0] channel_reset_n_i, execution_enable_i,
    input wire command_i, command_channel_i, command_bank_i,
    input wire [1:0] operation_i,
    input wire [IW-1:0] index_i,
    input wire [15:0] data_i,tag_i,crc_i,
    output wire load_accept_o,load_reject_o,load_retry_o,
    input wire [1:0] commit_i,
    input wire [31:0] timeout_i,
    input wire [3:0] flush_i,
    input wire [1:0] host_tx_push_i,host_rx_pop_i,
    input wire [15:0] host_tx_data_i,
    output wire [1:0] host_tx_accept_o,host_tx_retry_o,host_rx_accept_o,host_rx_retry_o,
    output wire [15:0] host_rx_data_o,
    input wire [7:0] asynchronous_pins_i,
    output wire [7:0] pin_data_o,pin_oe_o,
    output wire [1:0] bank_o,ready_o,valid_o,error_o,seq_fault_o,commit_accept_o,commit_reject_o,
    output wire [1:0] capture_o,timeout_o,initialize_o,retire_o,
    output wire [11:0] pc_o,
    output wire [1:0] event_o,runtime_active_o,
    output wire [5:0] tx_count_o,
    output wire [1:0] rx_drop_o,rx_overflow_o,
    output wire [5:0] rx_count_o,
    output wire [31:0] resident_tag_o,
    output wire [1:0] update_pending_o
);
    wire [1:0] live={2{reset_n_i}} & channel_reset_n_i;
    wire [1:0] accept,reject,retry,write_valid,locked,promote,promoted;
    wire store_accept,pending,pending_channel;
    wire [IW-1:0] write_index[0:1];
    wire [15:0] write_data[0:1],instruction[0:1];
    wire [4:0] address[0:1];
    wire [63:0] config_words[0:1];
    assign load_accept_o=accept[command_channel_i];
    assign load_retry_o=retry[command_channel_i];
    assign load_reject_o=reject[command_channel_i] || (reset_n_i && command_i && !live[command_channel_i]);
    pe_image_store #(.PROGRAM_WORDS(DEPTH),.CONFIG_WORDS(4),.USE_LATCHES(USE_LATCHES)) store (
        .clk_i(clk_i),.reset_n_i(reset_n_i),.channel_reset_n_i(channel_reset_n_i),
        .write_valid_i(|write_valid),.write_channel_i(command_channel_i),
        .write_index_i(write_index[command_channel_i]),.write_data_i(write_data[command_channel_i]),
        .write_accept_o(store_accept),.write_reject_o(),.write_pending_o(pending),.pending_channel_o(pending_channel),
        .staging_locked_i(locked),.promote_i(promote),.promote_accept_o(promoted),.active_bank_o(bank_o),
        .fetch_addr_0_i(address[0]),.fetch_addr_1_i(address[1]),.fetch_data_0_o(instruction[0]),.fetch_data_1_o(instruction[1]),
        .config_0_o(config_words[0]),.config_1_o(config_words[1])
    );
    genvar g;
    generate for(g=0;g<2;g=g+1) begin: channels
        wire safe,pop,pin_write,launch,safe_accept,pop_accept,pin_accept,launch_accept,execution_allowed;
        wire [3:0] mask,pin_data,pin_oe;
        wire [5:0] count;
        wire [7:0] pop_data;
        wire [31:0] accumulator;
        wire push,push_accept,receive_only,input_ready,paired;
        wire [3:0] input_levels;
        wire [31:0] receive_data;
        pe_seq_proto #(.PROGRAM_WORDS(DEPTH)) sequencer (
            .clk_i(clk_i),.reset_n_i(live[g]),.initialize_i(initialize_o[g]),.active_valid_i(valid_o[g]),
            .enable_i(execution_enable_i[g]),.execution_allowed_i(execution_allowed),
            .instruction_i(instruction[g]),.address_o(address[g]),.safe_o(safe),.pop_o(pop),.pin_o(pin_write),.launch_o(launch),
            .pin_mask_o(mask),.pin_data_o(pin_data),.pin_oe_o(pin_oe),.transfer_count_o(count),.accumulator_o(accumulator),
            .safe_accept_i(safe_accept),.pop_accept_i(pop_accept),.pin_accept_i(pin_accept),.launch_accept_i(launch_accept),
            .pop_data_i(pop_data),.runtime_active_i(runtime_active_o[g]),.retire_o(retire_o[g]),.fault_o(seq_fault_o[g]),.pc_o(pc_o[g*6 +: 6]),
            .push_o(push),.receive_only_o(receive_only),.push_accept_i(push_accept),.input_ready_i(input_ready),
            .paired_o(paired),
            .push_drop_o(rx_drop_o[g]),.push_overflow_o(rx_overflow_o[g]),
            .input_levels_i(input_levels),.receive_data_i(receive_data),.period_i(config_words[g][47:32])
        );
        pe_channel #(.CHANNEL_ID(g),.IMAGE_WORDS(DEPTH+4),.DIV_WIDTH(16),.WATCHDOG_WIDTH(16),.INPUT_SYNC(1),.ALLOW_RX_ONLY(1),.ALLOW_PAIRED(1)) channel (
            .clk_i(clk_i),.reset_n_i(live[g]),.load_command_i(command_i && command_channel_i==g),
            .load_operation_i(operation_i),.load_bank_i(command_bank_i),.load_index_i(index_i),
            .load_data_i(data_i),.load_tag_i(tag_i),.load_crc_i(crc_i),
            .load_accept_o(accept[g]),.load_reject_o(reject[g]),.load_retry_o(retry[g]),
            .store_write_o(write_valid[g]),.store_index_o(write_index[g]),.store_data_o(write_data[g]),
            .store_accept_i(store_accept && command_channel_i==g),.store_pending_i(pending && pending_channel==g),
            .active_bank_i(bank_o[g]),.promote_o(promote[g]),.promote_accept_i(promoted[g]),.staging_locked_o(locked[g]),
            .image_ready_o(ready_o[g]),.bank_valid_o(),.commit_i(commit_i[g]),.timeout_i(timeout_i[g*16 +: 16]),.flush_i(flush_i[g*2 +: 2]),
            .commit_accept_o(commit_accept_o[g]),.commit_reject_o(commit_reject_o[g]),.activation_fault_i(1'b0),
            .active_valid_o(valid_o[g]),.error_o(error_o[g]),.capture_o(capture_o[g]),.timeout_o(timeout_o[g]),
            .initialize_o(initialize_o[g]),.success_o(),.execution_enable_i(execution_enable_i[g]),
            .safe_i(safe),.launch_i(launch),.tx_pop_i(pop),.rx_push_i(push),.pin_write_i(pin_write),.instruction_invalid_o(),
            .launch_from_fifo_i(1'b0),.launch_data_i(accumulator),.width_i(config_words[g][55:54]),.lsb_first_i(config_words[g][56]),
            .count_i((count==0)?config_words[g][53:48]:count),.first_delay_i(config_words[g][31:16]),.period_i(config_words[g][47:32]),
            .launch_accept_o(launch_accept),.tx_pop_accept_o(pop_accept),.tx_pop_data_o(pop_data),.rx_push_data_i(accumulator[7:0]),.rx_push_accept_o(push_accept),
            .pin_mask_i(mask),.pin_data_i(pin_data),.pin_oe_i(pin_oe),.pin_open_drain_i(4'b0),.pin_write_accept_o(pin_accept),
            .serial_i(1'b0),.synchronized_levels_i(4'b0),.asynchronous_levels_i(asynchronous_pins_i[g*4 +: 4]),.input_ready_o(input_ready),
            .rising_o(),.falling_o(),.event_accept_o(event_o[g]),.done_o(),.runtime_active_o(runtime_active_o[g]),
            .shift_tx_o(),.shift_rx_o(receive_data),.pin_data_o(pin_data_o[g*4 +: 4]),.pin_oe_o(pin_oe_o[g*4 +: 4]),
            .host_tx_push_i(host_tx_push_i[g]),.host_tx_data_i(host_tx_data_i[g*8 +: 8]),
            .host_tx_accept_o(host_tx_accept_o[g]),.host_tx_retry_o(host_tx_retry_o[g]),.host_tx_block_o(),
            .host_rx_pop_i(host_rx_pop_i[g]),.host_rx_data_o(host_rx_data_o[g*8 +: 8]),
            .host_rx_accept_o(host_rx_accept_o[g]),.host_rx_retry_o(host_rx_retry_o[g]),.host_rx_block_o(),
            .tx_count_o(tx_count_o[g*3 +: 3]),.rx_count_o(rx_count_o[g*3 +: 3]),.safe_accept_o(safe_accept),.execution_allowed_o(execution_allowed),
            .resident_tag_o(resident_tag_o[g*16 +: 16]),.update_pending_o(update_pending_o[g]),
            .receive_only_i(receive_only),.input_levels_o(input_levels),.paired_i(paired)
        );
    end endgenerate
endmodule
