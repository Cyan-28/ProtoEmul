`timescale 1ns/1ps
// Synchronous FIFO with asynchronous head read. No empty bypass; full exchange
// permits a push only when the old head is popped on that same edge.
module pe_fifo #(
    parameter integer WIDTH = 8,
    parameter integer DEPTH = 4,
    parameter integer ADDR_WIDTH = (DEPTH <= 1) ? 1 : $clog2(DEPTH)
) (
    input wire clk_i, input wire reset_n_i, input wire flush_i,
    input wire push_i, input wire [WIDTH-1:0] push_data_i,
    input wire pop_i,
    output wire push_ready_o, output wire pop_ready_o,
    output wire push_accept_o, output wire pop_accept_o,
    output wire [WIDTH-1:0] head_o,
    output wire empty_o, output wire full_o,
    output wire [ADDR_WIDTH:0] count_o
);
    reg [WIDTH-1:0] words [0:DEPTH-1];
    reg [ADDR_WIDTH-1:0] read_q, write_q;
    reg [ADDR_WIDTH:0] count_q;
    assign empty_o = (count_q == 0);
    assign full_o = (count_q == DEPTH);
    assign count_o = count_q;
    assign pop_ready_o = reset_n_i && !flush_i && !empty_o;
    assign pop_accept_o = pop_i && pop_ready_o;
    assign push_ready_o = reset_n_i && !flush_i && (!full_o || pop_accept_o);
    assign push_accept_o = push_i && push_ready_o;
    assign head_o = (reset_n_i && !empty_o) ? words[read_q] : {WIDTH{1'b0}};

    // Payload storage is not reset. Pointer/count reset makes old words invisible.
    always @(posedge clk_i) begin
        if (push_accept_o) words[write_q] <= push_data_i;
    end
    always @(posedge clk_i or negedge reset_n_i) begin
        if (!reset_n_i) begin
            read_q <= 0; write_q <= 0; count_q <= 0;
        end else if (flush_i) begin
            read_q <= 0; write_q <= 0; count_q <= 0;
        end else begin
            if (push_accept_o)
                write_q <= (write_q == DEPTH-1) ? 0 : write_q + 1'b1;
            if (pop_accept_o)
                read_q <= (read_q == DEPTH-1) ? 0 : read_q + 1'b1;
            case ({push_accept_o, pop_accept_o})
                2'b10: count_q <= count_q + 1'b1;
                2'b01: count_q <= count_q - 1'b1;
                default: begin end
            endcase
        end
    end
`ifndef SYNTHESIS
    initial begin
        if (WIDTH < 1 || DEPTH < 1 || ADDR_WIDTH < 1 ||
            ADDR_WIDTH != ((DEPTH <= 1) ? 1 : $clog2(DEPTH)))
            $fatal(1, "Invalid FIFO parameters");
    end
`endif
endmodule
