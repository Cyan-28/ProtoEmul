`timescale 1ns/1ps
// The complete chip on an FPGA, with real tristate pins and flip-flop program storage.
// Build with PE_SIM_FLOP_STORE defined. The clock is used as supplied: the host sets every
// bit rate in clocks, so any board clock works if the wanted rate is close to a whole
// number of clocks. No pin locations or voltages are assumed.
module pe_chip_fpga_top (
    input wire clk_i, reset_n_i,
    input wire host_cs_n_i, host_sck_i, host_mosi_i,
    output wire host_miso_o,
    inout wire [7:0] pins_io
);
    wire live, miso_enable;
    wire [7:0] outputs, data, enable;
    pe_reset_release reset_path (.clk_i(clk_i), .asynchronous_reset_n_i(reset_n_i), .reset_n_o(live));
    tt_um_hsyad_protocol_emulator chip (
        .ui_in({5'b0, host_mosi_i, host_sck_i, host_cs_n_i}), .uo_out(outputs),
        .uio_in(pins_io), .uio_out(data), .uio_oe(enable), .ena(1'b1), .clk(clk_i), .rst_n(live)
    );
    assign miso_enable = outputs[1];
    assign host_miso_o = miso_enable ? outputs[0] : 1'bz;
    genvar i;
    generate for (i = 0; i < 8; i = i + 1) begin : g_pin
        assign pins_io[i] = enable[i] ? data[i] : 1'bz;
    end endgenerate
endmodule
