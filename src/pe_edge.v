`timescale 1ns/1ps
// Passive observer of ALREADY SYNCHRONIZED pins. This is not a synchronizer.
module pe_edge #(
    parameter integer PINS = 4
) (
    input wire clk_i, input wire reset_n_i,
    input wire sample_enable_i, input wire rearm_i,
    input wire [PINS-1:0] levels_i,
    output wire [PINS-1:0] rising_o, output wire [PINS-1:0] falling_o,
    output wire history_valid_o
);
    reg [PINS-1:0] previous_q;
    reg valid_q;
    wire observe = reset_n_i && sample_enable_i && valid_q && !rearm_i;
    assign rising_o = {PINS{observe}} & levels_i & ~previous_q;
    assign falling_o = {PINS{observe}} & ~levels_i & previous_q;
    assign history_valid_o = valid_q;
    always @(posedge clk_i or negedge reset_n_i) begin
        if (!reset_n_i) begin previous_q <= 0; valid_q <= 0; end
        else if (rearm_i || sample_enable_i) begin
            previous_q <= levels_i;
            valid_q <= 1;
        end
    end
`ifndef SYNTHESIS
    initial if (PINS < 1) $fatal(1, "EDGE PINS must be positive");
`endif
endmodule
