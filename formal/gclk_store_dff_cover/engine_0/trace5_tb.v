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
    // UUT.dut.$auto$clk2fflogic.\cc:101:sample_data$$0/active_bank_q[1:0]#sampled$753  = 2'b00;
    // UUT.dut.$auto$clk2fflogic.\cc:101:sample_data$$0/write_addr_q[4:0]#sampled$733  = 5'b00000;
    // UUT.dut.$auto$clk2fflogic.\cc:101:sample_data$$0/write_bank_q[0:0]#sampled$723  = 1'b0;
    // UUT.dut.$auto$clk2fflogic.\cc:101:sample_data$$0/write_channel_q[0:0]#sampled$713  = 1'b0;
    // UUT.dut.$auto$clk2fflogic.\cc:101:sample_data$$0/write_data_q[15:0]#sampled$743  = 16'b0000000000000000;
    // UUT.dut.$auto$clk2fflogic.\cc:101:sample_data$/active_bank_q#sampled$751  = 2'b00;
    // UUT.dut.$auto$clk2fflogic.\cc:101:sample_data$/write_accept_o#sampled$771  = 1'b0;
    // UUT.dut.$auto$clk2fflogic.\cc:101:sample_data$/write_addr_q#sampled$731  = 5'b00000;
    // UUT.dut.$auto$clk2fflogic.\cc:101:sample_data$/write_bank_q#sampled$721  = 1'b0;
    // UUT.dut.$auto$clk2fflogic.\cc:101:sample_data$/write_channel_q#sampled$711  = 1'b1;
    // UUT.dut.$auto$clk2fflogic.\cc:101:sample_data$/write_data_q#sampled$741  = 16'b0000000000000000;
    // UUT.dut.$auto$clk2fflogic.\cc:101:sample_data$/write_pending_q#sampled$769  = 1'b0;
    // UUT.dut.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$762#sampled$763  = 1'b0;
    // UUT.dut.$auto$clk2fflogic.\cc:87:sample_control_edge$/clk_i#sampled$773  = 1'b1;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$$0/words[0][15:0]#sampled$703  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$$0/words[10][15:0]#sampled$603  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$$0/words[11][15:0]#sampled$593  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$$0/words[12][15:0]#sampled$583  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$$0/words[13][15:0]#sampled$573  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$$0/words[14][15:0]#sampled$563  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$$0/words[15][15:0]#sampled$553  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$$0/words[1][15:0]#sampled$693  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$$0/words[2][15:0]#sampled$683  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$$0/words[3][15:0]#sampled$673  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$$0/words[4][15:0]#sampled$663  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$$0/words[5][15:0]#sampled$653  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$$0/words[6][15:0]#sampled$643  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$$0/words[7][15:0]#sampled$633  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$$0/words[8][15:0]#sampled$623  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$$0/words[9][15:0]#sampled$613  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[0]#sampled$701  = 16'b0111111111111111;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[10]#sampled$601  = 16'b1111111111111111;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[11]#sampled$591  = 16'b1111111111111111;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[12]#sampled$581  = 16'b1111111111111111;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[13]#sampled$571  = 16'b1111111111111111;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[14]#sampled$561  = 16'b1111111111111111;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[15]#sampled$551  = 16'b0111111111111111;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[1]#sampled$691  = 16'b1111111111111111;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[2]#sampled$681  = 16'b1111111111111111;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[3]#sampled$671  = 16'b1111111111111111;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[4]#sampled$661  = 16'b1111111111111111;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[5]#sampled$651  = 16'b1111111111111111;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[6]#sampled$641  = 16'b1111111111111111;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[7]#sampled$631  = 16'b1111111111111111;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[8]#sampled$621  = 16'b1111111111111111;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[9]#sampled$611  = 16'b1111111111111111;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:87:sample_control_edge$/clk_i#sampled$705  = 1'b1;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$$0/words[0][15:0]#sampled$703  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$$0/words[10][15:0]#sampled$603  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$$0/words[11][15:0]#sampled$593  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$$0/words[12][15:0]#sampled$583  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$$0/words[13][15:0]#sampled$573  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$$0/words[14][15:0]#sampled$563  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$$0/words[15][15:0]#sampled$553  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$$0/words[1][15:0]#sampled$693  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$$0/words[2][15:0]#sampled$683  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$$0/words[3][15:0]#sampled$673  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$$0/words[4][15:0]#sampled$663  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$$0/words[5][15:0]#sampled$653  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$$0/words[6][15:0]#sampled$643  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$$0/words[7][15:0]#sampled$633  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$$0/words[8][15:0]#sampled$623  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$$0/words[9][15:0]#sampled$613  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[0]#sampled$701  = 16'b1111111111111111;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[10]#sampled$601  = 16'b1111111111111111;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[11]#sampled$591  = 16'b1111111111111111;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[12]#sampled$581  = 16'b1111111111111111;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[13]#sampled$571  = 16'b1111111111111111;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[14]#sampled$561  = 16'b1111111111111111;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[15]#sampled$551  = 16'b1111111111111111;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[1]#sampled$691  = 16'b1111111111111111;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[2]#sampled$681  = 16'b1111111111111111;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[3]#sampled$671  = 16'b1111111111111111;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[4]#sampled$661  = 16'b1111111111111111;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[5]#sampled$651  = 16'b1111111111111111;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[6]#sampled$641  = 16'b1111111111111111;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[7]#sampled$631  = 16'b1111111111111111;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[8]#sampled$621  = 16'b1111111111111111;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[9]#sampled$611  = 16'b1111111111111111;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:87:sample_control_edge$/clk_i#sampled$705  = 1'b1;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$$0/words[0][15:0]#sampled$703  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$$0/words[10][15:0]#sampled$603  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$$0/words[11][15:0]#sampled$593  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$$0/words[12][15:0]#sampled$583  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$$0/words[13][15:0]#sampled$573  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$$0/words[14][15:0]#sampled$563  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$$0/words[15][15:0]#sampled$553  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$$0/words[1][15:0]#sampled$693  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$$0/words[2][15:0]#sampled$683  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$$0/words[3][15:0]#sampled$673  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$$0/words[4][15:0]#sampled$663  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$$0/words[5][15:0]#sampled$653  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$$0/words[6][15:0]#sampled$643  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$$0/words[7][15:0]#sampled$633  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$$0/words[8][15:0]#sampled$623  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$$0/words[9][15:0]#sampled$613  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[0]#sampled$701  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[10]#sampled$601  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[11]#sampled$591  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[12]#sampled$581  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[13]#sampled$571  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[14]#sampled$561  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[15]#sampled$551  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[1]#sampled$691  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[2]#sampled$681  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[3]#sampled$671  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[4]#sampled$661  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[5]#sampled$651  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[6]#sampled$641  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[7]#sampled$631  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[8]#sampled$621  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[9]#sampled$611  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:87:sample_control_edge$/clk_i#sampled$705  = 1'b1;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$$0/words[0][15:0]#sampled$703  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$$0/words[10][15:0]#sampled$603  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$$0/words[11][15:0]#sampled$593  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$$0/words[12][15:0]#sampled$583  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$$0/words[13][15:0]#sampled$573  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$$0/words[14][15:0]#sampled$563  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$$0/words[15][15:0]#sampled$553  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$$0/words[1][15:0]#sampled$693  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$$0/words[2][15:0]#sampled$683  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$$0/words[3][15:0]#sampled$673  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$$0/words[4][15:0]#sampled$663  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$$0/words[5][15:0]#sampled$653  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$$0/words[6][15:0]#sampled$643  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$$0/words[7][15:0]#sampled$633  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$$0/words[8][15:0]#sampled$623  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$$0/words[9][15:0]#sampled$613  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[0]#sampled$701  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[10]#sampled$601  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[11]#sampled$591  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[12]#sampled$581  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[13]#sampled$571  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[14]#sampled$561  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[15]#sampled$551  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[1]#sampled$691  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[2]#sampled$681  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[3]#sampled$671  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[4]#sampled$661  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[5]#sampled$651  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[6]#sampled$641  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[7]#sampled$631  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[8]#sampled$621  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[9]#sampled$611  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:87:sample_control_edge$/clk_i#sampled$705  = 1'b1;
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
      UUT.write_addr <= 5'b01111;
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
      UUT.write_valid <= 1'b1;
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
