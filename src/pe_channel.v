`timescale 1ns/1ps
// Event-interface channel assembly. Sequencing, banked configuration and SPI
// framing are external to this module. Its four-pin group is permanently local.
module pe_channel #(
    parameter integer CHANNEL_ID=0, IMAGE_WORDS=32,
    parameter integer INDEX_WIDTH=$clog2(IMAGE_WORDS+1),
    parameter integer DIV_WIDTH=16, WATCHDOG_WIDTH=16,
    parameter integer INPUT_SYNC=0, SERIAL_INPUT_PIN=0, ALLOW_RX_ONLY=0, ALLOW_PAIRED=0,
    parameter integer FIFO_DEPTH=4, TENTATIVE=0, ONE_REQUEST=0, STEADY_CONFIG=0, FW=$clog2(FIFO_DEPTH)+1
) (
    input wire clk_i, input wire reset_n_i,
    // Development loader commands and private-store connection.
    input wire load_command_i, input wire [1:0] load_operation_i, input wire load_bank_i,
    input wire [INDEX_WIDTH-1:0] load_index_i, input wire [15:0] load_data_i,
    input wire [15:0] load_tag_i, input wire [15:0] load_crc_i,
    output wire load_accept_o, output wire load_reject_o, output wire load_retry_o,
    output wire store_write_o, output wire [INDEX_WIDTH-1:0] store_index_o,
    output wire [15:0] store_data_o, input wire store_accept_i, input wire store_pending_i,
    input wire active_bank_i, output wire promote_o, input wire promote_accept_i,
    input wire second_running_i, output wire halves_match_o,  // see pe_image_loader
    output wire staging_locked_o, output wire image_ready_o, output wire [1:0] bank_valid_o,
    input wire commit_i, input wire [WATCHDOG_WIDTH-1:0] timeout_i, input wire [1:0] flush_i,
    input wire keep_i,                // on timeout keep the old program running
    output wire commit_accept_o, output wire commit_reject_o,
    input wire activation_fault_i,
    output wire active_valid_o, output wire error_o, output wire capture_o,
    output wire timeout_o, output wire initialize_o, output wire success_o,
    // Exactly one offered instruction action. Multi-action requests fail closed.
    input wire execution_enable_i, input wire safe_i, input wire launch_i,
    input wire tx_pop_i, input wire rx_push_i, input wire pin_write_i,
    output wire instruction_invalid_o,
    input wire launch_from_fifo_i, input wire [31:0] launch_data_i,
    input wire [1:0] width_i, input wire lsb_first_i, input wire [5:0] count_i,
    input wire [DIV_WIDTH-1:0] first_delay_i, input wire [DIV_WIDTH-1:0] period_i,
    output wire launch_accept_o, output wire tx_pop_accept_o, output wire [7:0] tx_pop_data_o,
    input wire [7:0] rx_push_data_i, output wire rx_push_accept_o,
    input wire [3:0] pin_mask_i, input wire [3:0] pin_data_i,
    input wire [3:0] pin_oe_i, input wire [3:0] pin_open_drain_i,
    output wire pin_write_accept_o,
    // Provisional routes: serial TX on local pin 0; paired mode uses pin 0
    // data out, pin 1 alternating clock and pin 2 data in. All outputs push-pull.
    input wire serial_i, input wire [3:0] synchronized_levels_i,
    // Optional pad-input path. In INPUT_SYNC=1 mode the two inputs above are
    // ignored; serial RX uses the selected local synchronized pin.
    input wire [3:0] asynchronous_levels_i, output wire input_ready_o,
    output wire [3:0] rising_o, output wire [3:0] falling_o,
    output wire event_accept_o, output wire done_o, output wire runtime_active_o,
    output wire [31:0] shift_tx_o, output wire [31:0] shift_rx_o,
    output wire [3:0] pin_data_o, output wire [3:0] pin_oe_o,
    // Byte queues use separate host events; SPI response encoding remains external.
    input wire host_tx_push_i, input wire [7:0] host_tx_data_i,
    output wire host_tx_accept_o, output wire host_tx_retry_o, output wire host_tx_block_o,
    input wire host_rx_pop_i, output wire [7:0] host_rx_data_o,
    output wire host_rx_accept_o, output wire host_rx_retry_o, output wire host_rx_block_o,
    output wire [FW-1:0] tx_count_o, output wire [FW-1:0] rx_count_o,
    // Sequencer observations; grants remain owned by activation. The launch
    // mode inputs are ignored unless their ALLOW_* parameter is set. The
    // programmable caller offers mutually exclusive receive-only/paired modes.
    output wire safe_accept_o, output wire execution_allowed_o,
    output wire [3:0] input_levels_o,
    input wire receive_only_i,
    input wire paired_i,
    output wire [15:0] resident_tag_o,
    output wire update_pending_o,
    input wire host_tx_clear_i, tx_tentative_i, tx_keep_i, tx_rewind_i,
    input wire rx_tentative_i, rx_keep_i, rx_drop_i,
    input wire timer_stop_i,          // accepted by the sequencer already
    input wire line_busy_i,           // this channel's packet is still being sent
    output wire tx_any_o, tx_packet_o, rx_empty_o, rx_lost_o,
    input wire host_tx_hide_i, host_tx_show_i, counted_i,   // long queues only
    output wire tx_start_o, output wire [2:0] rx_ready_o,
    output wire mem_read_o, mem_write_o, output wire [FW-1:0] mem_address_o,
    output wire [7:0] mem_data_o, input wire [7:0] mem_data_i
);
    wire [4:0] requests={pin_write_i,rx_push_i,tx_pop_i,launch_i,safe_i};
    // The sequencer can only ask for one thing at a time (formal/prefetch_fv.sv), and says so
    // with ONE_REQUEST. The check would otherwise sit in the path of every instruction.
    wire single_action=(ONE_REQUEST!=0) || (requests & (requests-5'd1))==0;
    assign instruction_invalid_o=reset_n_i && !single_action;
    wire tx_ready, rx_ready, launch_effect, event_effect, instruction_allow, autonomous_allow;
    wire quiescent, abort_update, pin_hold, serial;
    wire resident_valid;
    wire stopped, cancel;
    assign timeout_o=stopped || cancel;  // error_o tells them apart
    wire [15:0] ready_tag, resident_tag;
    assign resident_tag_o=resident_tag;
    wire [7:0] fifo_tx_data;
    wire fifo_tx_accept, pin_request;
    wire [3:0] observed_levels;
    wire observed_serial;
    reg receive_only_q;
    wire paired,phase;
    wire paired_request=(ALLOW_PAIRED!=0) ? paired_i : 1'b0;
    wire paired_launch=launch_accept_o && paired_request;
    wire [31:0] offered_tx=launch_from_fifo_i ? {24'b0,fifo_tx_data} : launch_data_i;
    wire first_serial=lsb_first_i ? offered_tx[0] :
        ((width_i==0) ? offered_tx[7] : ((width_i==1) ? offered_tx[15] : offered_tx[31]));
    assign input_levels_o=observed_levels;
    wire pin_event=event_accept_o && !receive_only_q;
    always @(posedge clk_i or negedge reset_n_i) begin
        if(!reset_n_i) receive_only_q<=0;
        else if(initialize_o) receive_only_q<=0;
        else if(launch_accept_o) receive_only_q<=(ALLOW_RX_ONLY!=0) ? receive_only_i : 1'b0;
    end
    generate if(INPUT_SYNC!=0) begin: pad_inputs
        pe_input_sync inputs (
            .clk_i(clk_i),.reset_n_i(reset_n_i),.asynchronous_i(asynchronous_levels_i),
            .rearm_i(!active_valid_o || initialize_o),.levels_o(observed_levels),.ready_o(input_ready_o)
        );
        assign observed_serial=observed_levels[paired ? 2 : SERIAL_INPUT_PIN];
    end else begin: supplied_inputs
        assign observed_levels=synchronized_levels_i;
        assign observed_serial=paired ? observed_levels[2] : serial_i;
        assign input_ready_o=reset_n_i;
    end endgenerate
    wire fifo_launch=launch_i && single_action && launch_from_fifo_i;
    // Do not permit a direct pin write to collide with an autonomous event.
    assign pin_request=pin_write_i && single_action && !event_effect;
    assign pin_write_accept_o=pin_request && instruction_allow;
    assign tx_pop_accept_o=fifo_tx_accept && tx_pop_i && single_action;
    assign tx_pop_data_o=tx_pop_accept_o ? fifo_tx_data : 8'b0;

    pe_image_loader #(.CHANNEL_ID(CHANNEL_ID),.IMAGE_WORDS(IMAGE_WORDS),.INDEX_WIDTH(INDEX_WIDTH)) loader (
        .clk_i(clk_i),.reset_n_i(reset_n_i),.active_bank_i(active_bank_i),.staging_locked_i(staging_locked_o),
        .commit_accept_i(commit_accept_o),.cancel_i(cancel),.store_pending_i(store_pending_i),
        .second_running_i(second_running_i),.halves_match_o(halves_match_o),
        .command_i(load_command_i),.operation_i(load_operation_i),.command_bank_i(load_bank_i),
        .word_index_i(load_index_i),.word_data_i(load_data_i),.image_tag_i(load_tag_i),.expected_crc_i(load_crc_i),
        .command_accept_o(load_accept_o),.command_reject_o(load_reject_o),.command_retry_o(load_retry_o),
        .write_valid_o(store_write_o),.write_index_o(store_index_o),.write_data_o(store_data_o),.write_accept_i(store_accept_i),
        .image_ready_o(image_ready_o),.ready_tag_o(ready_tag),.resident_valid_o(resident_valid),.resident_tag_o(resident_tag),
        .bank_valid_o(bank_valid_o),.loading_o(),.failed_o(),.words_accepted_o(),.crc_o()
    );
    pe_activation #(.WATCHDOG_WIDTH(WATCHDOG_WIDTH)) control (
        .clk_i(clk_i),.reset_n_i(reset_n_i),.execution_enable_i(execution_enable_i),.quiescent_i(quiescent && !line_busy_i),
        .safe_request_i(safe_i && single_action),
        .instruction_effect_i(launch_effect || (tx_pop_i && single_action && tx_ready) ||
                             (rx_push_i && single_action && rx_ready) || pin_request),
        .autonomous_effect_i(event_effect),.revoke_i(tx_keep_i || rx_keep_i),.instruction_effect_accept_o(),
        .instruction_permit_o(instruction_allow),
        .autonomous_effect_accept_o(autonomous_allow),.safe_accept_o(safe_accept_o),.execution_allowed_o(execution_allowed_o),
        .commit_i(commit_i),.image_ready_i(image_ready_o),.timeout_i(timeout_i),.keep_i(keep_i),.expected_tag_i(ready_tag),
        .commit_accept_o(commit_accept_o),.commit_reject_o(commit_reject_o),
        .active_bank_i(active_bank_i),.promote_o(promote_o),.promote_accept_i(promote_accept_i),.staging_locked_o(staging_locked_o),
        .resident_valid_i(resident_valid),.resident_tag_i(resident_tag),.activation_fault_i(activation_fault_i),
        .initialize_o(initialize_o),.activation_success_o(success_o),.activation_abort_o(abort_update),
        .boundary_capture_o(capture_o),.timeout_o(stopped),.cancel_o(cancel),.pin_hold_o(pin_hold),.active_valid_o(active_valid_o),
        .safe_o(),.drain_o(),.held_o(),.error_o(error_o),.target_bank_o(),.expected_tag_o()
    );
    pe_transfer_engine #(.DIV_WIDTH(DIV_WIDTH),.ALLOW_PAIRED(ALLOW_PAIRED),.STEADY_CONFIG(STEADY_CONFIG)) runtime (
        .clk_i(clk_i),.reset_n_i(reset_n_i),.initialize_i(initialize_o),.stop_i(timer_stop_i),.hold_i(!active_valid_o || !input_ready_o),.timer_enable_i(1'b1),
        .launch_i(launch_i && single_action && input_ready_o && (!launch_from_fifo_i || tx_ready)),.instruction_allow_i(instruction_allow),
        .first_delay_i(first_delay_i),.period_i(period_i),.count_i(count_i),.width_i(width_i),.lsb_first_i(lsb_first_i),
        .tx_data_i(offered_tx),.serial_i(observed_serial),
        .launch_ready_o(),.launch_effect_o(launch_effect),.launch_accept_o(launch_accept_o),.launch_invalid_o(),
        .event_effect_o(event_effect),.autonomous_allow_i(autonomous_allow),.event_accept_o(event_accept_o),.done_o(done_o),
        .quiescent_o(quiescent),.active_o(runtime_active_o),.serial_o(serial),.tx_data_o(shift_tx_o),.rx_data_o(shift_rx_o),
        .delay_remaining_o(),.count_remaining_o(),.levels_i(observed_levels),.rising_o(rising_o),.falling_o(falling_o),
        .paired_i(paired_request),.paired_o(paired),.phase_o(phase)
    );
    pe_channel_queues #(.DEPTH(FIFO_DEPTH),.TENTATIVE(TENTATIVE)) queues (
        .clk_i(clk_i),.reset_n_i(reset_n_i),.commit_accept_i(commit_accept_o),.commit_flush_i(flush_i),.cancel_i(cancel),
        .activation_success_i(success_o),.activation_abort_i(abort_update),.update_pending_o(update_pending_o),.frozen_flush_o(),
        .activation_consumed_o(),.flush_applied_o(),
        .host_tx_push_i(host_tx_push_i),.host_tx_data_i(host_tx_data_i),.host_tx_accept_o(host_tx_accept_o),
        .host_tx_retry_flush_o(host_tx_retry_o),.host_tx_would_block_o(host_tx_block_o),
        .host_rx_pop_i(host_rx_pop_i),.host_rx_data_o(host_rx_data_o),.host_rx_accept_o(host_rx_accept_o),
        .host_rx_retry_flush_o(host_rx_retry_o),.host_rx_would_block_o(host_rx_block_o),
        .program_allow_i(instruction_allow),
        // FIFO removal is conditional on the ENTIRE accepted launch. No pop
        // when the engine is busy, its format is invalid, or capture wins.
        .program_tx_pop_i((tx_pop_i && single_action) || (fifo_launch && launch_accept_o)),
        .program_tx_ready_o(tx_ready),.program_tx_accept_o(fifo_tx_accept),.program_tx_data_o(fifo_tx_data),
        .program_rx_push_i(rx_push_i && single_action),.program_rx_data_i(rx_push_data_i),.program_rx_ready_o(rx_ready),
        .program_rx_accept_o(rx_push_accept_o),.tx_empty_o(),.tx_full_o(),.rx_empty_o(rx_empty_o),.rx_full_o(),
        .tx_count_o(tx_count_o),.rx_count_o(rx_count_o),
        .host_tx_clear_i(host_tx_clear_i),.program_running_i(execution_allowed_o && execution_enable_i),
        .program_tx_tentative_i(tx_tentative_i),.program_tx_keep_i(tx_keep_i),.program_tx_rewind_i(tx_rewind_i),
        .program_rx_tentative_i(rx_tentative_i),.program_rx_keep_i(rx_keep_i),.program_rx_drop_i(rx_drop_i),
        .tx_any_o(tx_any_o),.tx_packet_o(tx_packet_o),.rx_lost_o(rx_lost_o),
        .host_tx_hide_i(host_tx_hide_i),.host_tx_show_i(host_tx_show_i),.counted_i(counted_i),
        .tx_start_o(tx_start_o),.rx_ready_o(rx_ready_o),
        .mem_read_o(mem_read_o),.mem_write_o(mem_write_o),.mem_address_o(mem_address_o),
        .mem_data_o(mem_data_o),.mem_data_i(mem_data_i)
    );
    pe_pin_bank pins (
        .clk_i(clk_i),.reset_n_i(reset_n_i),.hold_i(pin_hold),.write_i(pin_event || paired_launch || pin_write_accept_o),
        // Paired transfers preload data/idle clock at launch, sample/advance
        // SHIFT on rising phase, then present the next bit on falling phase.
        .mask_i(paired_launch ? 4'b0011 : (pin_event ? (paired ? (phase ? 4'b0011 : 4'b0010) : 4'b0001) : pin_mask_i)),
        .data_i(paired_launch ? {3'b0,first_serial} : (pin_event ? (paired ? {2'b0,!phase,serial} : {3'b0,serial}) : pin_data_i)),
        .oe_i((paired_launch || (pin_event && paired)) ? 4'b0011 : (pin_event ? 4'b0001 : pin_oe_i)),
        .open_drain_i((pin_event || paired_launch) ? 4'b0 : pin_open_drain_i),
        .write_accept_o(),.data_o(pin_data_o),.oe_o(pin_oe_o)
    );
`ifndef SYNTHESIS
    initial if(SERIAL_INPUT_PIN<0 || SERIAL_INPUT_PIN>3) $fatal(1,"Serial input must belong to the local four-pin group");
`endif
endmodule
