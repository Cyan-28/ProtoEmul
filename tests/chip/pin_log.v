// Records the eight bidirectional wires for an outside decoder. Used only when run.py gets PIN_LOG=1.
`timescale 1ns / 1ps
module pin_log;
  integer file, i;
  reg [7:0] last;
  initial begin
    file = $fopen("pins.vcd");
    $fdisplay(file, "$timescale 1 ns $end\n$scope module pins $end");
    for (i = 0; i < 8; i = i + 1) $fdisplay(file, "$var wire 1 %c p%0d $end", 8'd65 + i[7:0], i);
    $fdisplay(file, "$upscope $end\n$enddefinitions $end\n#0");
    for (i = 0; i < 8; i = i + 1) $fdisplay(file, "1%c", 8'd65 + i[7:0]);
    last = 8'hff;
  end
  always @(tb.uio_in) if (^tb.uio_in !== 1'bx) begin
    $fdisplay(file, "#%0.0f", $realtime);
    for (i = 0; i < 8; i = i + 1)
      if (tb.uio_in[i] !== last[i]) $fdisplay(file, "%b%c", tb.uio_in[i], 8'd65 + i[7:0]);
    last = tb.uio_in;
  end
endmodule
