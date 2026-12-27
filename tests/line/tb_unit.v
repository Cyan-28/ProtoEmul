`timescale 1ns/1ps
// The packet engine behind the real input synchronizer, as one channel sees it. Wires only.
module tb_unit;
    reg clk, rst_n; reg [3:0] pins;
    reg config_write; reg [3:0] config_index; reg [15:0] config_data;
    reg next, get;
    wire next_ready, get_ready, get_byte, get_end, good; wire [7:0] get_data;
    wire [3:0] levels;
    pe_input_sync #(.PINS(4)) sync (.clk_i(clk),.reset_n_i(rst_n),.asynchronous_i(pins),.rearm_i(1'b0),.levels_o(levels),.ready_o());
    pe_line_unit unit (.clk_i(clk),.reset_n_i(rst_n),
        .config_write_i(config_write),.config_index_i(config_index),.config_data_i(config_data),.config_accept_o(),
        .enabled_o(),.owner_o(),.long_low_o(),.match_o(),.owner_live_i(1'b1),.owner_init_i(1'b0),
        .put_i(1'b0),.put_data_i(8'b0),.put_ready_o(),.end_i(1'b0),.end_crc_i(1'b0),.end_ready_o(),
        .next_i(next),.next_ready_o(next_ready),.get_i(get),.get_ready_o(get_ready),.get_byte_o(get_byte),
        .get_data_o(get_data),.get_end_o(get_end),.good_o(good),.underrun_o(),.busy_o(),
        .levels_i(levels),.pins_i(pins),.pos_o(),.neg_o(),.oe_o());
endmodule
