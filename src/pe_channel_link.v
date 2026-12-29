`timescale 1ns/1ps
// Moves bytes from one channel's receive queue to the other channel's send queue, with no host.
//
// It uses the host's end of both queues, so the two programs see nothing new. One byte at a time is
// held here: it is taken from one queue, and offered to the other until that has room.
module pe_channel_link (
    input wire clk_i, input wire reset_n_i,
    input wire on_i,                  // turning it off, or clearing the send queue, forgets the held byte
    input wire clear_i,
    input wire ready_i, output wire take_o, input wire taken_i, input wire [7:0] data_i,
    input wire space_i, output wire put_o, input wire put_done_i, output wire [7:0] data_o
`ifdef FORMAL
    , output wire [1:0] state_o       // for formal/channel_link_fv.sv to look at
`endif
);
    reg held_q, space_q;
    reg [7:0] data_q;
    assign take_o = on_i && !held_q && ready_i;
    // The send queue works out its room in a clock without a write, so leave one after each byte.
    assign put_o = on_i && held_q && space_i && space_q;
    assign data_o = data_q;
    always @(posedge clk_i) if (taken_i) data_q <= data_i;
    always @(posedge clk_i or negedge reset_n_i) begin
        if (!reset_n_i) begin held_q <= 0; space_q <= 0; end
        else begin
            space_q <= space_i && !put_o;
            if (!on_i || clear_i) held_q <= 0;
            else if (taken_i) held_q <= 1;
            else if (put_done_i) held_q <= 0;
        end
    end
`ifdef FORMAL
    assign state_o = {held_q, space_q};
`endif
endmodule
