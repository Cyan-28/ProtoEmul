`timescale 1ns/1ps
// Provisional mode-0, MSB-first host transport. All state uses clk_i.
// Minimum SCK high/low and CS setup/hold/inactive time: four clk_i periods.
// One selection: 64 request bits, 8 turnaround bits, 64 response bits.
module pe_spi_transport (
    input wire clk_i, reset_n_i,
    input wire cs_n_i, sck_i, mosi_i,
    output reg miso_o, output wire miso_oe_o,
    output wire command_o, output wire [63:0] request_o,
    input wire [63:0] response_i,
    // On clocks just after a command, long before the response starts: add a byte to the
    // payload, or replace the whole answer because a program change emptied the queue.
    input wire append_i, append_flushed_i, input wire [7:0] append_data_i
);
    (* async_reg = "true" *) reg [1:0] cs_q, sck_q, mosi_q;
    reg sck_last_q;
    reg [7:0] bits_q;
    reg [63:0] request_q, response_q;
    reg command_q, last_q;           // the request is complete one clock before the command
    wire rise = sck_q[1] && !sck_last_q;
    wire fall = !sck_q[1] && sck_last_q;
    assign command_o = command_q;
    assign request_o = request_q;
    // Raw CS immediately disables the pad; no asynchronous state clocking.
    assign miso_oe_o = reset_n_i && !cs_n_i;
    always @(posedge clk_i or negedge reset_n_i) begin
        if (!reset_n_i) begin
            cs_q <= 3; sck_q <= 0; mosi_q <= 0; sck_last_q <= 0;
            bits_q <= 0; request_q <= 0; response_q <= 0;
            command_q <= 0; last_q <= 0; miso_o <= 0;
        end else begin
            cs_q <= {cs_q[0], cs_n_i};
            sck_q <= {sck_q[0], sck_i};
            mosi_q <= {mosi_q[0], mosi_i};
            sck_last_q <= sck_q[1];
            command_q <= last_q; last_q <= 0;
            // Capture the result on the same edge that resolves the core offer.
            if (command_q) response_q <= response_i;
            else if (append_i) begin
                if (append_flushed_i) begin
                    response_q[47:40] <= 8'd3;  // RETRY_FLUSH
                    response_q[31:0] <= 0;
                end else response_q[31:0] <= {response_q[23:0], append_data_i};
            end
            if (cs_q[1]) begin
                // Keep the request: a command cut off here may still be moving bytes.
                bits_q <= 0; miso_o <= 0;
            end else begin
                if (rise && bits_q < 136) begin
                    bits_q <= bits_q + 1'b1;
                    if (bits_q < 64) request_q <= {request_q[62:0], mosi_q[1]};
                    if (bits_q == 63) last_q <= 1;
                end
                if (fall) begin
                    if (bits_q >= 72 && bits_q < 136) begin
                        miso_o <= response_q[63];
                        response_q <= {response_q[62:0], 1'b0};
                    end else miso_o <= 0;
                end
            end
        end
    end
endmodule
