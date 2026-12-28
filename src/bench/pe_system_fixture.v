`timescale 1ns/1ps
// Two event-interface channels plus real private program storage. A sequencing
// test driver supplies instruction actions; fetched words are not decoded yet.
module pe_system_fixture #(
    parameter integer DEPTH=32, USE_LATCHES=1, CONFIG_WORDS=0, INPUT_SYNC=0,
    parameter integer IW=$clog2(DEPTH+CONFIG_WORDS+1),
    parameter integer RUNTIME_DIV_WIDTH=(CONFIG_WORDS==0)?8:16
) (
    input wire clk_i, input wire reset_n_i, input wire [1:0] channel_reset_n_i,
    input wire command_i, input wire command_channel_i, input wire [1:0] operation_i,
    input wire command_bank_i, input wire [IW-1:0] index_i,
    input wire [15:0] data_i, input wire [15:0] tag_i, input wire [15:0] crc_i,
    output wire load_accept_o, output wire load_reject_o, output wire load_retry_o,
    input wire [1:0] commit_i, input wire [15:0] timeout_i, input wire [3:0] flush_i,
    input wire [1:0] execution_enable_i, input wire [1:0] safe_i, input wire [1:0] launch_i,
    input wire [1:0] from_fifo_i, input wire [1:0] tx_pop_i, input wire [1:0] rx_push_i,
    input wire [1:0] pin_write_i, input wire [1:0] fault_i,
    input wire [63:0] launch_data_i, input wire [3:0] width_i, input wire [1:0] lsb_first_i,
    input wire [11:0] count_i, input wire [15:0] first_delay_i, input wire [15:0] period_i,
    input wire [15:0] rx_push_data_i, input wire [1:0] host_tx_push_i, input wire [15:0] host_tx_data_i,
    input wire [1:0] host_rx_pop_i, input wire [7:0] pin_data_i, input wire [7:0] pin_oe_i,
    input wire [1:0] serial_i, input wire [7:0] synchronized_levels_i,
    input wire [7:0] asynchronous_levels_i, output wire [1:0] input_ready_o,
    output wire [1:0] ready_o, output wire [3:0] bank_valid_o, output wire [1:0] bank_o,
    output wire [1:0] commit_accept_o, output wire [1:0] commit_reject_o,
    output wire [1:0] valid_o, output wire [1:0] error_o, output wire [1:0] capture_o,
    output wire [1:0] timeout_o, output wire [1:0] init_o, output wire [1:0] success_o,
    output wire [1:0] instruction_invalid_o, output wire [1:0] launch_accept_o,
    output wire [1:0] event_accept_o, output wire [1:0] done_o, output wire [1:0] active_o,
    output wire [1:0] tx_pop_accept_o, output wire [15:0] tx_pop_data_o,
    output wire [1:0] rx_push_accept_o, output wire [1:0] pin_write_accept_o,
    output wire [1:0] host_tx_accept_o, output wire [1:0] host_tx_retry_o,
    output wire [1:0] host_rx_accept_o, output wire [1:0] host_rx_retry_o, output wire [15:0] host_rx_data_o,
    output wire [5:0] tx_count_o, output wire [5:0] rx_count_o,
    output wire [63:0] shift_tx_o, output wire [63:0] shift_rx_o,
    output wire [7:0] pin_data_o, output wire [7:0] pin_oe_o,
    output wire [7:0] rising_o, output wire [7:0] falling_o,
    input wire [4:0] fetch_addr_0_i, input wire [4:0] fetch_addr_1_i,
    output wire [15:0] fetch_0_o, output wire [15:0] fetch_1_o,
    output wire [63:0] config_0_o, output wire [63:0] config_1_o,
    output wire [31:0] startup_words_o
);
    wire [1:0] live={2{reset_n_i}} & channel_reset_n_i;
    wire [1:0] load_accept,load_reject,load_retry,write_valid,locked,promote,promoted;
    wire store_accept, pending, pending_channel;
    wire [IW-1:0] write_index[0:1];
    wire [15:0] write_data[0:1];
    wire [IW-1:0] selected_index=write_index[command_channel_i];
    assign load_accept_o=load_accept[command_channel_i];
    assign load_retry_o=load_retry[command_channel_i];
    assign load_reject_o=load_reject[command_channel_i] ||
        (reset_n_i && command_i && !channel_reset_n_i[command_channel_i]);
    generate if(CONFIG_WORDS==0) begin: program_only
    assign config_0_o=0;
    assign config_1_o=0;
    pe_program_store_local #(.DEPTH(DEPTH),.USE_LATCHES(USE_LATCHES)) store (.fetch_second_i(2'b0), 
        .clk_i(clk_i),.reset_n_i(reset_n_i),.channel_reset_n_i(channel_reset_n_i),
        .write_valid_i(|write_valid),.write_channel_i(command_channel_i),
        .write_addr_i(selected_index[4:0]),.write_data_i(write_data[command_channel_i]),
        .write_accept_o(store_accept),.write_reject_o(),.write_pending_o(pending),.pending_channel_o(pending_channel),
        .staging_locked_i(locked),.promote_i(promote),.promote_accept_o(promoted),.active_bank_o(bank_o),
        .fetch_addr_0_i(fetch_addr_0_i), .fetch_addr_0_bank_1_i(fetch_addr_0_i),.fetch_addr_1_i(fetch_addr_1_i), .fetch_addr_1_bank_1_i(fetch_addr_1_i),
        .away_addr_0_i(fetch_addr_0_i), .away_addr_1_i(fetch_addr_1_i), .away_far_i(2'b0), .away_data_0_o(), .away_data_1_o(),.fetch_data_0_o(fetch_0_o),.fetch_data_1_o(fetch_1_o)
    );
    end else begin: configured_image
    pe_image_store #(.PROGRAM_WORDS(DEPTH),.CONFIG_WORDS(CONFIG_WORDS),.USE_LATCHES(USE_LATCHES)) store (.fetch_second_i(2'b0), 
        .clk_i(clk_i),.reset_n_i(reset_n_i),.channel_reset_n_i(channel_reset_n_i),
        .write_valid_i(|write_valid),.write_channel_i(command_channel_i),
        .write_index_i(selected_index),.write_data_i(write_data[command_channel_i]),
        .write_accept_o(store_accept),.write_reject_o(),.write_pending_o(pending),.pending_channel_o(pending_channel),
        .staging_locked_i(locked),.promote_i(promote),.promote_accept_o(promoted),.active_bank_o(bank_o),
        .fetch_addr_0_i(fetch_addr_0_i), .fetch_addr_0_bank_1_i(fetch_addr_0_i),.fetch_addr_1_i(fetch_addr_1_i), .fetch_addr_1_bank_1_i(fetch_addr_1_i),
        .away_addr_0_i(fetch_addr_0_i), .away_addr_1_i(fetch_addr_1_i), .away_far_i(2'b0), .away_data_0_o(), .away_data_1_o(),.fetch_data_0_o(fetch_0_o),.fetch_data_1_o(fetch_1_o),
        .config_0_o(config_0_o),.config_1_o(config_1_o)
    );
    end endgenerate
    genvar g;
    generate for(g=0;g<2;g=g+1) begin: channels
        wire [63:0] config_words=(g==0)?config_0_o:config_1_o;
        wire [RUNTIME_DIV_WIDTH-1:0] selected_delay=(CONFIG_WORDS==0)?first_delay_i[g*8 +: 8] : (valid_o[g]?config_words[31:16]:16'b0);
        wire [RUNTIME_DIV_WIDTH-1:0] selected_period=(CONFIG_WORDS==0)?period_i[g*8 +: 8] : (valid_o[g]?config_words[47:32]:16'b0);
        wire [1:0] selected_width=(CONFIG_WORDS==0)?width_i[g*2 +: 2] : config_words[55:54];
        wire selected_lsb=(CONFIG_WORDS==0)?lsb_first_i[g] : config_words[56];
        wire [5:0] selected_count=(CONFIG_WORDS==0)?count_i[g*6 +: 6] : config_words[53:48];
        reg [15:0] startup_q;
        always @(posedge clk_i or negedge live[g])
            if(!live[g]) startup_q<=0;
            else if(init_o[g]) startup_q<=config_words[15:0];
        assign startup_words_o[g*16 +: 16]=startup_q;
        pe_channel #(.CHANNEL_ID(g),.IMAGE_WORDS(DEPTH+CONFIG_WORDS),.DIV_WIDTH(RUNTIME_DIV_WIDTH),.WATCHDOG_WIDTH(8),.INPUT_SYNC(INPUT_SYNC)) channel (.keep_i(1'b0), .second_running_i(1'b0), .halves_match_o(), 
            .line_busy_i(1'b0),.timer_stop_i(1'b0),.tx_keep_i(1'b0),.rx_keep_i(1'b0),
            .clk_i(clk_i),.reset_n_i(live[g]),
            .load_command_i(command_i && command_channel_i==g),.load_operation_i(operation_i),.load_bank_i(command_bank_i),
            .load_index_i(index_i),.load_data_i(data_i),.load_tag_i(tag_i),.load_crc_i(crc_i),
            .load_accept_o(load_accept[g]),.load_reject_o(load_reject[g]),.load_retry_o(load_retry[g]),
            .store_write_o(write_valid[g]),.store_index_o(write_index[g]),.store_data_o(write_data[g]),
            .store_accept_i(store_accept && command_channel_i==g),.store_pending_i(pending && pending_channel==g),
            .active_bank_i(bank_o[g]),.promote_o(promote[g]),.promote_accept_i(promoted[g]),.staging_locked_o(locked[g]),
            .image_ready_o(ready_o[g]),.bank_valid_o(bank_valid_o[g*2 +: 2]),
            .commit_i(commit_i[g]),.timeout_i(timeout_i[g*8 +: 8]),.flush_i(flush_i[g*2 +: 2]),
            .commit_accept_o(commit_accept_o[g]),.commit_reject_o(commit_reject_o[g]),.activation_fault_i(fault_i[g]),
            .active_valid_o(valid_o[g]),.error_o(error_o[g]),.capture_o(capture_o[g]),.timeout_o(timeout_o[g]),
            .initialize_o(init_o[g]),.success_o(success_o[g]),
            .execution_enable_i(execution_enable_i[g]),.safe_i(safe_i[g]),.launch_i(launch_i[g]),
            .tx_pop_i(tx_pop_i[g]),.rx_push_i(rx_push_i[g]),.pin_write_i(pin_write_i[g]),.instruction_invalid_o(instruction_invalid_o[g]),
            .launch_from_fifo_i(from_fifo_i[g]),.launch_data_i(launch_data_i[g*32 +: 32]),.width_i(selected_width),
            .lsb_first_i(selected_lsb),.count_i(selected_count),.first_delay_i(selected_delay),.period_i(selected_period),
            .launch_accept_o(launch_accept_o[g]),.tx_pop_accept_o(tx_pop_accept_o[g]),.tx_pop_data_o(tx_pop_data_o[g*8 +: 8]),
            .rx_push_data_i(rx_push_data_i[g*8 +: 8]),.rx_push_accept_o(rx_push_accept_o[g]),
            .pin_mask_i(4'hf),.pin_data_i(pin_data_i[g*4 +: 4]),.pin_oe_i(pin_oe_i[g*4 +: 4]),.pin_open_drain_i(4'b0),
            .pin_write_accept_o(pin_write_accept_o[g]),.serial_i(serial_i[g]),.synchronized_levels_i(synchronized_levels_i[g*4 +: 4]),
            .asynchronous_levels_i(asynchronous_levels_i[g*4 +: 4]),.input_ready_o(input_ready_o[g]),
            .rising_o(rising_o[g*4 +: 4]),.falling_o(falling_o[g*4 +: 4]),
            .event_accept_o(event_accept_o[g]),.done_o(done_o[g]),.runtime_active_o(active_o[g]),
            .shift_tx_o(shift_tx_o[g*32 +: 32]),.shift_rx_o(shift_rx_o[g*32 +: 32]),
            .pin_data_o(pin_data_o[g*4 +: 4]),.pin_oe_o(pin_oe_o[g*4 +: 4]),
            .host_tx_push_i(host_tx_push_i[g]),.host_tx_data_i(host_tx_data_i[g*8 +: 8]),
            .host_tx_accept_o(host_tx_accept_o[g]),.host_tx_retry_o(host_tx_retry_o[g]),.host_tx_block_o(),
            .host_rx_pop_i(host_rx_pop_i[g]),.host_rx_data_o(host_rx_data_o[g*8 +: 8]),
            .host_rx_accept_o(host_rx_accept_o[g]),.host_rx_retry_o(host_rx_retry_o[g]),.host_rx_block_o(),
            .tx_count_o(tx_count_o[g*3 +: 3]),.rx_count_o(rx_count_o[g*3 +: 3]),
            .receive_only_i(1'b0),.input_levels_o(),.paired_i(1'b0)
        );
    end endgenerate
`ifndef SYNTHESIS
    initial if(CONFIG_WORDS!=0 && CONFIG_WORDS!=4) $fatal(1,"Fixture supports program-only or four-word development tail");
`endif
endmodule
