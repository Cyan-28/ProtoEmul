`timescale 1ns/1ps
// Wires only. rx listens to the transmitter when loop is high, else to ext_*.
module tb_line;
    reg clk, rst_n, loop, ext_pos, ext_neg, rx_enable;
    reg [23:0] step; reg [1:0] code; reg [2:0] stuff; reg idle_level, eop_level;
    reg [3:0] eop_zero, eop_drive, tx_skip, rx_skip;
    reg [31:0] poly, residue, init; reg [5:0] crc_bits; reg [7:0] sync;
    reg valid, last; reg [7:0] data;
    wire ready, busy, underrun, pos, neg, oe, rx_valid, active, done, ok;
    wire [7:0] rx_data;
    // The tests mark the last byte; the encoder wants an end level after it.
    reg ended, saw_gap; wire gap;
    assign underrun = saw_gap;
    always @(posedge clk or negedge rst_n)
        if (!rst_n) begin ended <= 0; saw_gap <= 0; end
        else begin
            if (valid && ready) begin ended <= last; if (!busy) saw_gap <= 0; end
            if (gap) saw_gap <= 1;
        end
    pe_line_tx tx (.clk_i(clk),.reset_n_i(rst_n),.enable_i(1'b1),.step_i(step),.code_i(code),.stuff_i(stuff),
        .idle_level_i(idle_level),.eop_zero_i(eop_zero),.eop_drive_i(eop_drive),.eop_level_i(eop_level),
        .crc_poly_i(poly),.crc_init_i(init),.crc_invert_i(1'b1),.crc_bits_i(crc_bits),.crc_skip_i(tx_skip),
        .valid_i(valid),.data_i(data),.end_i(ended),.ready_o(ready),.busy_o(busy),.underrun_o(gap),
        .pos_o(pos),.neg_o(neg),.oe_o(oe));
    pe_line_rx rx (.clk_i(clk),.reset_n_i(rst_n),.enable_i(rx_enable),
        .manchester_i(1'b0),.bit_valid_i(1'b0),.bit_value_i(1'b0),.bit_lost_i(1'b0),
        .pos_i(loop ? (oe ? pos : idle_level) : ext_pos),.neg_i(loop ? (oe ? neg : !idle_level) : ext_neg),
        .step_i(step),.nrzi_i(code==1),.stuff_i(stuff),.sync_i(sync),
        .crc_poly_i(poly),.crc_residue_i(residue),.crc_init_i(init),.crc_skip_i(rx_skip),
        .valid_o(rx_valid),.data_o(rx_data),.active_o(active),.done_o(done),.ok_o(ok));
endmodule
