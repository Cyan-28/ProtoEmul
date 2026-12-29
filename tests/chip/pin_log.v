// Records the eight bidirectional wires for an outside decoder, and beside them what the chip drives
// (0 when it does not). Used only when run.py gets PIN_LOG=1.
`timescale 1ns / 1ps
module pin_log;
  integer file, i;
  reg [15:0] last;
  wire [15:0] pins = {tb.uio_out & tb.uio_oe, tb.uio_in};
  initial begin
    file = $fopen("pins.vcd");
    $fdisplay(file, "$timescale 1 ns $end\n$scope module pins $end");
    for (i = 0; i < 8; i = i + 1) $fdisplay(file, "$var wire 1 %c p%0d $end", 8'd65 + i[7:0], i);
    for (i = 0; i < 8; i = i + 1) $fdisplay(file, "$var wire 1 %c out%0d $end", 8'd73 + i[7:0], i);
    $fdisplay(file, "$upscope $end\n$enddefinitions $end\n#0");
    last = 16'h00ff;
    for (i = 0; i < 16; i = i + 1) $fdisplay(file, "%b%c", last[i], 8'd65 + i[7:0]);
  end
  always @(pins) if (^pins !== 1'bx) begin
    $fdisplay(file, "#%0.0f", $realtime);
    for (i = 0; i < 16; i = i + 1)
      if (pins[i] !== last[i]) $fdisplay(file, "%b%c", pins[i], 8'd65 + i[7:0]);
    last = pins;
  end
endmodule
