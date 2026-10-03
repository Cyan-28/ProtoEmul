module miter (
  input  [  0:0] \__pi_active_o ,
  input  [  0:0] \__pi_clk_i ,
  input  [  5:0] \__pi_count_i ,
  input  [  0:0] \__pi_event_accept_o ,
  input  [  0:0] \__pi_event_i ,
  input  [  5:0] \__pi_remaining_o ,
  input  [  0:0] \__pi_reset_n_i ,
  input  [  0:0] \__pi_start_accept_o ,
  input  [  0:0] \__pi_start_i ,
  input  [  0:0] \__pi_stop_i ,
`ifdef DIRECT_CROSS_POINTS
`else
`endif
  output [  5:0] \__po_remaining_q__gold ,
  output [  5:0] \__po_remaining_q__gate
);
  \gold.pe_cnt.remaining_q gold (
    .\__pi_active_o (\__pi_active_o ),
    .\__pi_clk_i (\__pi_clk_i ),
    .\__pi_count_i (\__pi_count_i ),
    .\__pi_event_accept_o (\__pi_event_accept_o ),
    .\__pi_event_i (\__pi_event_i ),
    .\__pi_remaining_o (\__pi_remaining_o ),
    .\__pi_reset_n_i (\__pi_reset_n_i ),
    .\__pi_start_accept_o (\__pi_start_accept_o ),
    .\__pi_start_i (\__pi_start_i ),
    .\__pi_stop_i (\__pi_stop_i ),
`ifdef DIRECT_CROSS_POINTS
`else
`endif
    .\__po_remaining_q (\__po_remaining_q__gold )
  );
  \gate.pe_cnt.remaining_q gate (
    .\__pi_active_o (\__pi_active_o ),
    .\__pi_clk_i (\__pi_clk_i ),
    .\__pi_count_i (\__pi_count_i ),
    .\__pi_event_accept_o (\__pi_event_accept_o ),
    .\__pi_event_i (\__pi_event_i ),
    .\__pi_remaining_o (\__pi_remaining_o ),
    .\__pi_reset_n_i (\__pi_reset_n_i ),
    .\__pi_start_accept_o (\__pi_start_accept_o ),
    .\__pi_start_i (\__pi_start_i ),
    .\__pi_stop_i (\__pi_stop_i ),
`ifdef DIRECT_CROSS_POINTS
`else
`endif
    .\__po_remaining_q (\__po_remaining_q__gate )
  );
`ifdef ASSUME_DEFINED_INPUTS
  miter_def_prop #(1, "assume") \__pi_active_o__assume (\__pi_active_o );
  miter_def_prop #(1, "assume") \__pi_clk_i__assume (\__pi_clk_i );
  miter_def_prop #(6, "assume") \__pi_count_i__assume (\__pi_count_i );
  miter_def_prop #(1, "assume") \__pi_event_accept_o__assume (\__pi_event_accept_o );
  miter_def_prop #(1, "assume") \__pi_event_i__assume (\__pi_event_i );
  miter_def_prop #(6, "assume") \__pi_remaining_o__assume (\__pi_remaining_o );
  miter_def_prop #(1, "assume") \__pi_reset_n_i__assume (\__pi_reset_n_i );
  miter_def_prop #(1, "assume") \__pi_start_accept_o__assume (\__pi_start_accept_o );
  miter_def_prop #(1, "assume") \__pi_start_i__assume (\__pi_start_i );
  miter_def_prop #(1, "assume") \__pi_stop_i__assume (\__pi_stop_i );
`endif
`ifndef DIRECT_CROSS_POINTS
`endif
`ifdef CHECK_MATCH_POINTS
`endif
`ifdef CHECK_OUTPUTS
  miter_cmp_prop #(6, "assert") \__po_remaining_q__assert (\__po_remaining_q__gold , \__po_remaining_q__gate );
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
  miter_def_prop #(6, "cover") \__po_remaining_q__gold_cover (\__po_remaining_q__gold );
`endif
`ifdef COVER_DEF_GATE_OUTPUTS
  miter_def_prop #(6, "cover") \__po_remaining_q__gate_cover (\__po_remaining_q__gate );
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
module \gold.pe_cnt.remaining_q (
  input  [  0:0] \__pi_active_o ,
  input  [  0:0] \__pi_clk_i ,
  input  [  5:0] \__pi_count_i ,
  input  [  0:0] \__pi_event_accept_o ,
  input  [  0:0] \__pi_event_i ,
  input  [  5:0] \__pi_remaining_o ,
  input  [  0:0] \__pi_reset_n_i ,
  input  [  0:0] \__pi_start_accept_o ,
  input  [  0:0] \__pi_start_i ,
  input  [  0:0] \__pi_stop_i ,
  output [  5:0] \__po_remaining_q
);
endmodule
module \gate.pe_cnt.remaining_q (
  input  [  0:0] \__pi_active_o ,
  input  [  0:0] \__pi_clk_i ,
  input  [  5:0] \__pi_count_i ,
  input  [  0:0] \__pi_event_accept_o ,
  input  [  0:0] \__pi_event_i ,
  input  [  5:0] \__pi_remaining_o ,
  input  [  0:0] \__pi_reset_n_i ,
  input  [  0:0] \__pi_start_accept_o ,
  input  [  0:0] \__pi_start_i ,
  input  [  0:0] \__pi_stop_i ,
  output [  5:0] \__po_remaining_q
);
endmodule
