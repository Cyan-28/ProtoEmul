`ifndef VERILATOR
module testbench;
  reg [4095:0] vcdfile;
  reg clock;
`else
module testbench(input clock, output reg genclock);
  initial genclock = 1;
`endif
  reg genclock = 1;
  reg [31:0] cycle = 0;
  reg [0:0] PI___pi_stop_i;
  reg [0:0] PI___pi_active_o;
  reg [0:0] PI___pi_event_i;
  reg [0:0] PI___pi_clk_i;
  reg [0:0] PI___pi_event_accept_o;
  reg [0:0] PI___pi_reset_n_i;
  reg [0:0] PI___pi_start_accept_o;
  reg [0:0] PI___pi_done_o;
  miter UUT (
    .__pi_stop_i(PI___pi_stop_i),
    .__pi_active_o(PI___pi_active_o),
    .__pi_event_i(PI___pi_event_i),
    .__pi_clk_i(PI___pi_clk_i),
    .__pi_event_accept_o(PI___pi_event_accept_o),
    .__pi_reset_n_i(PI___pi_reset_n_i),
    .__pi_start_accept_o(PI___pi_start_accept_o),
    .__pi_done_o(PI___pi_done_o)
  );
`ifndef VERILATOR
  initial begin
    if ($value$plusargs("vcd=%s", vcdfile)) begin
      $dumpfile(vcdfile);
      $dumpvars(0, testbench);
    end
    #5 clock = 0;
    while (genclock) begin
      #5 clock = 0;
      #5 clock = 1;
    end
  end
`endif
  initial begin
`ifndef VERILATOR
    #1;
`endif
    // UUT.$auto$xprop.\cc:207:encoded$367  = 1'b1;
    // UUT.$auto$xprop.\cc:888:process_cell$369  = 1'b0;
    UUT._witness_.anyinit_flatten_gate__procdff_111 = 1'b0;

    // state 0
    PI___pi_stop_i = 1'b0;
    PI___pi_active_o = 1'b1;
    PI___pi_event_i = 1'b1;
    PI___pi_clk_i = 1'b0;
    PI___pi_event_accept_o = 1'b0;
    PI___pi_reset_n_i = 1'b1;
    PI___pi_start_accept_o = 1'b0;
    PI___pi_done_o = 1'b1;
  end
  always @(posedge clock) begin
    // state 1
    if (cycle == 0) begin
      PI___pi_stop_i <= 1'b0;
      PI___pi_active_o <= 1'b0;
      PI___pi_event_i <= 1'b0;
      PI___pi_clk_i <= 1'b0;
      PI___pi_event_accept_o <= 1'b0;
      PI___pi_reset_n_i <= 1'b1;
      PI___pi_start_accept_o <= 1'b0;
      PI___pi_done_o <= 1'b0;
    end

    genclock <= cycle < 1;
    cycle <= cycle + 1;
  end
endmodule
