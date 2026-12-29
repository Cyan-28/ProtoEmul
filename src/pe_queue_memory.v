`timescale 1ns/1ps
// One channel's queue bytes: 4096 of them, one read or write a clock.
// With PE_SRAM_MACRO this is the IHP SRAM block, and otherwise a model of it. The inputs must
// come straight from registers. Data appears late in the clock after the read was taken.
module pe_queue_memory #(
    parameter integer AW = 12
) (
    input wire clk_i, input wire read_i, input wire write_i,
    input wire [AW-1:0] address_i, input wire [7:0] data_i, output wire [7:0] data_o
);
`ifdef PE_SRAM_MACRO
    RM_IHPSG13_1P_4096x8_c3_bm_bist sram (
        .A_CLK(clk_i), .A_MEN(read_i || write_i), .A_WEN(write_i), .A_REN(read_i),
        .A_ADDR(address_i), .A_DIN(data_i), .A_BM(8'hff), .A_DLY(1'b1), .A_DOUT(data_o),
        .A_BIST_CLK(1'b0), .A_BIST_EN(1'b0), .A_BIST_MEN(1'b0), .A_BIST_WEN(1'b0), .A_BIST_REN(1'b0),
        .A_BIST_ADDR(12'b0), .A_BIST_DIN(8'b0), .A_BIST_BM(8'b0)
    );
`else
    reg [7:0] bytes [0:(1<<AW)-1];
    reg [7:0] data_q;
    assign data_o = data_q;
    always @(posedge clk_i) begin
        if (write_i) bytes[address_i] <= data_i;
        if (read_i) data_q <= bytes[address_i];
    end
`endif
endmodule
