`timescale 1ns/1ps
// One channel's send and receive queues, sharing one memory of 2^(AW+1) bytes.
//
// They follow the same rules as pe_packet_fifo: the newest writes and reads can stay tentative.
// The memory does one thing a clock and answers late, so neither side waits for it directly.
// Up to four bytes wait in registers at each reading end, and writes pass through registers.
// The program's writes always go first, because PUSHT cannot wait.
//
// The host can also hide what it sends until a whole packet is there. In counted mode each group
// of received bytes starts with its length, two bytes, low byte first.
module pe_long_queues #(
    parameter integer AW = 11
) (
    input wire clk_i, input wire reset_n_i, input wire counted_i,
    // Send, host side. After the first byte of a command the rest follow in successive clocks.
    input wire tx_flush_i, input wire tx_push_i, input wire tx_hide_i, input wire tx_show_i,
    input wire [7:0] tx_data_i, output wire tx_start_o, output wire tx_space_o, output reg [AW:0] tx_used_o,
    // Send, program side
    input wire tx_take_i, input wire tx_tentative_i, input wire tx_keep_i, input wire tx_rewind_i,
    output wire tx_ready_o, output wire tx_any_o, output wire tx_packet_o, output wire [7:0] tx_head_o,
    // Receive, program side
    input wire rx_flush_i, input wire rx_put_i, input wire rx_tentative_i, input wire [7:0] rx_data_i,
    input wire rx_keep_i, input wire rx_drop_i, output wire rx_space_o, output wire rx_empty_o,
    // Receive, host side
    input wire rx_take_i, output wire [2:0] rx_ready_o, output wire [7:0] rx_head_o, output reg [AW:0] rx_count_o,
    // The memory: all outputs come from registers, and a read is answered in the clock after it is taken
    output wire mem_read_o, output wire mem_write_o, output wire [AW:0] mem_address_o,
    output wire [7:0] mem_data_o, input wire [7:0] mem_data_i
`ifdef FORMAL
    // Registers for formal/long_queues_fv.sv to look at.
    , output wire [40:0] send_state_o, host_state_o, output wire [11*(AW+1)+AW+60:0] state_o
