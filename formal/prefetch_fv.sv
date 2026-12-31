`timescale 1ns/1ps
// The instruction held by pe_prefetch is always the word at the program counter of the real
// sequencer, for every program, jump, skip, crossing to the other half, and program change.
// So splitting the fetch from the execution changes no instruction's meaning or timing.
//
// Both program banks are modelled word for word and start with free contents.
//
// ASSUMPTIONS, each proved elsewhere:
//   - only the inactive bank is written, and not while a long program uses it or could jump
//     to it (long_program_fv);
//   - after the active bank changes, the program is started again before it runs, and it does
//     not run in the clock after that start (activation_fv).
module prefetch_fv #(parameter integer WORDS = 56) (input wire clk, input wire reset_n);
    localparam integer AW = (WORDS > 32) ? 6 : 5;
    (* anyseq *) wire init, valid, enable, allowed, running, halves;
    (* anyseq *) wire safe_ok, pop_ok, pin_ok, launch_ok, push_ok, in_ready;
    (* anyseq *) wire [7:0] pop_data, get_data;
    (* anyseq *) wire [3:0] levels;
    (* anyseq *) wire [31:0] rx_data, match;
    (* anyseq *) wire [15:0] period;
    (* anyseq *) wire packet, any, rx_empty, lost, mine, busy;
    (* anyseq *) wire put_ok, end_ok, next_ok, get_ok, got_byte, got_end, good, underrun;
    (* anyseq *) wire promote, write;
    (* anyseq *) wire [AW-1:0] write_addr;
    (* anyseq *) wire [15:0] write_data;

    reg [15:0] bank_0 [0:WORDS-1];
    reg [15:0] bank_1 [0:WORDS-1];
    reg active = 0, stale = 1, started_last = 0;
    wire second, retire, away, far;
    wire [5:0] pc;
    wire [15:0] ins;
    wire [4:0] asks;
    wire [16:0] kind, kind_now;
    pe_decode #(.PROGRAM_WORDS(WORDS), .EXTENDED(1)) now (.word_i(ins), .kind_o(kind_now));
    wire [AW-1:0] ahead, ahead_1, other, return_to;
    wire return_far;
    function [15:0] word(input which, input [AW-1:0] at);
        word = (at >= WORDS) ? 16'b0 : which ? bank_1[at] : bank_0[at];
    endfunction
    // Each bank is addressed by its own copy, as in pe_program_store_local.
    wire here = active ^ second;
    wire [15:0] ahead_data = here ? word(1, ahead_1) : word(0, ahead);
    wire [15:0] other_data = word(here ^ far, other);

    (* anyseq *) wire dropped, stuffed, checked;
    pe_prefetch #(.AW(AW), .PROGRAM_WORDS(WORDS), .EXTENDED(1)) dut (.clk_i(clk), .reset_n_i(reset_n), .initialize_i(init),
        .retire_i(retire), .away_i(away), .return_i(return_to), .return_far_i(return_far), .instruction_o(ins), .kind_o(kind),
        .ahead_o(ahead), .ahead_bank_1_o(ahead_1), .ahead_data_i(ahead_data),
        .away_o(other), .away_far_o(far), .away_data_i(other_data));
    pe_seq_proto #(.PROGRAM_WORDS(WORDS), .EXTENDED(1), .DECODED(1)) sequencer (
        .clk_i(clk), .reset_n_i(reset_n), .initialize_i(init), .active_valid_i(valid), .enable_i(enable),
        .execution_allowed_i(allowed), .instruction_i(ins), .kind_i(kind), .address_o(), .away_o(away),
        .safe_o(asks[0]), .pop_o(asks[1]), .pin_o(asks[2]), .launch_o(asks[3]), .push_o(asks[4]),
        .receive_only_o(), .paired_o(), .pin_mask_o(), .pin_data_o(), .pin_oe_o(), .transfer_count_o(),
        .accumulator_o(), .safe_accept_i(safe_ok), .pop_accept_i(pop_ok), .pin_accept_i(pin_ok),
        .launch_accept_i(launch_ok), .pop_data_i(pop_data), .runtime_active_i(running),
        .push_accept_i(push_ok), .input_ready_i(in_ready), .input_levels_i(levels), .receive_data_i(rx_data),
        .period_i(period), .retire_o(retire), .fault_o(), .push_drop_o(), .push_overflow_o(), .pc_o(pc),
        .pop_tentative_o(), .push_tentative_o(), .tx_keep_o(), .tx_rewind_o(),
        .rx_keep_o(), .rx_drop_o(), .timer_stop_o(), .tx_packet_i(packet), .tx_any_i(any), .rx_empty_i(rx_empty),
        .rx_lost_i(lost), .line_present_i(mine), .line_busy_i(busy),
        .line_put_o(), .line_end_o(), .line_next_o(), .line_get_o(), .line_end_crc_o(),
        .line_put_data_o(), .line_put_ready_i(put_ok), .line_end_ready_i(end_ok),
        .line_next_ready_i(next_ok), .line_get_ready_i(get_ok), .line_get_byte_i(got_byte),
        .line_get_data_i(get_data), .line_get_end_i(got_end), .line_good_i(good), .line_underrun_i(underrun),
        .match_i(match), .check_new_o(), .check_take_o(), .check_drop_i(dropped), .check_stuffed_i(stuffed), .check_good_i(checked),
        .check_crc_i(16'b0), .halves_match_i(halves), .second_o(second), .return_o(return_to), .return_far_o(return_far));

    always @(posedge clk) if (write) begin
        if (active) bank_0[write_addr] <= write_data; else bank_1[write_addr] <= write_data;
    end
    always @(posedge clk or negedge reset_n)
        if (!reset_n) begin active <= 0; stale <= 1; started_last <= 0; end
        else begin
            if (promote) active <= !active;
            stale <= promote || (stale && !init);
            started_last <= init;
        end
    always @* begin
        if (write) assume (write_addr < WORDS && !second && !halves && !promote);
        if (allowed) assume (!stale && !started_last && !init && !promote);
        if (promote) assume (!init);
    end

    reg past = 0;
    always @(posedge clk) begin
        past <= 1;
        if (!past) assume (!reset_n);
        if (past && reset_n) begin
            copies_agree: assert (ahead_1 == ahead);
            if (!stale && !started_last) begin
                held_word: assert (ins == word(here, pc[AW-1:0]));
                one_request: assert ((asks & (asks - 1'b1)) == 0);  // pe_channel ONE_REQUEST
                sorted: assert (kind == kind_now);
                one_ahead: assert (ahead == pc[AW-1:0] + 1'b1);
            end
            if (started_last) from_zero: assert (pc == 0 && !second && ahead == 0);
            c_far: cover (retire && ins[15:6] == 10'h3e8 && away && second);
            c_return: cover (retire && ins == 16'hfe00 && second && return_far && return_to == 2);
            c_jbit_high: cover (retire && away && ins[15:12] == 4'hd && ins[11] && !ins[5]);
            c_skip: cover (retire && away && ins[15:8] == 8'h01);
            c_second_program: cover (retire && active && pc == 2);
        end
    end
endmodule
