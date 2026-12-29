`default_nettype none
`timescale 1ns / 1ps
// The bench for a netlist with delays. The tests read the channel pins once a clock, just before the next
// edge, because two wires of a pair never switch at quite the same moment. What that hides is measured here:
// how late a pin settles after its clock edge, and how far apart the two wires of a pair switch.
module tb ();
  reg clk, rst_n, ena;
  reg [7:0] ui_in, uio_in;
  wire [7:0] uo_out, pins, drives;
  reg [7:0] uio_out, uio_oe;

  tt_um_hsyad_protocol_emulator user_project (
      .ui_in(ui_in), .uo_out(uo_out), .uio_in(uio_in), .uio_out(pins), .uio_oe(drives),
      .ena(ena), .clk(clk), .rst_n(rst_n)
  );

  always @(posedge clk) begin uio_out <= pins; uio_oe <= drives; end

  realtime edge_at = 0, settle = 0, skew = 0, moved [7:0];
  integer i;
  initial for (i = 0; i < 8; i = i + 1) moved[i] = 0;
  always @(posedge clk) edge_at = $realtime;
  genvar p;
  generate for (p = 0; p < 8; p = p + 1) begin : g_pin
    always @(pins[p] or drives[p]) if (rst_n === 1 && $realtime - edge_at < 100) begin
      moved[p] = $realtime;
      if (moved[p] - edge_at > settle) settle = moved[p] - edge_at;
      if ((p == 1 || p == 5) && moved[p-1] >= edge_at && moved[p] - moved[p-1] > skew) skew = moved[p] - moved[p-1];
      if ((p == 0 || p == 4) && moved[p+1] >= edge_at && moved[p] - moved[p+1] > skew) skew = moved[p] - moved[p+1];
    end
  end endgenerate
  final $display("PINS settle within %.2f ns of the clock edge; a pair switches within %.2f ns", settle, skew);
endmodule
