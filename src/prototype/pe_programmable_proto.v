`timescale 1ns/1ps
// Two loaded instruction sequencers and the real private stores/channels.
// Development host interface only; no SPI frontend or board pin assignments.
module pe_programmable_proto #(
    parameter integer DEPTH=16, USE_LATCHES=0,
    parameter integer IW=$clog2(DEPTH+5),
    // EXTENDED adds the packet instructions, tentative queues and the line engine.
    parameter integer EXTENDED=0, FIFO_DEPTH=4, FW=$clog2(FIFO_DEPTH)+1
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
    input wire commit_keep_i,        // a commit that times out leaves the old program running
    input wire [1:0] host_tx_push_i,host_rx_pop_i,
    input wire [15:0] host_tx_data_i,
    output wire [1:0] host_tx_accept_o,host_tx_retry_o,host_rx_accept_o,host_rx_retry_o,
    output wire [15:0] host_rx_data_o,
    input wire [7:0] asynchronous_pins_i,
    output wire [7:0] pin_data_o,pin_oe_o,
    output wire [1:0] bank_o,ready_o,valid_o,error_o,seq_fault_o,commit_accept_o,commit_reject_o,
    output wire [1:0] capture_o,timeout_o,initialize_o,retire_o,
    output wire [11:0] pc_o,
    output wire [1:0] second_o,      // running the second half of a long program
    output wire [1:0] event_o,runtime_active_o,
    output wire [2*FW-1:0] tx_count_o,
    output wire [1:0] rx_drop_o,rx_overflow_o,
    output wire [2*FW-1:0] rx_count_o,
    output wire [31:0] resident_tag_o,
    output wire [1:0] update_pending_o,
    input wire [1:0] host_tx_clear_i,
    input wire line_config_i, input wire [3:0] line_index_i,
    output wire line_config_accept_o,
    output wire [7:0] line_status_o, // each channel: long low, underrun, busy, enabled
    // Long queues only: hidden bytes from the host, and what a command may move at once.
    input wire host_tx_hide_i, input wire [1:0] host_tx_show_i,
    output wire [1:0] tx_start_o, output wire [5:0] rx_ready_o
);
    wire [1:0] live={2{reset_n_i}} & channel_reset_n_i;
    wire [1:0] halves_match;
    wire [1:0] accept,reject,retry,write_valid,locked,promote,promoted;
    wire store_accept,pending,pending_channel;
    wire [IW-1:0] write_index[0:1];
    wire [15:0] write_data[0:1],instruction[0:1];
    localparam integer AW=(DEPTH>32) ? 6 : 5;
    wire [AW-1:0] ahead[0:1],ahead_bank_1[0:1],away[0:1];
    wire [15:0] ahead_data[0:1],away_data[0:1];
    wire [1:0] away_far;
    wire [63:0] config_words[0:1];
    assign load_accept_o=accept[command_channel_i];
    assign load_retry_o=retry[command_channel_i];
    assign load_reject_o=reject[command_channel_i] || (reset_n_i && command_i && !live[command_channel_i]);
    pe_image_store #(.PROGRAM_WORDS(DEPTH),.CONFIG_WORDS(4),.USE_LATCHES(USE_LATCHES)) store (
        .clk_i(clk_i),.reset_n_i(reset_n_i),.channel_reset_n_i(channel_reset_n_i),
        .write_valid_i(|write_valid),.write_channel_i(command_channel_i),
        .write_index_i(write_index[command_channel_i]),.write_data_i(write_data[command_channel_i]),
        .write_accept_o(store_accept),.write_reject_o(),.write_pending_o(pending),.pending_channel_o(pending_channel),
        .staging_locked_i(locked | second_o),.fetch_second_i(second_o),.promote_i(promote),.promote_accept_o(promoted),.active_bank_o(bank_o),
        .fetch_addr_0_i(ahead[0]),.fetch_addr_1_i(ahead[1]),
        .fetch_addr_0_bank_1_i(ahead_bank_1[0]),.fetch_addr_1_bank_1_i(ahead_bank_1[1]),
        .fetch_data_0_o(ahead_data[0]),.fetch_data_1_o(ahead_data[1]),
        .away_addr_0_i(away[0]),.away_addr_1_i(away[1]),.away_far_i(away_far),
        .away_data_0_o(away_data[0]),.away_data_1_o(away_data[1]),
        .config_0_o(config_words[0]),.config_1_o(config_words[1])
    );
    wire [1:0] line_accept;
    assign line_config_accept_o=line_accept[command_channel_i];
    // Outside the loop below, so that the layout can name each memory simply.
    wire [1:0] mem_read,mem_write;
    wire [2*FW-1:0] mem_address;
    wire [15:0] mem_write_data,mem_read_data;
    generate if(FIFO_DEPTH>64) begin: long_queues
        pe_queue_memory #(.AW(FW)) memory_0 (.clk_i(clk_i),.read_i(mem_read[0]),.write_i(mem_write[0]),
            .address_i(mem_address[0 +: FW]),.data_i(mem_write_data[7:0]),.data_o(mem_read_data[7:0]));
        pe_queue_memory #(.AW(FW)) memory_1 (.clk_i(clk_i),.read_i(mem_read[1]),.write_i(mem_write[1]),
            .address_i(mem_address[FW +: FW]),.data_i(mem_write_data[15:8]),.data_o(mem_read_data[15:8]));
    end else begin: short_queues
        assign mem_read_data=0;
    end endgenerate
    // A linked channel's received bytes go to the other channel's send queue. The host can then neither
    // read the one nor write the other: its commands find them empty and full.
    wire [1:0] link,link_take,link_put,rx_pop,tx_push,tx_push_accept,rx_pop_accept,tx_push_retry,rx_pop_retry,tx_start;
    wire [15:0] link_data,rx_pop_data;
    wire [5:0] rx_ready;
    assign host_rx_data_o=rx_pop_data;
    genvar g;
    generate for(g=0;g<2;g=g+1) begin: channels
        wire safe,pop,pin_write,launch,safe_accept,pop_accept,pin_accept,launch_accept,execution_allowed;
        wire [3:0] mask,pin_data,pin_oe;
        wire [5:0] count;
        wire [7:0] pop_data;
        wire [31:0] accumulator;
        wire timer_stop;
        wire push,push_accept,receive_only,input_ready,paired;
        wire [3:0] input_levels;
        wire [31:0] receive_data;
        wire pop_tentative,push_tentative,tx_keep,tx_rewind,rx_keep,rx_drop,tx_any,tx_packet,rx_empty,rx_lost;
        wire [3:0] bank_data,bank_oe;
        // Each channel has its own packet line engine.
        wire line_enabled,line_busy,line_underrun,line_long_low,line_pos,line_neg,line_oe;
        wire [31:0] match;
        wire counted,linked;
        wire check_new,check_take,check_drop,check_stuffed,check_good;
        wire [15:0] check_poly,check_init,check_residue,check_crc;
        wire [2:0] check_stuff;
        // This channel's receive queue to the other's send queue.
        if(EXTENDED!=0 && FIFO_DEPTH>64) begin: with_link
            assign link[g]=linked;
            pe_channel_link mover (
                .clk_i(clk_i),.reset_n_i(reset_n_i),.on_i(linked),.clear_i(host_tx_clear_i[1-g]),
                .ready_i(rx_ready[g*3 +: 3]!=0),.take_o(link_take[g]),.taken_i(linked && rx_pop_accept[g]),.data_i(rx_pop_data[g*8 +: 8]),
                .space_i(tx_start[1-g]),.put_o(link_put[1-g]),.put_done_i(linked && tx_push_accept[1-g]),.data_o(link_data[(1-g)*8 +: 8])
            );
        end else begin: no_link
            assign link[g]=0; assign link_take[g]=0; assign link_put[1-g]=0; assign link_data[(1-g)*8 +: 8]=0;
        end
        assign rx_pop[g]=link[g] ? link_take[g] : host_rx_pop_i[g];
        assign tx_push[g]=link[1-g] ? link_put[g] : host_tx_push_i[g];
        assign host_rx_accept_o[g]=rx_pop_accept[g] && !link[g];
        assign host_rx_retry_o[g]=rx_pop_retry[g] && !link[g];
        assign rx_ready_o[g*3 +: 3]=link[g] ? 3'd0 : rx_ready[g*3 +: 3];
        assign host_tx_accept_o[g]=tx_push_accept[g] && !link[1-g];
        assign host_tx_retry_o[g]=tx_push_retry[g] && !link[1-g];
        assign tx_start_o[g]=tx_start[g] && !link[1-g];
        wire put,line_end,line_end_crc,next,get,put_ready,end_ready,next_ready,get_ready,get_byte,get_end,line_good;
        wire [7:0] put_data,get_data;
        if(EXTENDED!=0) begin: line_engine
            pe_line_unit line (
                .clk_i(clk_i),.reset_n_i(reset_n_i),
                .config_write_i(line_config_i && command_channel_i==g),.config_index_i(line_index_i),.config_data_i(data_i),
                .config_accept_o(line_accept[g]),.enabled_o(line_enabled),.counted_o(counted),.link_o(linked),
                .check_poly_o(check_poly),.check_init_o(check_init),.check_residue_o(check_residue),.check_stuff_o(check_stuff),.long_low_o(line_long_low),.match_o(match),
                .channel_live_i(live[g]),.channel_init_i(initialize_o[g]),
                .put_i(put),.put_data_i(put_data),.put_ready_o(put_ready),
                .end_i(line_end),.end_crc_i(line_end_crc),.end_ready_o(end_ready),
                .next_i(next),.next_ready_o(next_ready),
                .get_i(get),.get_ready_o(get_ready),.get_byte_o(get_byte),.get_data_o(get_data),.get_end_o(get_end),
                .good_o(line_good),.underrun_o(line_underrun),.busy_o(line_busy),
                .levels_i(input_levels),.pins_i(asynchronous_pins_i[g*4 +: 4]),
                .pos_o(line_pos),.neg_o(line_neg),.oe_o(line_oe)
            );
            pe_bit_check check (
                .clk_i(clk_i),.reset_n_i(live[g]),.new_i(check_new),.take_i(check_take),.bit_i(accumulator[0]),
                .poly_i(check_poly),.init_i(check_init),.residue_i(check_residue),.stuff_i(check_stuff),
                .drop_o(check_drop),.stuffed_o(check_stuffed),.good_o(check_good),.crc_o(check_crc)
            );
        end else begin: no_line_engine
            assign {check_drop,check_stuffed,check_good,check_crc}=0;
            assign {check_poly,check_init,check_residue,check_stuff}=0;
            assign {line_enabled,line_busy,line_underrun,line_long_low,line_pos,line_neg,line_oe}=0;
            assign {put_ready,end_ready,next_ready,get_ready,get_byte,get_end,line_good,line_accept[g]}=0;
            assign counted=0; assign linked=0; assign match=0; assign get_data=0;
        end
        assign line_status_o[g*4 +: 4]={line_long_low,line_underrun,line_busy,line_enabled};
        // While it transmits, the line engine takes this channel's pins 0 and 1.
        assign pin_data_o[g*4 +: 4]=line_oe ? {bank_data[3:2],line_neg,line_pos} : bank_data;
        assign pin_oe_o[g*4 +: 4]=bank_oe | {2'b0,{2{line_oe}}};
        wire goes_away,return_far;
        wire [AW-1:0] return_to;
        wire [16:0] kind;
        pe_prefetch #(.AW(AW),.PROGRAM_WORDS(DEPTH),.EXTENDED(EXTENDED)) prefetch (
            .clk_i(clk_i),.reset_n_i(live[g]),.initialize_i(initialize_o[g]),
            .retire_i(retire_o[g]),.away_i(goes_away),.return_i(return_to),.return_far_i(return_far),.instruction_o(instruction[g]),.kind_o(kind),
            .ahead_o(ahead[g]),.ahead_bank_1_o(ahead_bank_1[g]),.ahead_data_i(ahead_data[g]),
            .away_o(away[g]),.away_far_o(away_far[g]),.away_data_i(away_data[g])
        );
        pe_seq_proto #(.PROGRAM_WORDS(DEPTH),.EXTENDED(EXTENDED),.DECODED(1)) sequencer (
            .clk_i(clk_i),.reset_n_i(live[g]),.initialize_i(initialize_o[g]),.active_valid_i(valid_o[g]),
            .enable_i(execution_enable_i[g]),.execution_allowed_i(execution_allowed),
            .instruction_i(instruction[g]),.kind_i(kind),.address_o(),.away_o(goes_away),.safe_o(safe),.pop_o(pop),.pin_o(pin_write),.launch_o(launch),
            .pin_mask_o(mask),.pin_data_o(pin_data),.pin_oe_o(pin_oe),.transfer_count_o(count),.accumulator_o(accumulator),
            .safe_accept_i(safe_accept),.pop_accept_i(pop_accept),.pin_accept_i(pin_accept),.launch_accept_i(launch_accept),
            .pop_data_i(pop_data),.runtime_active_i(runtime_active_o[g]),.retire_o(retire_o[g]),.fault_o(seq_fault_o[g]),.pc_o(pc_o[g*6 +: 6]),
            .push_o(push),.receive_only_o(receive_only),.push_accept_i(push_accept),.input_ready_i(input_ready),
            .paired_o(paired),
            .push_drop_o(rx_drop_o[g]),.push_overflow_o(rx_overflow_o[g]),
            .input_levels_i(input_levels),.receive_data_i(receive_data),.period_i(config_words[g][47:32]),
            .pop_tentative_o(pop_tentative),.push_tentative_o(push_tentative),
            .tx_keep_o(tx_keep),.tx_rewind_o(tx_rewind),.rx_keep_o(rx_keep),.rx_drop_o(rx_drop),.timer_stop_o(timer_stop),
            .tx_packet_i(tx_packet),.tx_any_i(tx_any),.rx_empty_i(rx_empty),.rx_lost_i(rx_lost),
            .line_present_i(line_enabled),.line_busy_i(line_busy),
            .line_put_o(put),.line_end_o(line_end),.line_next_o(next),.line_get_o(get),
            .line_end_crc_o(line_end_crc),.line_put_data_o(put_data),
            .line_put_ready_i(put_ready),.line_end_ready_i(end_ready),.line_next_ready_i(next_ready),.line_get_ready_i(get_ready),
            .line_get_byte_i(get_byte),.line_get_data_i(get_data),
            .line_get_end_i(get_end),.line_good_i(line_good),.line_underrun_i(line_underrun),.match_i(match),
            .check_new_o(check_new),.check_take_o(check_take),.check_drop_i(check_drop),.check_stuffed_i(check_stuffed),.check_good_i(check_good),.check_crc_i(check_crc),
            .halves_match_i(halves_match[g]),.second_o(second_o[g]),.return_o(return_to),.return_far_o(return_far)
        );
        pe_channel #(.CHANNEL_ID(g),.IMAGE_WORDS(DEPTH+4),.DIV_WIDTH(16),.WATCHDOG_WIDTH(16),.INPUT_SYNC(1),.ALLOW_RX_ONLY(1),.ALLOW_PAIRED(1),.FIFO_DEPTH(FIFO_DEPTH),.TENTATIVE(EXTENDED),.ONE_REQUEST(1),.STEADY_CONFIG(1)) channel (
            .clk_i(clk_i),.reset_n_i(live[g]),.load_command_i(command_i && command_channel_i==g),
            .load_operation_i(operation_i),.load_bank_i(command_bank_i),.load_index_i(index_i),
            .load_data_i(data_i),.load_tag_i(tag_i),.load_crc_i(crc_i),
            .load_accept_o(accept[g]),.load_reject_o(reject[g]),.load_retry_o(retry[g]),
            .store_write_o(write_valid[g]),.store_index_o(write_index[g]),.store_data_o(write_data[g]),
            .store_accept_i(store_accept && command_channel_i==g),.store_pending_i(pending && pending_channel==g),
            .active_bank_i(bank_o[g]),.promote_o(promote[g]),.promote_accept_i(promoted[g]),.staging_locked_o(locked[g]),
            .second_running_i(second_o[g]),.halves_match_o(halves_match[g]),
            .image_ready_o(ready_o[g]),.bank_valid_o(),.commit_i(commit_i[g]),.timeout_i(timeout_i[g*16 +: 16]),.flush_i(flush_i[g*2 +: 2]),.keep_i(commit_keep_i),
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
            .shift_tx_o(),.shift_rx_o(receive_data),.pin_data_o(bank_data),.pin_oe_o(bank_oe),
            .host_tx_push_i(tx_push[g]),.host_tx_data_i(link[1-g] ? link_data[g*8 +: 8] : host_tx_data_i[g*8 +: 8]),
            .host_tx_accept_o(tx_push_accept[g]),.host_tx_retry_o(tx_push_retry[g]),.host_tx_block_o(),
            .host_rx_pop_i(rx_pop[g]),.host_rx_data_o(rx_pop_data[g*8 +: 8]),
            .host_rx_accept_o(rx_pop_accept[g]),.host_rx_retry_o(rx_pop_retry[g]),.host_rx_block_o(),
            .tx_count_o(tx_count_o[g*FW +: FW]),.rx_count_o(rx_count_o[g*FW +: FW]),.safe_accept_o(safe_accept),.execution_allowed_o(execution_allowed),
            .resident_tag_o(resident_tag_o[g*16 +: 16]),.update_pending_o(update_pending_o[g]),
            .receive_only_i(receive_only),.input_levels_o(input_levels),.paired_i(paired),
            .host_tx_clear_i(host_tx_clear_i[g]),.tx_tentative_i(pop_tentative),.tx_keep_i(tx_keep),.tx_rewind_i(tx_rewind),
            .rx_tentative_i(push_tentative),.rx_keep_i(rx_keep),.rx_drop_i(rx_drop),.line_busy_i(line_busy),.timer_stop_i(timer_stop),
            .tx_any_o(tx_any),.tx_packet_o(tx_packet),.rx_empty_o(rx_empty),.rx_lost_o(rx_lost),
            .host_tx_hide_i(host_tx_hide_i && !link[1-g]),.host_tx_show_i(host_tx_show_i[g]),.counted_i(counted),
            .tx_start_o(tx_start[g]),.rx_ready_o(rx_ready[g*3 +: 3]),
            .mem_read_o(mem_read[g]),.mem_write_o(mem_write[g]),.mem_address_o(mem_address[g*FW +: FW]),
            .mem_data_o(mem_write_data[g*8 +: 8]),.mem_data_i(mem_read_data[g*8 +: 8])
        );
    end endgenerate
endmodule
