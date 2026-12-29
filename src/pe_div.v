`timescale 1ns/1ps
// Clock-enable event timer; never produces a generated clock.
module pe_div #(
    parameter integer WIDTH = 16,
    // 0: period_i is not kept at the start, so it must not change while active_o is high.
    parameter integer KEEP_PERIOD = 1
) (
    input wire clk_i, input wire reset_n_i,
    input wire start_i, input wire stop_i,
    input wire [WIDTH-1:0] first_delay_i, input wire [WIDTH-1:0] period_i,
    input wire periodic_i, input wire enable_i, input wire event_ready_i,
    input wire last_event_i,
    output wire start_accept_o, output wire start_reject_o,
    output wire event_valid_o, output wire event_accept_o,
    output wire active_o, output wire [WIDTH-1:0] remaining_o
);
    reg active_q, periodic_q;
    reg [WIDTH-1:0] remaining_q, period_q;
    wire [WIDTH-1:0] reload = (KEEP_PERIOD != 0) ? period_q : period_i;
    assign active_o = active_q;
    assign remaining_o = remaining_q;
    assign start_accept_o = start_i && !stop_i && !active_q &&
                            (first_delay_i != 0) && (!periodic_i || period_i != 0);
    assign start_reject_o = reset_n_i && start_i && !start_accept_o;
    assign event_valid_o = active_q && !stop_i && enable_i && (remaining_q == 1);
    assign event_accept_o = event_valid_o && event_ready_i;
    always @(posedge clk_i or negedge reset_n_i) begin
        if (!reset_n_i) begin
            active_q <= 0; periodic_q <= 0; remaining_q <= 0; period_q <= 0;
        end else if (stop_i) begin
            active_q <= 0; remaining_q <= 0;
        end else if (start_accept_o) begin
            active_q <= 1; periodic_q <= periodic_i;
            remaining_q <= first_delay_i; period_q <= period_i;
        end else if (active_q && enable_i) begin
            if (remaining_q > 1)
                remaining_q <= remaining_q - 1'b1;
            else if (event_accept_o) begin
                if (periodic_q && !last_event_i) remaining_q <= reload;
                else begin active_q <= 0; remaining_q <= 0; end
            end
        end
    end
`ifndef SYNTHESIS
    initial if (WIDTH < 1 || WIDTH > 32) $fatal(1, "DIV WIDTH must be 1..32");
`ifndef FORMAL
    // Every simulation checks the condition on KEEP_PERIOD=0.
    reg [WIDTH-1:0] started_with;
    always @(posedge clk_i) begin
        if (start_accept_o) started_with <= period_i;
        if (KEEP_PERIOD == 0 && reset_n_i && active_q && !stop_i && period_i !== started_with)
            $fatal(1, "the period changed during a transfer");
    end
`endif
`endif
endmodule