`endif
);
    localparam [AW:0] SIZE = {1'b1, {AW{1'b0}}}, ONE = 1, TWO = 2;
    // The memory's input registers.
    reg mem_read_q, mem_write_q;
    reg [AW:0] mem_address_q;
    reg [7:0] mem_data_q;
    // Its answer takes over half a clock, so it is caught here first, close by.
    reg [7:0] mem_out_q;
    always @(posedge clk_i) mem_out_q <= mem_data_i;
    assign mem_read_o = mem_read_q;
    assign mem_write_o = mem_write_q;
    assign mem_address_o = mem_address_q;
    assign mem_data_o = mem_data_q;

    // Send. Pointers have one extra bit, so equal means empty.
    reg [AW:0] tx_write_q, tx_shown_q, tx_fetch_q, tx_read_q, tx_kept_q;
    reg [7:0] in_q [0:3];             // bytes from the host, on their way to the memory
    reg [2:0] in_write_q, in_read_q;
    reg hide_q, tx_room_q, packet_q;
    wire in_empty = in_write_q == in_read_q;
    wire [2:0] in_count = in_write_q - in_read_q;
    assign tx_start_o = tx_room_q && in_empty;
    assign tx_space_o = tx_room_q && !in_count[2];
    wire [AW:0] tx_used = tx_write_q - tx_kept_q;
    wire [AW:0] tx_unread = tx_shown_q - tx_read_q;
    wire [AW:0] tx_read_next = tx_read_q + {{AW{1'b0}}, tx_take_i};
    wire [15:0] tx_unread_word = {{(15-AW){1'b0}}, tx_unread};
    wire tx_restart = tx_flush_i || tx_rewind_i;
    wire tx_front_room;
    wire [2:0] tx_front;
    assign tx_ready_o = tx_front != 0;
    assign tx_any_o = tx_shown_q != tx_read_q;
    assign tx_packet_o = packet_q;

    // Receive.
    reg [AW:0] rx_write_q, rx_safe_q, rx_shown_q, rx_fetch_q, rx_read_q, rx_length_q;
    reg put_q, open_q, rx_full_q;
    reg [7:0] put_data_q;
    reg [AW-1:0] put_address_q;
    reg [1:0] count_step_q;           // writing the length of the group just kept: 1 work it out, 2 low, 3 high
    wire counting = count_step_q != 0;
    // Near the end this is a few bytes early, which leaves room for a length and for what is on its way.
    assign rx_space_o = !rx_full_q && !counting;
    assign rx_empty_o = rx_safe_q == rx_read_q;
    wire [AW:0] rx_used = rx_write_q - rx_read_q;
    wire rx_front_room;
    wire rx_keep = rx_keep_i || (rx_put_i && !rx_tentative_i);
    wire rx_group = open_q || rx_put_i;
    wire [AW:0] rx_write_next = rx_write_q + {{AW{1'b0}}, rx_put_i};
    wire [AW:0] rx_after_length = rx_write_q + (rx_put_i ? ONE + TWO : TWO);

    // Who has the memory next. Only registers decide.
    wire give_put = put_q;
    wire give_length = !put_q && count_step_q[1];
    wire idle_1 = !put_q && !count_step_q[1];
    wire give_send = idle_1 && tx_front_room && tx_fetch_q != tx_shown_q;
    wire idle_2 = idle_1 && !give_send;
    wire give_in = idle_2 && !in_empty;
    wire give_host = idle_2 && in_empty && rx_front_room && rx_fetch_q != rx_shown_q;

    pe_queue_front send_front (
        .clk_i(clk_i), .reset_n_i(reset_n_i), .clear_i(tx_restart), .asked_i(give_send), .data_i(mem_out_q),
        .take_i(tx_take_i), .head_o(tx_head_o), .count_o(tx_front), .room_o(tx_front_room)
`ifdef FORMAL
        , .state_o(send_state_o)
`endif
    );
    pe_queue_front host_front (
        .clk_i(clk_i), .reset_n_i(reset_n_i), .clear_i(rx_flush_i), .asked_i(give_host), .data_i(mem_out_q),
        .take_i(rx_take_i), .head_o(rx_head_o), .count_o(rx_ready_o), .room_o(rx_front_room)
`ifdef FORMAL
        , .state_o(host_state_o)
