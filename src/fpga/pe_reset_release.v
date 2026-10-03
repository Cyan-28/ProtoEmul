`timescale 1ns/1ps
// Assert reset asynchronously; release only after two destination clock edges.
module pe_reset_release (
    input wire clk_i, input wire asynchronous_reset_n_i,
    output wire reset_n_o
);
    (* ASYNC_REG="TRUE", preserve *) reg [1:0] release_q;
    always @(posedge clk_i or negedge asynchronous_reset_n_i)
        if(!asynchronous_reset_n_i) release_q<=0;
        else release_q<={release_q[0],1'b1};
    assign reset_n_o=release_q[1];
endmodule
