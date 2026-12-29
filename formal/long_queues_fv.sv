// The long queues against plain counters: every byte comes out once, in order and unchanged,
// however the groups are kept, dropped, sent again or flushed, and whatever the memory is busy with.
// One slot is chosen freely and followed; since it can be any slot, the claim holds for all.
module long_queues_fv #(parameter integer AW = 4) (
    input wire clk_i, input wire reset_n_i,
    input wire tx_flush_i, tx_push_i, tx_hide_i, tx_show_i, input wire [7:0] tx_data_i,
    input wire tx_take_i, tx_tentative_i, tx_keep_i, tx_rewind_i,
    input wire rx_flush_i, rx_put_i, rx_tentative_i, input wire [7:0] rx_data_i,
    input wire rx_keep_i, rx_drop_i, rx_take_i
);
    localparam [AW:0] ONE = 1, TWO = 2, SIZE = 1 << AW;
    (* anyconst *) reg [AW:0] slot;
    (* anyconst *) reg counted_i;
    wire tx_start_o, tx_space_o, tx_ready_o, tx_any_o, tx_packet_o, rx_space_o, rx_empty_o;
    wire [AW:0] tx_used_o, rx_count_o;
    wire [7:0] tx_head_o, rx_head_o;
    wire [2:0] rx_ready_o;
    wire mem_read, mem_write;
    wire [AW:0] mem_address;
    wire [7:0] mem_in, mem_out;
    wire [40:0] send_state, host_state;
    wire [10*(AW+1)+AW+60:0] state;
    wire [31:0] send_bytes, host_bytes, in_bytes;
    wire [2:0] send_write_q, send_read_q, host_write_q, host_read_q, d_in_write_q, d_in_read_q;
    wire [2:0] send_coming_q, host_coming_q;
    wire [1:0] d_count_step_q;
    wire [7:0] d_mem_out_q;
    wire [AW:0] d_tx_write_q, d_tx_shown_q, d_tx_fetch_q, d_tx_read_q, d_tx_kept_q, d_rx_write_q, d_rx_safe_q, d_rx_shown_q, d_rx_fetch_q, d_rx_read_q;
    wire d_rx_full_q, d_tx_room_q, d_hide_q, d_put_q, d_open_q;
    wire [7:0] d_put_data_q;
    wire [AW-1:0] d_put_address_q;
    assign {send_bytes, send_write_q, send_read_q, send_coming_q} = send_state;
    assign {host_bytes, host_write_q, host_read_q, host_coming_q} = host_state;
    assign {d_tx_write_q, d_tx_shown_q, d_tx_fetch_q, d_tx_read_q, d_tx_kept_q, d_rx_write_q, d_rx_safe_q, d_rx_shown_q, d_rx_fetch_q, d_rx_read_q,
            d_rx_full_q, d_tx_room_q, in_bytes, d_in_write_q, d_in_read_q, d_hide_q, d_put_q, d_open_q, d_put_data_q, d_put_address_q, d_count_step_q, d_mem_out_q} = state;
    pe_long_queues #(.AW(AW)) dut (
        .send_state_o(send_state), .host_state_o(host_state), .state_o(state),
        .mem_read_o(mem_read), .mem_write_o(mem_write), .mem_address_o(mem_address),
        .mem_data_o(mem_in), .mem_data_i(mem_out), .*);
    // The memory, reduced to the one byte being followed. Reading any other gives anything at all,
    // which is more than the real one can do.
    (* anyconst *) reg side;          // follow a byte of the receive queue, not the send queue
    (* anyseq *) wire [7:0] other;
    reg [7:0] cell_q, out_q;
    wire followed = mem_address == {side, slot[AW-1:0]};
    assign mem_out = out_q;
    always @(posedge clk_i) begin
        if (mem_write && followed) cell_q <= mem_in;
        if (mem_read) out_q <= followed ? cell_q : other;
    end
    always @* one_at_a_time: assert (!(mem_read && mem_write));

    reg started = 0;
    always @(posedge clk_i) started <= 1;
    always @* assume (reset_n_i == started);

    // What the rest of the chip promises.
    reg hiding;                       // and one command hides all of its bytes or none
    always @(posedge clk_i) if (tx_push_i) hiding <= tx_hide_i;
    // Commands take over a thousand clocks each to arrive. One idle clock between them is enough here.
    reg rested;
    always @(posedge clk_i or negedge reset_n_i)
        if (!reset_n_i) rested <= 0; else rested <= tx_start_o && !tx_push_i && !tx_flush_i;
    reg [2:0] burst;                  // the host sends at most four bytes at a time, and starts only on tx_start_o
    always @(posedge clk_i or negedge reset_n_i)
        if (!reset_n_i) burst <= 0; else burst <= tx_push_i ? burst + 1'b1 : 3'd0;
    always @* if (reset_n_i) begin
        if (tx_push_i) assume (tx_space_o && !tx_flush_i && !tx_show_i && burst < 4 && (burst == 0 ? tx_start_o && rested : tx_hide_i == hiding));
        if (tx_take_i) assume (tx_ready_o && !tx_flush_i && !tx_keep_i && !tx_rewind_i);
        if (rx_put_i) assume (rx_space_o && !rx_flush_i && !rx_keep_i && !rx_drop_i);
        if (rx_take_i) assume (rx_ready_o != 0 && !rx_flush_i);
        assume (!(tx_keep_i && tx_rewind_i));
        assume (!(rx_keep_i && rx_drop_i));
    end

    // Send: where the host, the program and the confirmed reads have got to.
    reg [AW:0] sent, shown, taken, kept;
    reg [7:0] sent_byte;
    wire [AW:0] taken_next = taken + tx_take_i;
    always @(posedge clk_i or negedge reset_n_i)
        if (!reset_n_i) begin sent <= 0; shown <= 0; taken <= 0; kept <= 0; end
        else if (tx_flush_i) begin sent <= 0; shown <= 0; taken <= 0; kept <= 0; end
        else begin
            sent <= sent + tx_push_i;
            if (tx_push_i && !tx_hide_i) shown <= sent + ONE;
            else if (tx_show_i) shown <= sent;
            taken <= tx_rewind_i ? kept : taken_next;
            if (tx_keep_i || (tx_take_i && !tx_tentative_i)) kept <= taken_next;
        end
    always @(posedge clk_i) if (tx_push_i && sent == slot) sent_byte <= tx_data_i;

    // Receive: put counts the bytes of the open group, which starts at base.
    reg [AW:0] base, group, read;
    reg [7:0] kept_byte, open_byte;
    wire [AW:0] group_next = group + rx_put_i;
    wire ends = rx_keep_i || (rx_put_i && !rx_tentative_i);
    wire [AW:0] first = base + (counted_i ? TWO : 0);
    wire [15:0] length = group_next;
    always @(posedge clk_i or negedge reset_n_i)
        if (!reset_n_i) begin base <= 0; group <= 0; read <= 0; end
        else if (rx_flush_i) begin base <= 0; group <= 0; read <= 0; end
        else begin
            read <= read + rx_take_i;
            if (rx_drop_i) group <= 0;
            else if (ends) begin
                group <= 0;
                if (group_next != 0) base <= first + group_next;
            end else group <= group_next;
        end
    always @(posedge clk_i) begin
        if (rx_put_i && first + group == slot) kept_byte <= rx_data_i;
        if (ends && group_next != 0 && counted_i && !rx_drop_i) begin
            if (slot == base) kept_byte <= length[7:0];
            if (slot == base + ONE) kept_byte <= length[15:8];
        end
    end

    // At their own width: beside a plain number these sums would be done in 32 bits and never wrap.
    wire [AW:0] unconfirmed = sent - kept, held = base - read + group;
    wire [AW:0] tx_seen = d_tx_shown_q - kept, tx_there = d_tx_write_q - kept;
    wire [AW:0] rx_unseen = base - d_rx_shown_q, in_group = slot - first;
    wire [AW:0] slot_kept = slot - kept, slot_shown = slot - d_rx_shown_q;
    // How the queues' own registers relate to these counters. Proven with the rest, and needed only
    // to make the proof short: they say where the followed byte is at each moment.
    wire [AW:0] unread = shown - taken, rx_unread = base - read;
    wire [AW:0] tx_ahead = slot - taken, in_ahead = slot - d_tx_write_q, rx_ahead = slot - read;
    wire [2:0] tx_front = send_write_q - send_read_q;
    wire [2:0] rx_front = host_write_q - host_read_q;
    wire [1:0] tx_place = send_read_q[1:0] + tx_ahead[1:0];
    wire [1:0] rx_place = host_read_q[1:0] + rx_ahead[1:0];
    wire [1:0] in_place = d_in_read_q[1:0] + in_ahead[1:0];
    wire [2:0] in_count = d_in_write_q - d_in_read_q;
    wire [2:0] tx_coming = send_coming_q, rx_coming = host_coming_q;
    wire [AW:0] tx_end = taken + tx_front + tx_coming[0] + tx_coming[1] + tx_coming[2];
    wire [AW:0] rx_end = read + rx_front + rx_coming[0] + rx_coming[1] + rx_coming[2];
    wire [7:0] stored = (mem_write && followed) ? mem_in : cell_q;
    wire [AW:0] last_put = group != 0 ? first + group - ONE : base - ONE;
    wire [1:0] step = d_count_step_q;
    wire [15:0] true_length = {{(15-AW){1'b0}}, rx_unseen} - 16'd2;
    wire low_due = step != 0 && step != 3 && slot == d_rx_shown_q;
    wire high_due = step != 0 && slot == d_rx_shown_q + ONE;
    wire put_due = d_put_q && slot == last_put;
    always @(posedge clk_i) if (reset_n_i) begin
        h_sent: assert (sent == d_tx_write_q + in_count && in_count <= 4 && (burst == 0 || in_count <= burst));
        h_taken: assert (taken == d_tx_read_q && kept == d_tx_kept_q && tx_end == d_tx_fetch_q);
        h_front: assert (tx_front + tx_coming[0] + tx_coming[1] + tx_coming[2] <= 4 && rx_front + rx_coming[0] + rx_coming[1] + rx_coming[2] <= 4);
        h_order: assert (taken - kept <= sent - kept && shown - taken <= sent - taken && d_tx_shown_q - taken <= shown - taken
                         && d_tx_fetch_q - taken <= d_tx_shown_q - taken && d_tx_write_q - d_tx_shown_q <= sent - d_tx_shown_q
                         && tx_seen <= tx_there);
        h_rested: assert (!rested || (in_count == 0 && burst == 0));
        if (rested && d_tx_room_q) h_room: assert (unconfirmed <= SIZE - 8);
        if (burst != 0) h_burst: assert (unconfirmed <= SIZE - 8 + burst);
        h_never_over: assert (unconfirmed <= SIZE - 4);
        h_hiding: assert (burst == 0 || hiding == d_hide_q);
        h_shown: assert (d_hide_q || shown == sent);
        h_hidden: assert (!d_hide_q || d_tx_shown_q == shown);
        h_one: assert (!(tx_coming[0] && rx_coming[0]) && !(tx_coming[1] && rx_coming[1]) && !(tx_coming[2] && rx_coming[2]) && mem_read >= (tx_coming[0] || rx_coming[0]));
        if (tx_coming[0]) h_tx_ask: assert (mem_address == {1'b0, d_tx_fetch_q[AW-1:0] - ONE[AW-1:0]});
        if (rx_coming[0]) h_rx_ask: assert (mem_address == {1'b1, d_rx_fetch_q[AW-1:0] - ONE[AW-1:0]});
        if (!side) begin
            if (tx_ahead < tx_front) h_tx_front: assert (send_bytes[tx_place*8 +: 8] == sent_byte);
            if (tx_coming[1] && tx_ahead == tx_front + tx_coming[2]) h_tx_out: assert (out_q == sent_byte);
            if (tx_coming[2] && tx_ahead == tx_front) h_tx_caught: assert (d_mem_out_q == sent_byte);
            if (slot_kept < tx_there) h_tx_cell: assert (stored == sent_byte);
            if (in_ahead < in_count) h_in: assert (in_bytes[in_place*8 +: 8] == sent_byte);
        end
        h_read: assert (read == d_rx_read_q && base == d_rx_safe_q && rx_end == d_rx_fetch_q);
        h_group: assert (d_rx_write_q == base + group && d_open_q == (group != 0));
        h_rx_order: assert (d_rx_fetch_q - read <= d_rx_shown_q - read && d_rx_shown_q - read <= base - read
                            && held <= SIZE - (counted_i ? TWO : 0));
        if (step == 0 && !d_rx_full_q) h_space: assert (held <= SIZE - 6);
        if (step > 1 && !d_rx_full_q) h_space_soon: assert (held <= SIZE - 7);
        if (group != 0) h_group_fits: assert (held <= SIZE - 5);
        h_no_wrap: assert (rx_unread <= held && group <= held);
        h_rx_never_over: assert (held <= SIZE - 3);
        h_step: assert (counted_i || step == 0);
        if (step != 0) h_steps: assert (group == 0 && rx_unseen > TWO);
        
        // The length is worked out from the pointers in the clocks that write it.
        if (step[1]) h_length: assert (d_rx_safe_q - d_rx_shown_q - TWO == true_length[AW:0]);
        if (d_put_q) h_put: assert (d_put_address_q == last_put[AW-1:0] && (group != 0 || base != read));
        if (d_put_q && step != 0) h_put_step: assert (step == 1);
        if (side) begin
            if (put_due) h_put_byte: assert (d_put_data_q == kept_byte);
            if (low_due) h_low: assert (kept_byte == true_length[7:0]);
            if (high_due) h_high: assert (kept_byte == true_length[15:8]);
            if ((rx_ahead < rx_unread || in_group < group) && !put_due && !low_due && !high_due)
                h_rx_cell: assert (stored == kept_byte);
            if (rx_ahead < rx_front) h_rx_front: assert (host_bytes[rx_place*8 +: 8] == kept_byte);
            if (rx_coming[1] && rx_ahead == rx_front + rx_coming[2]) h_rx_out: assert (out_q == kept_byte);
            if (rx_coming[2] && rx_ahead == rx_front) h_rx_caught: assert (d_mem_out_q == kept_byte);
        end
    end

    always @(posedge clk_i) if (reset_n_i) begin
        tx_real: assert (!tx_any_o || taken != shown);
        tx_real_ready: assert (!tx_ready_o || taken != shown);
        if (!side && tx_ready_o && taken == slot) tx_byte: assert (tx_head_o == sent_byte);
        tx_fits: assert (unconfirmed <= SIZE);
        if (tx_packet_o) tx_whole: assert (tx_ready_o && ({8'b0, unread} > tx_head_o));
        rx_none: assert (rx_empty_o == (base == read));
        rx_real: assert ({{(AW-2){1'b0}}, rx_ready_o} <= rx_unread);
        if (side && rx_ready_o != 0 && read == slot) rx_byte: assert (rx_head_o == kept_byte);
        rx_fits: assert (held <= SIZE);
        c_long: cover (rx_ready_o != 0 && read == 4 && counted_i);
        c_wrap: cover (tx_ready_o && taken == 6);
        c_again: cover (tx_packet_o && $past(tx_rewind_i, 6));
    end
endmodule
