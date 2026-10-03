`timescale 1ns/1ps
// Independent level inputs only: not a coherent bus or a pulse handshake.
// Reset assertion is asynchronous; reset release must meet clock recovery/removal.
module pe_input_sync #(
    parameter integer PINS=4
) (
    input wire clk_i, input wire reset_n_i,
    input wire [PINS-1:0] asynchronous_i,
    // Keep sampling during hold. Discard queued observations on rearming.
    input wire rearm_i,
    output wire [PINS-1:0] levels_o,
    output wire ready_o
);
    // Physical flow must preserve these stages and constrain their placement.
    (* ASYNC_REG = "TRUE" *) reg [PINS-1:0] meta_q;
    (* ASYNC_REG = "TRUE" *) reg [PINS-1:0] synced_q;
    reg [1:0] settled_q;
    always @(posedge clk_i or negedge reset_n_i) begin
        if(!reset_n_i) begin
            meta_q<=0;
            synced_q<=0;
            settled_q<=0;
        end else begin
            meta_q<=asynchronous_i;
            synced_q<=meta_q;
            if(rearm_i) settled_q<=0;
            else settled_q<={settled_q[0],1'b1};
        end
    end
    // Only the second stage is visible to consumers. Consumers re-prime EDGE
    // history while !ready, and must not accept a transfer until ready.
    assign levels_o=synced_q;
    assign ready_o=reset_n_i && !rearm_i && settled_q[1];
`ifndef SYNTHESIS
    initial if(PINS<1) $fatal(1,"Input synchronizer PINS must be positive");
`endif
endmodule
