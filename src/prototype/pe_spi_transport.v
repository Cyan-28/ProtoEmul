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
    reg [63:0] request_q;
    // Of the response only the result and the payload are kept. The rest is 5a, then the tag and
    // the opcode of the request, which is needed for nothing else by the time they go out.
    reg [2:0] result_q;
    reg [31:0] payload_q;
    reg command_q, last_q;           // the request is complete one clock before the command
    wire rise = sck_q[1] && !sck_last_q;
    wire fall = !sck_q[1] && sck_last_q;
    // Which byte of the selection is going out: the response is bytes 9 to 16.
    wire [4:0] out_byte = bits_q[7:3];
    wire sending = !cs_q[1] && fall && bits_q >= 72 && bits_q < 136;
    wire [7:0] magic = 8'h5a, result_byte = {5'b0, result_q};
    // Passes a5 and the tag, waits out the result, then passes the opcode.
    wire header_shift = sending && (out_byte == 9 || out_byte == 10 || out_byte == 12);
    wire out_bit = (out_byte == 9) ? magic[~bits_q[2:0]] : (out_byte == 11) ? result_byte[~bits_q[2:0]] :
                   (out_byte >= 13) ? payload_q[31] : request_q[63];
    assign command_o = command_q;
    assign request_o = request_q;
    // Raw CS immediately disables the pad; no asynchronous state clocking.
    assign miso_oe_o = reset_n_i && !cs_n_i;
    always @(posedge clk_i or negedge reset_n_i) begin
        if (!reset_n_i) begin
            cs_q <= 3; sck_q <= 0; mosi_q <= 0; sck_last_q <= 0;
            bits_q <= 0; request_q <= 0; result_q <= 0; payload_q <= 0;
            command_q <= 0; last_q <= 0; miso_o <= 0;
        end else begin
            cs_q <= {cs_q[0], cs_n_i};
            sck_q <= {sck_q[0], sck_i};
            mosi_q <= {mosi_q[0], mosi_i};
            sck_last_q <= sck_q[1];
            command_q <= last_q; last_q <= 0;
            // Capture the result on the same edge that resolves the core offer.
            if (command_q) begin
                result_q <= response_i[42:40]; payload_q <= response_i[31:0];
            end else if (append_i) begin
                if (append_flushed_i) begin
                    result_q <= 3'd3;  // RETRY_FLUSH
                    payload_q <= 0;
                end else payload_q <= {payload_q[23:0], append_data_i};
            end
            if (cs_q[1]) begin
                // Keep the request: a command cut off here may still be moving bytes.
                bits_q <= 0; miso_o <= 0;
            end else begin
                if (rise && bits_q < 136) begin
                    bits_q <= bits_q + 1'b1;
                    if (bits_q == 63) last_q <= 1;
                end
                if (fall) miso_o <= sending && out_bit;
                if (sending && out_byte >= 13) payload_q <= {payload_q[30:0], 1'b0};
            end
            if ((!cs_q[1] && rise && bits_q < 64) || header_shift) request_q <= {request_q[62:0], mosi_q[1]};
        end
    end
endmodule
