`timescale 1ns/1ps
// A fixed local pin group: no address or selector can escape this instance.
// Configuration is applied only with an accepted write, never combinationally.
module pe_pin_bank #(
    parameter integer PINS = 4,
    parameter [PINS-1:0] RESET_DATA = {PINS{1'b0}}
) (
    input wire clk_i, input wire reset_n_i,
    input wire hold_i, input wire write_i,
    input wire [PINS-1:0] mask_i, input wire [PINS-1:0] data_i,
    input wire [PINS-1:0] oe_i, input wire [PINS-1:0] open_drain_i,
    output wire write_accept_o,
    output reg [PINS-1:0] data_o, output reg [PINS-1:0] oe_o
);
    assign write_accept_o = reset_n_i && !hold_i && write_i;
    always @(posedge clk_i or negedge reset_n_i) begin
        if (!reset_n_i) begin data_o <= RESET_DATA; oe_o <= 0; end
        else if (write_accept_o) begin
            data_o <= (data_o & ~mask_i) | ((data_i & ~open_drain_i) & mask_i);
            oe_o <= (oe_o & ~mask_i) | (oe_i & mask_i);
        end
    end
endmodule
