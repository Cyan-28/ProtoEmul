`timescale 1ns/1ps
// The extended sequencer against a reference model of every instruction.
//
// The model is written from docs/packet-instructions.md and the assembler's
// encodings. It predicts legality, retirement, every strobe and the next program
// counter, accumulator and loop count. All instruction words and all inputs are
// free on every clock; READRX, SETLOOPA and JMP reach any register state in a few
// steps, so a bounded run covers the state space well. It is still a bounded result.
//
// ASSUMPTION: the run starts in reset.
module seq_ext_fv #(parameter integer WORDS = 58) (input wire clk, input wire reset_n);
    localparam integer AW = (WORDS > 32) ? 6 : 5;
    (* anyseq *) wire init, valid, enable, allowed, running;
    (* anyseq *) wire [15:0] ins, period;
    (* anyseq *) wire safe_ok, pop_ok, pin_ok, launch_ok, push_ok, in_ready;
    (* anyseq *) wire [7:0] pop_data, get_data;
    (* anyseq *) wire [3:0] levels;
    (* anyseq *) wire [31:0] rx_data, match;
    (* anyseq *) wire packet, any, rx_empty, lost, mine, busy;
    (* anyseq *) wire put_ok, end_ok, next_ok, get_ok, got_byte, got_end, good, underrun;

    (* anyseq *) wire check_drop, check_stuffed, check_good;
    (* anyseq *) wire [15:0] check_crc;
    wire check_new, check_take;
    (* anyseq *) wire halves;
    wire second;
    wire [AW-1:0] address;
    wire away;
    wire safe, pop, pin, launch, push, retire, fault, drop_flag;
    wire [31:0] acc;
    wire [5:0] pc;
    wire pop_t, push_t, tx_keep, tx_rewind, rx_keep, rx_drop, stop, put, fin, next, get, fin_crc;
    wire [7:0] put_data;
    pe_seq_proto #(.PROGRAM_WORDS(WORDS), .EXTENDED(1)) dut (
        .clk_i(clk), .reset_n_i(reset_n), .initialize_i(init), .active_valid_i(valid), .enable_i(enable),
        .execution_allowed_i(allowed), .instruction_i(ins), .address_o(address), .away_o(away),
        .safe_o(safe), .pop_o(pop), .pin_o(pin), .launch_o(launch), .push_o(push),
        .receive_only_o(), .paired_o(), .pin_mask_o(), .pin_data_o(), .pin_oe_o(), .transfer_count_o(),
        .accumulator_o(acc), .safe_accept_i(safe_ok), .pop_accept_i(pop_ok), .pin_accept_i(pin_ok),
        .launch_accept_i(launch_ok), .pop_data_i(pop_data), .runtime_active_i(running),
        .push_accept_i(push_ok), .input_ready_i(in_ready), .input_levels_i(levels), .receive_data_i(rx_data),
        .period_i(period), .retire_o(retire), .fault_o(fault), .push_drop_o(drop_flag), .push_overflow_o(), .pc_o(pc),
        .pop_tentative_o(pop_t), .push_tentative_o(push_t), .tx_keep_o(tx_keep), .tx_rewind_o(tx_rewind),
        .rx_keep_o(rx_keep), .rx_drop_o(rx_drop), .timer_stop_o(stop), .tx_packet_i(packet), .tx_any_i(any), .rx_empty_i(rx_empty),
        .rx_lost_i(lost), .line_present_i(mine), .line_busy_i(busy),
        .line_put_o(put), .line_end_o(fin), .line_next_o(next), .line_get_o(get), .line_end_crc_o(fin_crc),
        .line_put_data_o(put_data), .line_put_ready_i(put_ok), .line_end_ready_i(end_ok),
        .line_next_ready_i(next_ok), .line_get_ready_i(get_ok), .line_get_byte_i(got_byte),
        .line_get_data_i(get_data), .line_get_end_i(got_end), .line_good_i(good), .line_underrun_i(underrun),
        .match_i(match), .check_new_o(check_new), .check_take_o(check_take), .check_drop_i(check_drop),
        .check_stuffed_i(check_stuffed), .check_good_i(check_good), .check_crc_i(check_crc), .halves_match_i(halves), .second_o(second),
        .return_o(return_to), .return_far_o(return_far));

    // ---- reference model ----
    reg [6:0] m_pc = 0;
    reg [31:0] m_acc = 0, m_spare = 0;
    reg [10:0] m_loop = 0;
    reg m_fault = 0;
    reg m_second = 0;                       // running the half in the other bank
    reg [6:0] m_return = 0;                 // one level of call; may be just past the end
    reg m_from_first = 1;
    wire m_back = m_second && m_from_first; // RET crosses, and only from the second half
    reg calls;
    wire [AW-1:0] return_to;
    wire return_far;
    reg [23:0] m_seen = 0;                  // clocks this QUALIFY has already seen a match
    reg legal, ready, taken, skip;
    reg [6:0] to;
    reg [31:0] n_acc;
    reg [10:0] n_loop;
    // Strobe order: pop pop_t push push_t stop keep rewind keeprx droprx put end next get
    reg [12:0] does;
    reg [7:0] conditions;
    wire matching = in_ready && levels[ins[1:0]] == ins[2] && period != 0;
    wire qualify = ins[15:10] == 6'b101101 && ins[9:3] != 0 && m_pc < WORDS;
    always @* begin
        conditions = {m_acc[15:0] == match[31:16], m_acc[15:0] == match[15:0], underrun, any,
                      rx_empty, packet, good && !lost, got_end};
        legal = 0; ready = 1; taken = 0; skip = 0; calls = 0; to = ins[5:0];
        n_acc = m_acc; n_loop = m_loop; does = 0;
        casez (ins)
            16'h0000: legal = 1;                                                      // NOP
            16'b0000_1000_0???_????: begin legal = 1; ready = pin_ok; end             // ODBIT
            16'h01??: begin legal = 1; skip = m_acc[7:0] == ins[7:0]; end             // SKEQ
            16'h02??: begin legal = 1; skip = m_acc[7:0] != ins[7:0]; end             // SKNE
            16'h03??: begin legal = mine; ready = put_ok; does = 12'h008; end         // LPUT
            16'h0400: begin legal = mine; ready = next_ok; does = 12'h002; n_acc = 0; end        // LNEXT
            16'h0401: begin legal = mine; ready = get_ok; does = 12'h001;                        // LGET
                            if (got_byte) n_acc = (m_acc << 8) | get_data; end
            16'h0402: begin legal = mine; ready = put_ok; does = 12'h008; end         // LPUTA
            16'h0403, 16'h0404: begin legal = mine; ready = end_ok; does = 12'h004; end          // LEND, LENDCRC
            16'h0405: begin legal = 1; does = 12'h080; end                            // KEEPTX
            16'h0406: begin legal = 1; does = 12'h040; end                            // REWIND
            16'h0407: begin legal = 1; does = 12'h020; end                            // KEEPRX
            16'h0408: begin legal = 1; does = 12'h010; end                            // DROPRX
            16'h0409: begin legal = 1; n_loop = m_acc[7:0]; end                       // SETLOOPA
            16'h040a: begin legal = 1; does = 13'h0100; end                           // STOP
            16'h040b: begin legal = 1; n_loop = {m_acc[2:0], m_acc[15:8]}; end        // SETLOOPW
            16'h040c: legal = 1;                                                      // CHECKNEW
            16'h040d: begin legal = 1; if (check_drop) n_acc = m_acc >> 1; end        // CHECKBIT
            16'h040e: begin legal = 1; n_acc = check_crc; end                         // READCHECK
            16'h040f: begin legal = 1; n_acc = m_spare; end                           // SWAP
            16'h0410: legal = 1;                                                      // COPY
            16'h1???: begin legal = 1; ready = pin_ok; end                            // PIN
            16'h2000: begin legal = 1; ready = safe_ok; end                           // SAFE
            16'h3000: begin legal = 1; ready = pop_ok; does = 13'h1000; n_acc = pop_data; end     // POP
            16'h3001: begin legal = 1; ready = pop_ok; does = 13'h1800; n_acc = pop_data; end     // POPT
            16'h3002: begin legal = 1; ready = pop_ok; does = 13'h1000; n_acc = (m_acc << 8) | pop_data; end  // POPS
            16'h4???: begin legal = 1; n_acc = ins[11:0]; end                         // MOVI
            16'h5???: begin legal = 1; n_acc = m_acc | ins[11:0]; end                 // ORI
            16'b0110_0000_000?_????: begin legal = 1; n_acc = m_acc << ins[4:0]; end  // SHL
            16'b1110_0000_000?_????: begin legal = 1; n_acc = m_acc >> ins[4:0]; end  // SHR
            16'b1110_1???_????_????: begin legal = 1; n_acc = m_acc ^ ins[10:0]; end  // XORI
            16'b0110_1???_????_????: begin legal = 1;                                 // ADDI, -1024 to 1023
                            n_acc = ins[10] ? m_acc - (32'd2048 - ins[10:0]) : m_acc + ins[10:0]; end
            16'b0111_0000_00??_????, 16'b0111_0000_01??_???0,                         // XFER, PXFER
            16'b1010_0000_00??_????: begin legal = 1; ready = launch_ok; end          // RXFER
            16'h8000: begin legal = 1; ready = !running; end                          // WAIT
            16'b1001_0000_00??_????: begin legal = ins[5:0] < WORDS; taken = 1; end   // JMP
            16'hb000: begin legal = 1; ready = !running; n_acc = rx_data; end         // READRX
            16'b1011_0001_0000_10??: begin legal = 1; ready = in_ready; n_acc = levels[ins[1:0]]; end
            16'b1011_0001_0001_00??: begin legal = 1; ready = in_ready; n_acc = {m_acc[30:0], levels[ins[1:0]]}; end
            16'b1011_0001_0000_0???: begin legal = 1; ready = in_ready && levels[ins[1:0]] == ins[2]; end // WAITPIN
            16'b1011_0001_0001_1???: begin legal = 1;                                 // WAITPINT
                            ready = !running || (in_ready && levels[ins[1:0]] == ins[2]); end
            16'b1011_01??_????_????: begin legal = ins[9:3] != 0;                     // QUALIFY
                            ready = matching && m_seen >= ins[9:3] * period; end
            16'hc000: begin legal = 1; ready = push_ok; does = 13'h0400; end          // PUSH
            16'hc001: begin legal = 1; does = 13'h0400; end                           // TRYPUSH
            16'hc002: begin legal = 1; does = 13'h0600; end                           // PUSHT
            16'hd???: begin to = {ins[11], ins[4:0]}; legal = to < WORDS;             // JBIT
                            taken = m_acc[ins[10:6]] == ins[5]; end
            16'b1111_0001_????_????: begin legal = ins[7:0] != 0; n_loop = ins[7:0]; end         // SETLOOP
            16'b1111_0010_00??_????: begin legal = ins[5:0] < WORDS; taken = m_loop > 1;         // LOOP
                            n_loop = (m_loop == 0) ? 0 : m_loop - 1; end
            16'b1111_01??_????_????: begin legal = ins[5:0] < WORDS; taken = conditions[ins[9:7]] == ins[6]; end
            16'b1111_100?_????_????: begin legal = ins[5:0] < WORDS; ready = in_ready;           // JPIN
                            taken = levels[ins[8:7]] == ins[6]; end
            16'b1111_1010_00??_????: begin legal = ins[5:0] < WORDS; taken = m_second || halves; end    // FJMP
            16'hfc??: begin legal = ins[5:0] < WORDS;                                 // JIF, JNOT on a check
                            taken = (ins[7] ? check_good : check_stuffed) == ins[6]; end
            16'b1111_1011_00??_????: begin legal = ins[5:0] < WORDS; taken = m_second || halves; calls = taken; end // FCALL
            16'b1111_1101_00??_????: begin legal = ins[5:0] < WORDS; taken = 1; calls = 1; end                 // CALL
            16'hfe00: begin legal = 1; taken = 1; to = m_return; end                  // RET
            default: legal = 0;
        endcase
        if (m_pc >= WORDS) legal = 0;
    end
    wire live = reset_n && valid && enable && !init && !m_fault;
    wire go = live && allowed && legal && ready;
    wire [12:0] strobes = {pop, pop && pop_t, push, push && push_t, stop, tx_keep, tx_rewind, rx_keep, rx_drop, put, fin, next, get};
    always @(posedge clk or negedge reset_n)
        if (!reset_n) begin m_pc <= 0; m_acc <= 0; m_loop <= 0; m_fault <= 0; m_second <= 0; m_spare <= 0; m_return <= 0; m_from_first <= 1; end
        else if (init) begin m_pc <= 0; m_acc <= 0; m_loop <= 0; m_fault <= 0; m_second <= 0; m_spare <= 0; m_return <= 0; m_from_first <= 1; end
        else if (live && allowed && !legal) m_fault <= 1;
        else if (go) begin
            m_pc <= taken ? to : m_pc + (skip ? 2 : 1);
            m_acc <= n_acc; m_loop <= n_loop;
            if (ins == 16'h040f || ins == 16'h0410) m_spare <= m_acc;
            if (((ins[15:6] == 10'h3e8 || ins[15:6] == 10'h3ec) && taken) || (ins == 16'hfe00 && m_back)) m_second <= !m_second;
            if (calls) begin m_return <= m_pc + 1; m_from_first <= !m_second; end
        end

    // A QUALIFY waits for its own N complete periods, whatever ran before it.
    always @(posedge clk or negedge reset_n)
        if (!reset_n) m_seen <= 0;
        else if (!live || !qualify || !matching || go) m_seen <= 0;
        else m_seen <= m_seen + 1;

    reg past = 0;
    always @(posedge clk) begin
        past <= 1;
        if (!past) assume (!reset_n);
        // ASSUMPTION: a waiting QUALIFY and its period do not change under it.
        if (past && $past(live && qualify && !go) && live) assume (ins == $past(ins) && period == $past(period));
        if (past && reset_n) begin
            same_pc: assert (pc == m_pc[5:0] && address == m_pc[AW-1:0]);
            if (retire) same_way: assert (away == (taken || skip));
            same_acc: assert (acc == m_acc);
            same_fault: assert (fault == m_fault);
            same_half: assert (second == m_second);
            same_return: assert (return_to == m_return[AW-1:0] && return_far == m_back);
            same_retire: assert (retire == go);
            // Queue requests are offers, resolved elsewhere. The rest are accepted actions.
            offers: assert (strobes[12:9] == ((live && legal) ? does[12:9] : 4'b0));
            actions: assert (strobes[8:0] == (go ? does[8:0] : 9'b0));
            checks: assert (check_new == (go && ins == 16'h040c) && check_take == (go && ins == 16'h040d));
            safe_waits: assert (safe == (live && legal && ins == 16'h2000 && !busy));
            if (put) put_byte: assert (put_data == (ins[15:8] == 8'h03 ? ins[7:0] : m_acc[7:0]));
            if (fin) end_kind: assert (fin_crc == (ins == 16'h0404));
            if (retire && ins == 16'hc002) no_flag: assert (!drop_flag);
            c_skip_far: cover (go && skip && m_pc == WORDS - 1);
            c_high_jbit: cover (go && taken && ins[15:12] == 4'hd && to == WORDS - 1);
            c_match: cover (go && taken && ins[15:10] == 6'b111101 && ins[9:6] == 4'b1101 && m_acc[15:0] != 0);
            c_loopw: cover (go && taken && ins[15:8] == 8'hf2 && m_loop > 255 && $past(ins == 16'h040b));
            c_loopa: cover (go && taken && ins[15:8] == 8'hf2 && $past(ins == 16'h0409));
            c_jpin: cover (go && taken && ins[15:9] == 7'b1111100 && ins[8:7] == 2);
            c_timed_out: cover (go && ins[15:3] == 13'h1623 && in_ready && levels[ins[1:0]] != ins[2]);
            c_get: cover (get && got_byte && m_acc[7:0] != 0);
            c_not_mine: cover (live && allowed && ins == 16'h0401 && !mine);
            c_qualify: cover (go && qualify && ins[9:3] == 2 && period == 2);
            c_qualify_pair: cover (go && qualify && $past(qualify && live, 2) && $past(go, 2));
            c_there_and_back: cover (go && ins[15:6] == 10'h3e8 && m_second && !halves);
            c_kept: cover (go && ins == 16'h040f && m_spare == 32'h0a5 && m_acc == 32'h05a);
            c_subtract: cover (go && ins == 16'h6fff && m_acc == 32'h100);
            c_call: cover (go && ins == 16'hfe00 && !m_second && m_return == 2 && $past(go && calls, 2) && $past(m_acc, 2) != m_acc);
            c_far_call: cover (go && ins == 16'hfe00 && m_back && !halves);
            c_call_off_end: cover (m_fault && m_pc == WORDS && $past(go && ins == 16'hfe00, 2));
            c_no_half: cover (go && ins[15:6] == 10'h3e8 && !taken);
            c_off_end: cover (m_fault && m_pc == WORDS);
        end
    end
endmodule
