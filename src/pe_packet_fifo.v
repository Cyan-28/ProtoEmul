`timescale 1ns/1ps
// Byte queue whose newest writes and newest reads can stay tentative.
//
// Tentative writes are invisible to the reader until kept, and can be dropped.
// Tentative reads keep their space until kept, and can be rewound for a retry.
// An ordinary push or pop also keeps every earlier tentative one on its side.
module pe_packet_fifo #(
    parameter integer WIDTH = 8,
    parameter integer DEPTH = 16,     // power of two
    parameter integer AW = $clog2(DEPTH)
) (
    input wire clk_i, input wire reset_n_i, input wire flush_i,
    input wire push_i, input wire push_tentative_i, input wire [WIDTH-1:0] push_data_i,
    input wire push_keep_i, input wire push_drop_i,
    input wire pop_i, input wire pop_tentative_i,
    input wire pop_keep_i, input wire pop_rewind_i,
    output wire push_ready_o, output wire push_accept_o,
    output wire pop_ready_o, output wire pop_accept_o,
    output wire [WIDTH-1:0] head_o,
    output wire [AW:0] count_o,       // bytes the reader can still take
    output wire [AW:0] used_o         // bytes occupying space, tentative included
);
    reg [WIDTH-1:0] words [0:DEPTH-1];
    // One extra bit each, so equal pointers mean empty and never full.
    reg [AW:0] write_q, shown_q, read_q, kept_q;
    wire [AW:0] write_next = write_q + {{AW{1'b0}}, push_accept_o};
    wire [AW:0] read_next = read_q + {{AW{1'b0}}, pop_accept_o};
    assign count_o = shown_q - read_q;
    assign used_o = write_q - kept_q;
    // Not held back by flush_i, a late signal: the caller keeps the two apart where it matters.
    // Whatever is accepted in the clock of a flush is flushed with the rest.
    assign push_ready_o = (used_o != DEPTH);
    assign push_accept_o = push_i && push_ready_o;
    assign pop_ready_o = (count_o != 0);
    assign pop_accept_o = pop_i && pop_ready_o;
    assign head_o = (count_o != 0) ? words[read_q[AW-1:0]] : {WIDTH{1'b0}};

    always @(posedge clk_i) if (push_accept_o) words[write_q[AW-1:0]] <= push_data_i;
    always @(posedge clk_i or negedge reset_n_i) begin
        if (!reset_n_i) begin
            write_q <= 0; shown_q <= 0; read_q <= 0; kept_q <= 0;
        end else if (flush_i) begin
            write_q <= 0; shown_q <= 0; read_q <= 0; kept_q <= 0;
        end else begin
            if (push_drop_i) write_q <= shown_q;
            else begin
                write_q <= write_next;
                if (push_keep_i || (push_accept_o && !push_tentative_i)) shown_q <= write_next;
            end
            if (pop_rewind_i) read_q <= kept_q;
            else begin
                read_q <= read_next;
                if (pop_keep_i || (pop_accept_o && !pop_tentative_i)) kept_q <= read_next;
            end
        end
    end
`ifndef SYNTHESIS
    initial if (DEPTH < 2 || DEPTH != (1 << AW)) $fatal(1, "DEPTH must be a power of two");
`endif
endmodule
