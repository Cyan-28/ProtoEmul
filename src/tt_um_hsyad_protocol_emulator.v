`default_nettype none
// Tiny Tapeout integration candidate: two channels, 48 words, latch
// storage, 16-byte packet queues and one shared packet line engine.
module tt_um_hsyad_protocol_emulator (
    input wire [7:0] ui_in,
    output wire [7:0] uo_out,
    input wire [7:0] uio_in,
    output wire [7:0] uio_out,
    output wire [7:0] uio_oe,
    input wire ena, clk, rst_n
);
    wire miso, miso_oe;
    wire [7:0] channel_oe;
`ifdef PE_SIM_FLOP_STORE
    // Long simulations only: the latch model is several times slower to simulate.
    localparam integer LATCHES = 0;
`else
    localparam integer LATCHES = 1;
`endif
    // The pin resets everything at once, clock or no clock, but the release waits for
    // the clock, so that every part of the chip starts on the same edge. It also keeps
    // the slow path from the pin to the whole chip out of every clock period.
    (* ASYNC_REG = "TRUE" *) reg [1:0] release_q;
    always @(posedge clk or negedge rst_n)
        if (!rst_n) release_q <= 0; else release_q <= {release_q[0], 1'b1};
    wire core_reset_n = release_q[1];
    pe_spi_programmable_proto #(.DEPTH(48), .USE_LATCHES(LATCHES), .EXTENDED(1), .FIFO_DEPTH(16)) core (
        .clk_i(clk), .reset_n_i(core_reset_n),
        .host_cs_n_i(ui_in[0]), .host_sck_i(ui_in[1]), .host_mosi_i(ui_in[2]),
        .host_miso_o(miso), .host_miso_oe_o(miso_oe),
        .asynchronous_pins_i(uio_in), .pin_data_o(uio_out), .pin_oe_o(channel_oe)
    );
    // Dedicated outputs cannot tristate. uo[1] exposes the MISO-valid/enable
    // signal for an external buffer if the host bus shares its MISO wire.
    assign uo_out = {6'b0, (miso_oe & ena & rst_n), miso};
    // ena only disconnects pads; it is not a channel reset or execution control.
    assign uio_oe = channel_oe & {8{ena & rst_n}};
    wire _unused = &{1'b0, ui_in[7:3]};
endmodule
`default_nettype wire
