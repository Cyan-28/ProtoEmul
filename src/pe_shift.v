`timescale 1ns/1ps
// Fixed representative full-duplex SHIFT: 32-bit TX and RX storage.
// Width encoding: 00=8, 01=16, 10=32, 11=reserved (no operations; serial=0).
// No counter/divider: individual enables are synchronous system-clock events.
module pe_shift (
    input  wire        clk_i,
    input  wire        reset_n_i,
    input  wire [1:0]  width_i,
    input  wire        lsb_first_i,
    input  wire        tx_load_i,
    input  wire [31:0] tx_data_i,
    input  wire        tx_advance_i,
    input  wire        rx_clear_i,
    input  wire        rx_sample_i,
    input  wire        serial_i,
    output wire        serial_o,
    output wire [31:0] tx_data_o,
    output wire [31:0] rx_data_o
);
    reg [31:0] tx_q;
    reg [31:0] rx_q;
    reg [31:0] width_mask;
    reg [31:0] rx_insert;
    reg tx_msb;
    wire width_valid = (width_i != 2'b11);

    always @* begin
        width_mask = 32'b0;
        rx_insert = 32'b0;
        tx_msb = 1'b0;
        case (width_i)
            2'b00: begin
                width_mask = 32'h000000ff;
                rx_insert = {24'b0, serial_i, 7'b0};
                tx_msb = tx_q[7];
            end
            2'b01: begin
                width_mask = 32'h0000ffff;
                rx_insert = {16'b0, serial_i, 15'b0};
                tx_msb = tx_q[15];
            end
            2'b10: begin
                width_mask = 32'hffffffff;
                rx_insert = {serial_i, 31'b0};
                tx_msb = tx_q[31];
            end
            default: begin end
        endcase
    end
    assign serial_o = reset_n_i && width_valid && (lsb_first_i ? tx_q[0] : tx_msb);
    assign tx_data_o = tx_q;
    assign rx_data_o = rx_q;

    always @(posedge clk_i or negedge reset_n_i) begin
        if (!reset_n_i) begin
            tx_q <= 32'b0;
            rx_q <= 32'b0;
        end else begin
            if (width_valid) begin
                if (tx_load_i)
                    tx_q <= tx_data_i & width_mask;
                else if (tx_advance_i)
                    tx_q <= (lsb_first_i ? (tx_q >> 1) : (tx_q << 1)) & width_mask;
            end
            // Clearing RX is a local control operation and works at any width.
            if (rx_clear_i)
                rx_q <= 32'b0;
            else if (width_valid && rx_sample_i)
                rx_q <= (lsb_first_i ? ((rx_q >> 1) | rx_insert) :
                         {rx_q[30:0], serial_i}) & width_mask;
        end
    end
endmodule
