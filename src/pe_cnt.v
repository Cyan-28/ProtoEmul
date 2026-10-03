`timescale 1ns/1ps
// Counts accepted events, including the final event. No underflow or empty launch.
module pe_cnt #(
    parameter integer WIDTH = 6
) (
    input wire clk_i, input wire reset_n_i,
    input wire start_i, input wire stop_i,
    input wire [WIDTH-1:0] count_i, input wire event_i,
    output wire start_accept_o, output wire start_reject_o,
    output wire event_accept_o, output wire done_o,
    output wire active_o, output wire [WIDTH-1:0] remaining_o
);
    reg active_q;
    reg [WIDTH-1:0] remaining_q;
    assign active_o = active_q;
    assign remaining_o = remaining_q;
    assign start_accept_o = reset_n_i && start_i && !stop_i && !active_q && (count_i != 0);
    assign start_reject_o = reset_n_i && start_i && !start_accept_o;
    assign event_accept_o = reset_n_i && active_q && !stop_i && event_i;
    assign done_o = event_accept_o && (remaining_q == 1);
    always @(posedge clk_i or negedge reset_n_i) begin
        if (!reset_n_i) begin active_q <= 0; remaining_q <= 0; end
        else if (stop_i) begin active_q <= 0; remaining_q <= 0; end
        else if (start_accept_o) begin active_q <= 1; remaining_q <= count_i; end
        else if (event_accept_o) begin
            remaining_q <= remaining_q - 1'b1;
            if (done_o) active_q <= 0;
        end
    end
`ifndef SYNTHESIS
    initial if (WIDTH < 1 || WIDTH > 32) $fatal(1, "CNT WIDTH must be 1..32");
`endif
endmodule
