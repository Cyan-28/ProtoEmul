module miter (
  input  [  0:0] \__pi_active_o ,
  input  [  0:0] \__pi_event_accept_o ,
  input  [  0:0] \__pi_event_i ,
  input  [  5:0] \__pi_remaining_o ,
  input  [  0:0] \__pi_reset_n_i ,
  input  [  0:0] \__pi_stop_i ,
`ifdef DIRECT_CROSS_POINTS
`else
`endif
  output [  0:0] \__po_done_o__gold ,
  output [  0:0] \__po_done_o__gate
);
  \gold.pe_cnt.done_o gold (
    .\__pi_active_o (\__pi_active_o ),
    .\__pi_event_accept_o (\__pi_event_accept_o ),
    .\__pi_event_i (\__pi_event_i ),
    .\__pi_remaining_o (\__pi_remaining_o ),
    .\__pi_reset_n_i (\__pi_reset_n_i ),
    .\__pi_stop_i (\__pi_stop_i ),
`ifdef DIRECT_CROSS_POINTS
`else
`endif
    .\__po_done_o (\__po_done_o__gold )
  );
  \gate.pe_cnt.done_o gate (
    .\__pi_active_o (\__pi_active_o ),
    .\__pi_event_accept_o (\__pi_event_accept_o ),
    .\__pi_event_i (\__pi_event_i ),
    .\__pi_remaining_o (\__pi_remaining_o ),
    .\__pi_reset_n_i (\__pi_reset_n_i ),
    .\__pi_stop_i (\__pi_stop_i ),
`ifdef DIRECT_CROSS_POINTS
`else
`endif
    .\__po_done_o (\__po_done_o__gate )
  );
`ifdef ASSUME_DEFINED_INPUTS
  miter_def_prop #(1, "assume") \__pi_active_o__assume (\__pi_active_o );
  miter_def_prop #(1, "assume") \__pi_event_accept_o__assume (\__pi_event_accept_o );
  miter_def_prop #(1, "assume") \__pi_event_i__assume (\__pi_event_i );
  miter_def_prop #(6, "assume") \__pi_remaining_o__assume (\__pi_remaining_o );
  miter_def_prop #(1, "assume") \__pi_reset_n_i__assume (\__pi_reset_n_i );
  miter_def_prop #(1, "assume") \__pi_stop_i__assume (\__pi_stop_i );
`endif
`ifndef DIRECT_CROSS_POINTS
`endif
`ifdef CHECK_MATCH_POINTS
`endif
`ifdef CHECK_OUTPUTS
  miter_cmp_prop #(1, "assert") \__po_done_o__assert (\__po_done_o__gold , \__po_done_o__gate );
`endif
`ifdef COVER_DEF_CROSS_POINTS
  `ifdef DIRECT_CROSS_POINTS
  `else
  `endif
`endif
`ifdef COVER_DEF_GOLD_MATCH_POINTS
`endif
`ifdef COVER_DEF_GATE_MATCH_POINTS
`endif
`ifdef COVER_DEF_GOLD_OUTPUTS
  miter_def_prop #(1, "cover") \__po_done_o__gold_cover (\__po_done_o__gold );
`endif
`ifdef COVER_DEF_GATE_OUTPUTS
  miter_def_prop #(1, "cover") \__po_done_o__gate_cover (\__po_done_o__gate );
`endif
endmodule
module miter_cmp_prop #(parameter WIDTH=1, parameter TYPE="assert") (input [WIDTH-1:0] in_gold, in_gate);
  reg okay;
  integer i;
  always @* begin
    okay = 1;
    for (i = 0; i < WIDTH; i = i+1)
      okay = okay && (in_gold[i] === 1'bx || in_gold[i] === in_gate[i]);
  end
  generate
    if (TYPE == "assert") always @* assert(okay);
    if (TYPE == "assume") always @* assume(okay);
    if (TYPE == "cover")  always @* cover(okay);
  endgenerate
endmodule
module miter_def_prop #(parameter WIDTH=1, parameter TYPE="assert") (input [WIDTH-1:0] in);
  wire okay = ^in !== 1'bx;
  generate
    if (TYPE == "assert") always @* assert(okay);
    if (TYPE == "assume") always @* assume(okay);
    if (TYPE == "cover")  always @* cover(okay);
  endgenerate
endmodule
module \gold.pe_cnt.done_o (
  input  [  0:0] \__pi_active_o ,
  input  [  0:0] \__pi_event_accept_o ,
  input  [  0:0] \__pi_event_i ,
  input  [  5:0] \__pi_remaining_o ,
  input  [  0:0] \__pi_reset_n_i ,
  input  [  0:0] \__pi_stop_i ,
  output [  0:0] \__po_done_o
);
endmodule
module \gate.pe_cnt.done_o (
  input  [  0:0] \__pi_active_o ,
  input  [  0:0] \__pi_event_accept_o ,
  input  [  0:0] \__pi_event_i ,
  input  [  5:0] \__pi_remaining_o ,
  input  [  0:0] \__pi_reset_n_i ,
  input  [  0:0] \__pi_stop_i ,
  output [  0:0] \__po_done_o
);
endmodule
