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
  wire [0:0] PI_clk = clock;
  reg [0:0] PI_reset_n;
  gclk_store_fv UUT (
    .clk(PI_clk),
    .reset_n(PI_reset_n)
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
    UUT.clk_q = 1'b0;
    // UUT.dut.$auto$clk2fflogic.\cc:101:sample_data$$0/active_bank_q[1:0]#sampled$1025  = 2'b00;
    // UUT.dut.$auto$clk2fflogic.\cc:101:sample_data$$0/write_addr_q[4:0]#sampled$1005  = 5'b00000;
    // UUT.dut.$auto$clk2fflogic.\cc:101:sample_data$$0/write_bank_q[0:0]#sampled$995  = 1'b0;
    // UUT.dut.$auto$clk2fflogic.\cc:101:sample_data$$0/write_channel_q[0:0]#sampled$985  = 1'b0;
    // UUT.dut.$auto$clk2fflogic.\cc:101:sample_data$$0/write_data_q[15:0]#sampled$1015  = 16'b0000000000000000;
    // UUT.dut.$auto$clk2fflogic.\cc:101:sample_data$/active_bank_q#sampled$1023  = 2'b00;
    // UUT.dut.$auto$clk2fflogic.\cc:101:sample_data$/write_accept_o#sampled$1043  = 1'b0;
    // UUT.dut.$auto$clk2fflogic.\cc:101:sample_data$/write_addr_q#sampled$1003  = 5'b00000;
    // UUT.dut.$auto$clk2fflogic.\cc:101:sample_data$/write_bank_q#sampled$993  = 1'b0;
    // UUT.dut.$auto$clk2fflogic.\cc:101:sample_data$/write_channel_q#sampled$983  = 1'b1;
    // UUT.dut.$auto$clk2fflogic.\cc:101:sample_data$/write_data_q#sampled$1013  = 16'b0000000000000000;
    // UUT.dut.$auto$clk2fflogic.\cc:101:sample_data$/write_pending_q#sampled$1041  = 1'b0;
    // UUT.dut.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$1034#sampled$1035  = 1'b0;
    // UUT.dut.$auto$clk2fflogic.\cc:87:sample_control_edge$/clk_i#sampled$1045  = 1'b1;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$$0/words[0][15:0]#sampled$975  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$$0/words[10][15:0]#sampled$875  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$$0/words[11][15:0]#sampled$865  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$$0/words[12][15:0]#sampled$855  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$$0/words[13][15:0]#sampled$845  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$$0/words[14][15:0]#sampled$835  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$$0/words[15][15:0]#sampled$825  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$$0/words[16][15:0]#sampled$815  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$$0/words[17][15:0]#sampled$805  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$$0/words[18][15:0]#sampled$795  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$$0/words[19][15:0]#sampled$785  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$$0/words[1][15:0]#sampled$965  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$$0/words[20][15:0]#sampled$775  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$$0/words[21][15:0]#sampled$765  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$$0/words[22][15:0]#sampled$755  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$$0/words[23][15:0]#sampled$745  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$$0/words[24][15:0]#sampled$735  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$$0/words[25][15:0]#sampled$725  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$$0/words[26][15:0]#sampled$715  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$$0/words[27][15:0]#sampled$705  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$$0/words[28][15:0]#sampled$695  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$$0/words[29][15:0]#sampled$685  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$$0/words[2][15:0]#sampled$955  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$$0/words[30][15:0]#sampled$675  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$$0/words[31][15:0]#sampled$665  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$$0/words[3][15:0]#sampled$945  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$$0/words[4][15:0]#sampled$935  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$$0/words[5][15:0]#sampled$925  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$$0/words[6][15:0]#sampled$915  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$$0/words[7][15:0]#sampled$905  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$$0/words[8][15:0]#sampled$895  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$$0/words[9][15:0]#sampled$885  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[0]#sampled$973  = 16'b0111111111111111;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[10]#sampled$873  = 16'b1111111111111111;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[11]#sampled$863  = 16'b1111111111111111;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[12]#sampled$853  = 16'b1111111111111111;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[13]#sampled$843  = 16'b1111111111111111;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[14]#sampled$833  = 16'b1111111111111111;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[15]#sampled$823  = 16'b1111111111111111;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[16]#sampled$813  = 16'b1111111111111111;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[17]#sampled$803  = 16'b1111111111111111;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[18]#sampled$793  = 16'b1111111111111111;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[19]#sampled$783  = 16'b1111111111111111;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[1]#sampled$963  = 16'b1111111111111111;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[20]#sampled$773  = 16'b1111111111111111;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[21]#sampled$763  = 16'b1111111111111111;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[22]#sampled$753  = 16'b1111111111111111;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[23]#sampled$743  = 16'b1111111111111111;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[24]#sampled$733  = 16'b1111111111111111;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[25]#sampled$723  = 16'b1111111111111111;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[26]#sampled$713  = 16'b1111111111111111;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[27]#sampled$703  = 16'b1111111111111111;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[28]#sampled$693  = 16'b1111111111111111;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[29]#sampled$683  = 16'b1111111111111111;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[2]#sampled$953  = 16'b1111111111111111;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[30]#sampled$673  = 16'b1111111111111111;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[31]#sampled$663  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[3]#sampled$943  = 16'b1111111111111111;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[4]#sampled$933  = 16'b1111111111111111;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[5]#sampled$923  = 16'b1111111111111111;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[6]#sampled$913  = 16'b1111111111111111;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[7]#sampled$903  = 16'b1111111111111111;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[8]#sampled$893  = 16'b1111111111111111;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[9]#sampled$883  = 16'b1111111111111111;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:87:sample_control_edge$/clk_i#sampled$977  = 1'b1;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$$0/words[0][15:0]#sampled$975  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$$0/words[10][15:0]#sampled$875  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$$0/words[11][15:0]#sampled$865  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$$0/words[12][15:0]#sampled$855  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$$0/words[13][15:0]#sampled$845  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$$0/words[14][15:0]#sampled$835  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$$0/words[15][15:0]#sampled$825  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$$0/words[16][15:0]#sampled$815  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$$0/words[17][15:0]#sampled$805  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$$0/words[18][15:0]#sampled$795  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$$0/words[19][15:0]#sampled$785  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$$0/words[1][15:0]#sampled$965  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$$0/words[20][15:0]#sampled$775  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$$0/words[21][15:0]#sampled$765  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$$0/words[22][15:0]#sampled$755  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$$0/words[23][15:0]#sampled$745  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$$0/words[24][15:0]#sampled$735  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$$0/words[25][15:0]#sampled$725  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$$0/words[26][15:0]#sampled$715  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$$0/words[27][15:0]#sampled$705  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$$0/words[28][15:0]#sampled$695  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$$0/words[29][15:0]#sampled$685  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$$0/words[2][15:0]#sampled$955  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$$0/words[30][15:0]#sampled$675  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$$0/words[31][15:0]#sampled$665  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$$0/words[3][15:0]#sampled$945  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$$0/words[4][15:0]#sampled$935  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$$0/words[5][15:0]#sampled$925  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$$0/words[6][15:0]#sampled$915  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$$0/words[7][15:0]#sampled$905  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$$0/words[8][15:0]#sampled$895  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$$0/words[9][15:0]#sampled$885  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[0]#sampled$973  = 16'b1111111111111111;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[10]#sampled$873  = 16'b1111111111111111;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[11]#sampled$863  = 16'b1111111111111111;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[12]#sampled$853  = 16'b1111111111111111;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[13]#sampled$843  = 16'b1111111111111111;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[14]#sampled$833  = 16'b1111111111111111;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[15]#sampled$823  = 16'b1111111111111111;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[16]#sampled$813  = 16'b1111111111111111;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[17]#sampled$803  = 16'b1111111111111111;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[18]#sampled$793  = 16'b1111111111111111;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[19]#sampled$783  = 16'b1111111111111111;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[1]#sampled$963  = 16'b1111111111111111;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[20]#sampled$773  = 16'b1111111111111111;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[21]#sampled$763  = 16'b1111111111111111;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[22]#sampled$753  = 16'b1111111111111111;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[23]#sampled$743  = 16'b1111111111111111;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[24]#sampled$733  = 16'b1111111111111111;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[25]#sampled$723  = 16'b1111111111111111;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[26]#sampled$713  = 16'b1111111111111111;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[27]#sampled$703  = 16'b1111111111111111;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[28]#sampled$693  = 16'b1111111111111111;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[29]#sampled$683  = 16'b1111111111111111;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[2]#sampled$953  = 16'b1111111111111111;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[30]#sampled$673  = 16'b1111111111111111;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[31]#sampled$663  = 16'b1111111111111111;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[3]#sampled$943  = 16'b1111111111111111;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[4]#sampled$933  = 16'b1111111111111111;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[5]#sampled$923  = 16'b1111111111111111;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[6]#sampled$913  = 16'b1111111111111111;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[7]#sampled$903  = 16'b1111111111111111;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[8]#sampled$893  = 16'b1111111111111111;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[9]#sampled$883  = 16'b1111111111111111;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:87:sample_control_edge$/clk_i#sampled$977  = 1'b1;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$$0/words[0][15:0]#sampled$975  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$$0/words[10][15:0]#sampled$875  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$$0/words[11][15:0]#sampled$865  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$$0/words[12][15:0]#sampled$855  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$$0/words[13][15:0]#sampled$845  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$$0/words[14][15:0]#sampled$835  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$$0/words[15][15:0]#sampled$825  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$$0/words[16][15:0]#sampled$815  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$$0/words[17][15:0]#sampled$805  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$$0/words[18][15:0]#sampled$795  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$$0/words[19][15:0]#sampled$785  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$$0/words[1][15:0]#sampled$965  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$$0/words[20][15:0]#sampled$775  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$$0/words[21][15:0]#sampled$765  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$$0/words[22][15:0]#sampled$755  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$$0/words[23][15:0]#sampled$745  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$$0/words[24][15:0]#sampled$735  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$$0/words[25][15:0]#sampled$725  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$$0/words[26][15:0]#sampled$715  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$$0/words[27][15:0]#sampled$705  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$$0/words[28][15:0]#sampled$695  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$$0/words[29][15:0]#sampled$685  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$$0/words[2][15:0]#sampled$955  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$$0/words[30][15:0]#sampled$675  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$$0/words[31][15:0]#sampled$665  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$$0/words[3][15:0]#sampled$945  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$$0/words[4][15:0]#sampled$935  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$$0/words[5][15:0]#sampled$925  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$$0/words[6][15:0]#sampled$915  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$$0/words[7][15:0]#sampled$905  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$$0/words[8][15:0]#sampled$895  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$$0/words[9][15:0]#sampled$885  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[0]#sampled$973  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[10]#sampled$873  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[11]#sampled$863  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[12]#sampled$853  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[13]#sampled$843  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[14]#sampled$833  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[15]#sampled$823  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[16]#sampled$813  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[17]#sampled$803  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[18]#sampled$793  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[19]#sampled$783  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[1]#sampled$963  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[20]#sampled$773  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[21]#sampled$763  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[22]#sampled$753  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[23]#sampled$743  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[24]#sampled$733  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[25]#sampled$723  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[26]#sampled$713  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[27]#sampled$703  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[28]#sampled$693  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[29]#sampled$683  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[2]#sampled$953  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[30]#sampled$673  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[31]#sampled$663  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[3]#sampled$943  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[4]#sampled$933  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[5]#sampled$923  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[6]#sampled$913  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[7]#sampled$903  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[8]#sampled$893  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[9]#sampled$883  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:87:sample_control_edge$/clk_i#sampled$977  = 1'b1;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$$0/words[0][15:0]#sampled$975  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$$0/words[10][15:0]#sampled$875  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$$0/words[11][15:0]#sampled$865  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$$0/words[12][15:0]#sampled$855  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$$0/words[13][15:0]#sampled$845  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$$0/words[14][15:0]#sampled$835  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$$0/words[15][15:0]#sampled$825  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$$0/words[16][15:0]#sampled$815  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$$0/words[17][15:0]#sampled$805  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$$0/words[18][15:0]#sampled$795  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$$0/words[19][15:0]#sampled$785  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$$0/words[1][15:0]#sampled$965  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$$0/words[20][15:0]#sampled$775  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$$0/words[21][15:0]#sampled$765  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$$0/words[22][15:0]#sampled$755  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$$0/words[23][15:0]#sampled$745  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$$0/words[24][15:0]#sampled$735  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$$0/words[25][15:0]#sampled$725  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$$0/words[26][15:0]#sampled$715  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$$0/words[27][15:0]#sampled$705  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$$0/words[28][15:0]#sampled$695  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$$0/words[29][15:0]#sampled$685  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$$0/words[2][15:0]#sampled$955  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$$0/words[30][15:0]#sampled$675  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$$0/words[31][15:0]#sampled$665  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$$0/words[3][15:0]#sampled$945  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$$0/words[4][15:0]#sampled$935  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$$0/words[5][15:0]#sampled$925  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$$0/words[6][15:0]#sampled$915  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$$0/words[7][15:0]#sampled$905  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$$0/words[8][15:0]#sampled$895  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$$0/words[9][15:0]#sampled$885  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[0]#sampled$973  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[10]#sampled$873  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[11]#sampled$863  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[12]#sampled$853  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[13]#sampled$843  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[14]#sampled$833  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[15]#sampled$823  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[16]#sampled$813  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[17]#sampled$803  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[18]#sampled$793  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[19]#sampled$783  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[1]#sampled$963  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[20]#sampled$773  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[21]#sampled$763  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[22]#sampled$753  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[23]#sampled$743  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[24]#sampled$733  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[25]#sampled$723  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[26]#sampled$713  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[27]#sampled$703  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[28]#sampled$693  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[29]#sampled$683  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[2]#sampled$953  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[30]#sampled$673  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[31]#sampled$663  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[3]#sampled$943  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[4]#sampled$933  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[5]#sampled$923  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[6]#sampled$913  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[7]#sampled$903  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[8]#sampled$893  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[9]#sampled$883  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:87:sample_control_edge$/clk_i#sampled$977  = 1'b1;
    UUT.p_fetch_data_0 = 16'b0000000000000000;
    UUT.p_pending_channel = 1'b0;
    UUT.p_promote_accept = 2'b00;
    UUT.p_reset_n = 1'b0;
    UUT.p_valid = 1'b0;
    UUT.p_write_addr = 5'b00000;
    UUT.p_write_pending = 1'b0;
    UUT.p_write_reject = 1'b0;
    UUT.p_write_valid = 1'b0;
    UUT.fetch_addr_0 = 5'b11111;
    UUT.fetch_addr_1 = 5'b11111;

    // state 0
    PI_reset_n = 1'b0;
    UUT.promote = 2'b00;
    UUT.staging_locked = 2'b00;
    UUT.write_addr = 5'b11111;
    UUT.write_channel = 1'b0;
    UUT.write_data = 16'b0000000000000000;
    UUT.write_valid = 1'b0;
  end
  always @(posedge clock) begin
    // state 1
    if (cycle == 0) begin
      PI_reset_n <= 1'b1;
      UUT.promote <= 2'b00;
      UUT.staging_locked <= 2'b00;
      UUT.write_addr <= 5'b11111;
      UUT.write_channel <= 1'b1;
      UUT.write_data <= 16'b0000000000000000;
      UUT.write_valid <= 1'b1;
    end

    // state 2
    if (cycle == 1) begin
      PI_reset_n <= 1'b1;
      UUT.promote <= 2'b11;
      UUT.staging_locked <= 2'b00;
      UUT.write_addr <= 5'b11111;
      UUT.write_channel <= 1'b0;
      UUT.write_data <= 16'b0000000000000000;
      UUT.write_valid <= 1'b0;
    end

    // state 3
    if (cycle == 2) begin
      PI_reset_n <= 1'b1;
      UUT.promote <= 2'b01;
      UUT.staging_locked <= 2'b01;
      UUT.write_addr <= 5'b11111;
      UUT.write_channel <= 1'b1;
      UUT.write_data <= 16'b0000000000000000;
      UUT.write_valid <= 1'b1;
    end

    // state 4
    if (cycle == 3) begin
      PI_reset_n <= 1'b1;
      UUT.promote <= 2'b00;
      UUT.staging_locked <= 2'b00;
      UUT.write_addr <= 5'b00000;
      UUT.write_channel <= 1'b0;
      UUT.write_data <= 16'b0000000000000000;
      UUT.write_valid <= 1'b0;
    end

    genclock <= cycle < 4;
    cycle <= cycle + 1;
  end
endmodule
