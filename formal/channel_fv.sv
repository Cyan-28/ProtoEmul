`timescale 1ns/1ps
// Formal harness for the assembled pe_channel. Rewritten 26 December 2026 after
// the original was lost; it is a new file, not a recovery of the old one.
//
// Claim: through load, activation, execution, swap, timeout and error, every
// program effect is accepted whole or not at all, none is accepted on the edge a
// swap is captured or times out, and queue levels always match a reference model.
//
// ASSUMPTIONS (complete list)
//   A1 the run starts in reset; reset is free afterwards.
//   A2 the store accepts every offered write and promotion at once, as the real
//      image store does for a live channel with an unlocked staging bank.
//   A3 keep, rewind and drop arrive one at a time, never with another action, and
//      only while execution is allowed, because the sequencer emits them from an
//      accepted instruction.
// Everything else is unconstrained, including illegal combinations of requests.
// Small widths shorten the run; results are bounded to the depth in channel.sby.
module channel_fv #(parameter integer TENTATIVE = 0) (input wire clk, input wire reset_n);
    (* anyseq *) wire load_command, load_bank, commit, enable;
    (* anyseq *) wire [1:0] load_operation, flush, width;
    (* anyseq *) wire load_index;
    (* anyseq *) wire [15:0] load_data, load_tag, load_crc;
    (* anyseq *) wire [2:0] timeout, first_delay, period;
    (* anyseq *) wire safe, launch, pop, push, pin_write, from_fifo, lsb_first, rx_only, paired;
    (* anyseq *) wire [31:0] launch_data;
    (* anyseq *) wire [5:0] count;
    (* anyseq *) wire [7:0] push_data, host_data;
    (* anyseq *) wire [3:0] mask, data, oe, od, levels;
    (* anyseq *) wire line_busy, stop;
    (* anyseq *) wire host_push, host_pop, host_clear;
    (* anyseq *) wire pop_tent, push_tent, tx_keep, tx_rewind, rx_keep, rx_drop;

    wire store_write, promote, commit_accept, capture, timed_out, initialize, success, valid, error;
    wire launch_accept, pop_accept, push_accept, pin_accept, event_accept, safe_accept, allowed, active, invalid;
    wire host_push_accept, host_pop_accept, pending, any, packet, rx_empty, lost;
    wire [3:0] pin_data, pin_oe;
    wire [1:0] tx_count, rx_count;
    reg bank = 0;
    always @(posedge clk or negedge reset_n)
        if (!reset_n) bank <= 0; else if (promote) bank <= !bank;            // A2

    pe_channel #(.IMAGE_WORDS(1), .DIV_WIDTH(3), .WATCHDOG_WIDTH(3), .INPUT_SYNC(0),
                 .ALLOW_RX_ONLY(1), .ALLOW_PAIRED(1), .FIFO_DEPTH(2), .TENTATIVE(TENTATIVE)) dut (.keep_i(1'b0), .second_running_i(1'b0), .halves_match_o(), 
        .clk_i(clk), .reset_n_i(reset_n),
        .load_command_i(load_command), .load_operation_i(load_operation), .load_bank_i(load_bank),
        .load_index_i(load_index), .load_data_i(load_data), .load_tag_i(load_tag), .load_crc_i(load_crc),
        .load_accept_o(), .load_reject_o(), .load_retry_o(),
        .store_write_o(store_write), .store_index_o(), .store_data_o(),
        .store_accept_i(store_write), .store_pending_i(1'b0),
        .active_bank_i(bank), .promote_o(promote), .promote_accept_i(promote),
        .staging_locked_o(), .image_ready_o(), .bank_valid_o(),
        .commit_i(commit), .timeout_i(timeout), .flush_i(flush),
        .commit_accept_o(commit_accept), .commit_reject_o(), .activation_fault_i(1'b0),
        .active_valid_o(valid), .error_o(error), .capture_o(capture), .timeout_o(timed_out),
        .initialize_o(initialize), .success_o(success),
        .execution_enable_i(enable), .safe_i(safe), .launch_i(launch), .tx_pop_i(pop),
        .rx_push_i(push), .pin_write_i(pin_write), .instruction_invalid_o(invalid),
        .launch_from_fifo_i(from_fifo), .launch_data_i(launch_data), .width_i(width),
        .lsb_first_i(lsb_first), .count_i(count), .first_delay_i(first_delay), .period_i(period),
        .launch_accept_o(launch_accept), .tx_pop_accept_o(pop_accept), .tx_pop_data_o(),
        .rx_push_data_i(push_data), .rx_push_accept_o(push_accept),
        .pin_mask_i(mask), .pin_data_i(data), .pin_oe_i(oe), .pin_open_drain_i(od),
        .pin_write_accept_o(pin_accept), .serial_i(levels[0]), .synchronized_levels_i(levels),
        .asynchronous_levels_i(4'b0), .input_ready_o(), .rising_o(), .falling_o(),
        .event_accept_o(event_accept), .done_o(), .runtime_active_o(active), .shift_tx_o(), .shift_rx_o(),
        .pin_data_o(pin_data), .pin_oe_o(pin_oe),
        .host_tx_push_i(host_push), .host_tx_data_i(host_data), .host_tx_accept_o(host_push_accept),
        .host_tx_retry_o(), .host_tx_block_o(),
        .host_rx_pop_i(host_pop), .host_rx_data_o(), .host_rx_accept_o(host_pop_accept),
        .host_rx_retry_o(), .host_rx_block_o(),
        .tx_count_o(tx_count), .rx_count_o(rx_count),
        .safe_accept_o(safe_accept), .execution_allowed_o(allowed), .input_levels_o(),
        .receive_only_i(rx_only), .paired_i(paired), .resident_tag_o(), .update_pending_o(pending),
        .host_tx_clear_i(host_clear), .tx_tentative_i(pop_tent), .tx_keep_i(tx_keep), .tx_rewind_i(tx_rewind),
        .rx_tentative_i(push_tent), .rx_keep_i(rx_keep), .rx_drop_i(rx_drop), .line_busy_i(line_busy), .timer_stop_i(stop),
        .tx_any_o(any), .tx_packet_o(packet), .rx_empty_o(rx_empty), .rx_lost_o(lost)
    );

    wire [4:0] asked = {safe, launch, pop, push, pin_write};
    wire [3:0] undo = {tx_keep, tx_rewind, rx_keep, rx_drop};
    wire multiple = (asked & (asked - 5'd1)) != 0;
    wire effect = launch_accept || pop_accept || push_accept || pin_accept || event_accept;
    wire fifo_launch = launch_accept && from_fifo;
    wire taken = pop_accept || fifo_launch;

    reg past = 0;
    always @(posedge clk) begin
        past <= 1;
        if (!past) assume (!reset_n);                                         // A1
        assume ((undo & (undo - 4'd1)) == 0);                                 // A3
        if (undo != 0) assume (asked == 0 && allowed);
    end

    // ---- reference queue levels, from the documented queue rules ----
    // t_left: bytes the program can still take.  t_used: space still occupied.
    // r_shown: bytes the host can see.  r_used: those plus tentative ones.
    reg [2:0] t_left = 0, t_used = 0, r_shown = 0, r_used = 0;
    reg [1:0] flush_q = 0;
    reg armed = 0;
    wire consumed = armed && success;
    wire clear = (TENTATIVE != 0) && host_clear;
    wire tentative_pop = (TENTATIVE != 0) && pop_tent;
    wire tentative_push = (TENTATIVE != 0) && push_tent;
    wire [2:0] t_left_next = t_left + host_push_accept - taken;
    wire [2:0] t_used_next = t_used + host_push_accept;
    wire [2:0] r_used_next = r_used + push_accept - host_pop_accept;
    wire [2:0] r_shown_next = r_shown - host_pop_accept;
    always @(posedge clk or negedge reset_n) begin
        if (!reset_n) begin
            t_left <= 0; t_used <= 0; r_shown <= 0; r_used <= 0; flush_q <= 0; armed <= 0;
        end else begin
            if (commit_accept) begin armed <= 1; flush_q <= flush; end
            else if (consumed || error) armed <= 0;
            if (clear || (consumed && flush_q[0])) begin t_left <= 0; t_used <= 0; end
            else if (TENTATIVE != 0 && (tx_rewind || consumed)) begin
                t_left <= t_used_next; t_used <= t_used_next;
            end else begin
                t_left <= t_left_next;
                t_used <= (tx_keep || (taken && !tentative_pop) || TENTATIVE == 0) ? t_left_next : t_used_next;
            end
            if (consumed && flush_q[1]) begin r_shown <= 0; r_used <= 0; end
            else if (TENTATIVE != 0 && (rx_drop || consumed)) begin
                r_shown <= r_shown_next; r_used <= r_shown_next;
            end else begin
                r_used <= r_used_next;
                r_shown <= (rx_keep || (push_accept && !tentative_push)) ? r_used_next : r_shown_next;
            end
        end
    end

    reg lost_ref = 0;
    always @(posedge clk or negedge reset_n)
        if (!reset_n) lost_ref <= 0;
        else if (rx_keep || rx_drop || consumed || (push_accept && !tentative_push)) lost_ref <= 0;
        else if (push && !multiple && enable && allowed && tentative_push && !push_accept) lost_ref <= 1;

    // ---- properties ----
    reg launched = 0;
    always @(posedge clk or negedge reset_n)
        if (!reset_n) launched <= 0; else launched <= launch_accept;
    reg [1:0] stopped = 0;
    always @(posedge clk or negedge reset_n)
        if (!reset_n) stopped <= 0; else stopped <= {stopped[0], stop && active};
    reg was_live = 0, was_frozen = 0, was_capture = 0;
    reg [7:0] pins_before = 0;
    always @(posedge clk) begin
        was_live <= reset_n;
        was_frozen <= capture || timed_out || !valid;
        was_capture <= reset_n && (capture || timed_out);
        pins_before <= {pin_data, pin_oe};
        if (past && reset_n) begin
            // Levels match the reference, so a launch and its queue byte are one event.
            queue_tx: assert (tx_count == t_used);
            queue_rx: assert (rx_count == r_shown);
            queue_any: assert (any == (t_left != 0));
            queue_empty: assert (rx_empty == (r_shown == 0));
            // Nothing is accepted that was not asked for, alone.
            only_asked: assert ((!launch_accept || launch) && (!pop_accept || pop) &&
                                (!push_accept || push) && (!pin_accept || pin_write) && (!safe_accept || safe));
            all_or_none: assert (!multiple || !(launch_accept || pop_accept || push_accept || pin_accept || safe_accept));
            says_invalid: assert (invalid == multiple);
            // A tentative byte that did not fit marks its group; only ending the group clears it.
            if (TENTATIVE != 0) group_lost: assert (lost == lost_ref);
            real_byte: assert (!taken || t_left != 0);
            // The swap edge vetoes every old effect, and swaps only an idle channel.
            swap_veto: assert (!(capture || timed_out) || !effect);
            swap_idle: assert (!(capture && valid) || !active);
            // A stopped transfer is over two clocks later, before anything new can start.
            if (launched) launch_runs: assert (active);  // an accepted transfer is never lost
            if (stopped[1]) stop_ends: assert (!active);
            swap_line: assert (!(capture && valid) || !line_busy);
            needs_program: assert (!(effect || safe_accept || allowed) || valid);
            needs_enable: assert (enable || !(launch_accept || pop_accept || push_accept || pin_accept));
            if (was_live && was_capture) swap_stops: assert (!valid);
            // No program, or one being replaced: the pins keep their last state.
            if (was_live && was_frozen) pins_held: assert ({pin_data, pin_oe} == pins_before);
        end
        if (past && !reset_n) in_reset: assert (pin_oe == 0 && tx_count == 0 && rx_count == 0 && !effect && !valid);
    end

    // ---- each situation above must be reachable ----
    reg swapped = 0;
    always @(posedge clk or negedge reset_n)
        if (!reset_n) swapped <= 0; else if (success && was_run) swapped <= 1;
    reg was_run = 0;
    always @(posedge clk or negedge reset_n)
        if (!reset_n) was_run <= 0; else if (effect) was_run <= 1;
    always @(posedge clk) if (past && reset_n) begin
        c_fifo_launch: cover (fifo_launch);
        c_stop: cover (stopped[1] && launch_accept);
        c_event: cover (event_accept && !rx_only);
        c_push: cover (push_accept);
        c_pin: cover (pin_accept && pin_oe != 0);
        c_swap: cover (swapped && launch_accept);
        c_veto: cover (capture && valid && launch);
        c_timeout: cover (timed_out && valid);
        c_flush: cover (consumed && flush_q[0] && t_used != 0);
        c_carry: cover (consumed && !flush_q[0] && t_used != 0);
        if (TENTATIVE != 0) begin
            c_rewind: cover (tx_rewind && t_left != t_used);
            c_drop: cover (rx_drop && r_used != r_shown);
            c_undone: cover (consumed && !flush_q[0] && t_left != t_used);
            c_lost: cover (lost);
        end
    end
endmodule
