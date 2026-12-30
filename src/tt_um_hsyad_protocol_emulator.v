`default_nettype none
// Tiny Tapeout integration candidate: two channels, 64 words, latch
// storage, packet queues of 2 KB each way and a packet line engine for each.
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
    wire [1:0] received, empty, fault;
    // Reset starts at once, but ends on a clock edge, two clocks after the pin is released.
    // The pin can change at any time, so without this parts of the chip could leave reset
    // on different clocks.
    (* ASYNC_REG = "TRUE" *) reg [1:0] reset_sync_q;
    always @(posedge clk or negedge rst_n)
        if (!rst_n) reset_sync_q <= 2'b00; else reset_sync_q <= {reset_sync_q[0], 1'b1};
    wire reset_n = reset_sync_q[1];
`ifdef PE_SIM_FLOP_STORE
    // Long simulations only: the latch model is several times slower to simulate.
    localparam integer LATCHES = 0;
`else
    localparam integer LATCHES = 1;
`endif
`ifdef PE_SHORT_QUEUES
    // Tests that compare the processor with a model on every clock. The model has 32-byte queues with no delay.
    localparam integer QUEUE = 32;
`else
    localparam integer QUEUE = 2048;
`endif
    pe_spi_programmable_proto #(.DEPTH(64), .USE_LATCHES(LATCHES), .EXTENDED(1), .FIFO_DEPTH(QUEUE)) core (
        .clk_i(clk), .reset_n_i(reset_n),
        .host_cs_n_i(ui_in[0]), .host_sck_i(ui_in[1]), .host_mosi_i(ui_in[2]),
        .host_miso_o(miso), .host_miso_oe_o(miso_oe),
        .asynchronous_pins_i(uio_in), .pin_data_o(uio_out), .pin_oe_o(channel_oe),
        .received_o(received), .empty_o(empty), .fault_o(fault)
    );
    // Dedicated outputs cannot tristate. uo[1] exposes the MISO-valid/enable
    // signal for an external buffer if the host bus shares its MISO wire.
    assign uo_out = {fault, empty, received, (miso_oe & ena & rst_n), miso};
    // ena only disconnects pads; it is not a channel reset or execution control.
    assign uio_oe = channel_oe & {8{ena & rst_n}};
    wire _unused = &{1'b0, ui_in[7:3]};
endmodule
`default_nettype wire