`endif
    );

    wire [AW:0] rx_length = rx_safe_q - rx_shown_q - TWO;
    wire [15:0] rx_length_word = {{(15-AW){1'b0}}, rx_length_q};
    always @(posedge clk_i) begin
        put_data_q <= rx_data_i;
        put_address_q <= rx_write_q[AW-1:0] + (counted_i ? TWO[AW-1:0] : {AW{1'b0}});
        if (tx_push_i) in_q[in_write_q[1:0]] <= tx_data_i;
        if (count_step_q == 1) rx_length_q <= rx_length;
        // Address and data do not matter in an idle clock, so nothing here waits for one.
        if (give_put) begin mem_address_q <= {1'b1, put_address_q}; mem_data_q <= put_data_q; end
        else if (count_step_q[1]) begin
            mem_address_q <= {1'b1, rx_shown_q[AW-1:0] + {{(AW-1){1'b0}}, count_step_q[0]}};
            mem_data_q <= count_step_q[0] ? rx_length_word[15:8] : rx_length_word[7:0];
        end else if (give_send) mem_address_q <= {1'b0, tx_fetch_q[AW-1:0]};
        else if (!in_empty) begin mem_address_q <= {1'b0, tx_write_q[AW-1:0]}; mem_data_q <= in_q[in_read_q[1:0]]; end
        else mem_address_q <= {1'b1, rx_fetch_q[AW-1:0]};
    end

    always @(posedge clk_i or negedge reset_n_i) begin
        if (!reset_n_i) begin
            mem_read_q <= 0; mem_write_q <= 0;
            tx_write_q <= 0; tx_shown_q <= 0; tx_fetch_q <= 0; tx_read_q <= 0; tx_kept_q <= 0; tx_used_o <= 0;
            in_write_q <= 0; in_read_q <= 0; hide_q <= 0; tx_room_q <= 0; packet_q <= 0;
        end else begin
            mem_read_q <= give_send || give_host;
            mem_write_q <= give_put || give_length || give_in;
            tx_used_o <= tx_used;
            // Asks "is the whole packet here?" of last clock's registers, and says no while a byte moves.
            packet_q <= tx_ready_o && tx_unread_word > {8'b0, tx_head_o} && !tx_take_i && !tx_restart;
            // Held through a command, so a group of four is taken whole or not at all.
            if (in_empty && !tx_push_i) tx_room_q <= tx_used <= SIZE - 8;
            if (tx_flush_i) begin
                tx_write_q <= 0; tx_shown_q <= 0; tx_fetch_q <= 0; tx_read_q <= 0; tx_kept_q <= 0;
                in_write_q <= 0; in_read_q <= 0; hide_q <= 0;
            end else begin
                if (tx_push_i) in_write_q <= in_write_q + 1'b1;
                if (give_in) begin in_read_q <= in_read_q + 1'b1; tx_write_q <= tx_write_q + ONE; end
                if (tx_push_i) hide_q <= tx_hide_i;
                else if (tx_show_i) hide_q <= 0;
                if (in_empty && !hide_q) tx_shown_q <= tx_write_q;
                if (tx_rewind_i) begin tx_read_q <= tx_kept_q; tx_fetch_q <= tx_kept_q; end
                else begin
                    tx_read_q <= tx_read_next;
                    if (give_send) tx_fetch_q <= tx_fetch_q + ONE;
                    if (tx_keep_i || (tx_take_i && !tx_tentative_i)) tx_kept_q <= tx_read_next;
                end
            end
        end
    end

    always @(posedge clk_i or negedge reset_n_i) begin
        if (!reset_n_i) begin
            rx_write_q <= 0; rx_safe_q <= 0; rx_shown_q <= 0; rx_fetch_q <= 0; rx_read_q <= 0; rx_count_o <= 0;
            put_q <= 0; open_q <= 0; rx_full_q <= 0; count_step_q <= 0;
        end else if (rx_flush_i) begin
            rx_write_q <= 0; rx_safe_q <= 0; rx_shown_q <= 0; rx_fetch_q <= 0; rx_read_q <= 0; rx_count_o <= 0;
            put_q <= 0; open_q <= 0; rx_full_q <= 0; count_step_q <= 0;
        end else begin
            put_q <= rx_put_i;
            rx_full_q <= rx_used >= SIZE - 6;
            rx_count_o <= rx_shown_q - rx_read_q;
            if (rx_drop_i) begin rx_write_q <= rx_safe_q; open_q <= 0; end
            else if (rx_keep) begin
                open_q <= 0;
                if (rx_group) begin
                    rx_write_q <= counted_i ? rx_after_length : rx_write_next;
                    rx_safe_q <= counted_i ? rx_after_length : rx_write_next;
                end
            end else if (rx_put_i) begin rx_write_q <= rx_write_next; open_q <= 1; end
            if (rx_keep && !rx_drop_i && rx_group && counted_i) count_step_q <= 1;
            else if (count_step_q == 1 || give_length) count_step_q <= count_step_q + 1'b1;
            // The host sees a group once its bytes, and its length, are ahead of any read.
            if (!counting) rx_shown_q <= rx_safe_q;
            if (give_host) rx_fetch_q <= rx_fetch_q + ONE;
            if (rx_take_i) rx_read_q <= rx_read_q + ONE;
        end
    end
`ifdef FORMAL
    assign state_o = {tx_write_q, tx_shown_q, tx_fetch_q, tx_read_q, tx_kept_q, rx_write_q, rx_safe_q, rx_shown_q, rx_fetch_q, rx_read_q, rx_length_q,
                      rx_full_q, tx_room_q, in_q[3], in_q[2], in_q[1], in_q[0], in_write_q, in_read_q, hide_q, put_q, open_q, put_data_q, put_address_q, count_step_q, mem_out_q};
`endif
endmodule
