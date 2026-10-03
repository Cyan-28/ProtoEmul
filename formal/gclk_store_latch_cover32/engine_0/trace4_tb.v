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
    // UUT.dut.$auto$clk2fflogic.\cc:101:sample_data$$0/active_bank_q[1:0]#sampled$1409  = 2'b00;
    // UUT.dut.$auto$clk2fflogic.\cc:101:sample_data$$0/write_addr_q[4:0]#sampled$1389  = 5'b00000;
    // UUT.dut.$auto$clk2fflogic.\cc:101:sample_data$$0/write_bank_q[0:0]#sampled$1379  = 1'b0;
    // UUT.dut.$auto$clk2fflogic.\cc:101:sample_data$$0/write_channel_q[0:0]#sampled$1369  = 1'b0;
    // UUT.dut.$auto$clk2fflogic.\cc:101:sample_data$$0/write_data_q[15:0]#sampled$1399  = 16'b0000000000000000;
    // UUT.dut.$auto$clk2fflogic.\cc:101:sample_data$/active_bank_q#sampled$1407  = 2'b00;
    // UUT.dut.$auto$clk2fflogic.\cc:101:sample_data$/write_accept_o#sampled$1427  = 1'b0;
    // UUT.dut.$auto$clk2fflogic.\cc:101:sample_data$/write_addr_q#sampled$1387  = 5'b00000;
    // UUT.dut.$auto$clk2fflogic.\cc:101:sample_data$/write_bank_q#sampled$1377  = 1'b1;
    // UUT.dut.$auto$clk2fflogic.\cc:101:sample_data$/write_channel_q#sampled$1367  = 1'b0;
    // UUT.dut.$auto$clk2fflogic.\cc:101:sample_data$/write_data_q#sampled$1397  = 16'b0000000000000000;
    // UUT.dut.$auto$clk2fflogic.\cc:101:sample_data$/write_pending_q#sampled$1425  = 1'b0;
    // UUT.dut.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$1418#sampled$1419  = 1'b0;
    // UUT.dut.$auto$clk2fflogic.\cc:87:sample_control_edge$/clk_i#sampled$1429  = 1'b1;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[0]#sampled$1057  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[10]#sampled$1277  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[11]#sampled$1267  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[12]#sampled$1257  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[13]#sampled$1247  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[14]#sampled$1237  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[15]#sampled$1227  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[16]#sampled$1217  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[17]#sampled$1207  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[18]#sampled$1197  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[19]#sampled$1187  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[1]#sampled$1047  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[20]#sampled$1177  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[21]#sampled$1167  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[22]#sampled$1157  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[23]#sampled$1147  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[24]#sampled$1137  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[25]#sampled$1127  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[26]#sampled$1117  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[27]#sampled$1107  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[28]#sampled$1097  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[29]#sampled$1087  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[2]#sampled$1357  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[30]#sampled$1077  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[31]#sampled$1067  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[3]#sampled$1347  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[4]#sampled$1337  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[5]#sampled$1327  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[6]#sampled$1317  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[7]#sampled$1307  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[8]#sampled$1297  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[9]#sampled$1287  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/write_data_i#sampled$1361  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$1004#sampled$1049  = 1'b0;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$1015#sampled$1059  = 1'b0;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$674#sampled$1069  = 1'b0;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$685#sampled$1079  = 1'b0;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$696#sampled$1089  = 1'b0;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$707#sampled$1099  = 1'b0;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$718#sampled$1109  = 1'b0;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$729#sampled$1119  = 1'b0;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$740#sampled$1129  = 1'b0;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$751#sampled$1139  = 1'b0;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$762#sampled$1149  = 1'b0;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$773#sampled$1159  = 1'b0;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$784#sampled$1169  = 1'b0;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$795#sampled$1179  = 1'b0;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$806#sampled$1189  = 1'b0;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$817#sampled$1199  = 1'b0;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$828#sampled$1209  = 1'b0;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$839#sampled$1219  = 1'b0;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$850#sampled$1229  = 1'b0;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$861#sampled$1239  = 1'b0;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$872#sampled$1249  = 1'b0;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$883#sampled$1259  = 1'b0;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$894#sampled$1269  = 1'b0;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$905#sampled$1279  = 1'b0;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$916#sampled$1289  = 1'b0;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$927#sampled$1299  = 1'b0;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$938#sampled$1309  = 1'b0;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$949#sampled$1319  = 1'b0;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$960#sampled$1329  = 1'b0;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$971#sampled$1339  = 1'b0;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$982#sampled$1349  = 1'b0;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$993#sampled$1359  = 1'b0;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[0]#sampled$1057  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[10]#sampled$1277  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[11]#sampled$1267  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[12]#sampled$1257  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[13]#sampled$1247  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[14]#sampled$1237  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[15]#sampled$1227  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[16]#sampled$1217  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[17]#sampled$1207  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[18]#sampled$1197  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[19]#sampled$1187  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[1]#sampled$1047  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[20]#sampled$1177  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[21]#sampled$1167  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[22]#sampled$1157  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[23]#sampled$1147  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[24]#sampled$1137  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[25]#sampled$1127  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[26]#sampled$1117  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[27]#sampled$1107  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[28]#sampled$1097  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[29]#sampled$1087  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[2]#sampled$1357  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[30]#sampled$1077  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[31]#sampled$1067  = 16'b1111111111111111;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[3]#sampled$1347  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[4]#sampled$1337  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[5]#sampled$1327  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[6]#sampled$1317  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[7]#sampled$1307  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[8]#sampled$1297  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[9]#sampled$1287  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/write_data_i#sampled$1361  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$1004#sampled$1049  = 1'b0;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$1015#sampled$1059  = 1'b0;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$674#sampled$1069  = 1'b0;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$685#sampled$1079  = 1'b0;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$696#sampled$1089  = 1'b0;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$707#sampled$1099  = 1'b0;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$718#sampled$1109  = 1'b0;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$729#sampled$1119  = 1'b0;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$740#sampled$1129  = 1'b0;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$751#sampled$1139  = 1'b0;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$762#sampled$1149  = 1'b0;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$773#sampled$1159  = 1'b0;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$784#sampled$1169  = 1'b0;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$795#sampled$1179  = 1'b0;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$806#sampled$1189  = 1'b0;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$817#sampled$1199  = 1'b0;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$828#sampled$1209  = 1'b0;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$839#sampled$1219  = 1'b0;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$850#sampled$1229  = 1'b0;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$861#sampled$1239  = 1'b0;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$872#sampled$1249  = 1'b0;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$883#sampled$1259  = 1'b0;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$894#sampled$1269  = 1'b0;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$905#sampled$1279  = 1'b0;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$916#sampled$1289  = 1'b0;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$927#sampled$1299  = 1'b0;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$938#sampled$1309  = 1'b0;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$949#sampled$1319  = 1'b0;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$960#sampled$1329  = 1'b0;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$971#sampled$1339  = 1'b0;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$982#sampled$1349  = 1'b0;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$993#sampled$1359  = 1'b0;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[0]#sampled$1057  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[10]#sampled$1277  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[11]#sampled$1267  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[12]#sampled$1257  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[13]#sampled$1247  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[14]#sampled$1237  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[15]#sampled$1227  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[16]#sampled$1217  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[17]#sampled$1207  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[18]#sampled$1197  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[19]#sampled$1187  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[1]#sampled$1047  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[20]#sampled$1177  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[21]#sampled$1167  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[22]#sampled$1157  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[23]#sampled$1147  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[24]#sampled$1137  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[25]#sampled$1127  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[26]#sampled$1117  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[27]#sampled$1107  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[28]#sampled$1097  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[29]#sampled$1087  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[2]#sampled$1357  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[30]#sampled$1077  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[31]#sampled$1067  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[3]#sampled$1347  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[4]#sampled$1337  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[5]#sampled$1327  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[6]#sampled$1317  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[7]#sampled$1307  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[8]#sampled$1297  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[9]#sampled$1287  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/write_data_i#sampled$1361  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$1004#sampled$1049  = 1'b0;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$1015#sampled$1059  = 1'b0;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$674#sampled$1069  = 1'b0;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$685#sampled$1079  = 1'b0;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$696#sampled$1089  = 1'b0;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$707#sampled$1099  = 1'b0;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$718#sampled$1109  = 1'b0;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$729#sampled$1119  = 1'b0;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$740#sampled$1129  = 1'b0;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$751#sampled$1139  = 1'b0;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$762#sampled$1149  = 1'b0;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$773#sampled$1159  = 1'b0;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$784#sampled$1169  = 1'b0;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$795#sampled$1179  = 1'b0;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$806#sampled$1189  = 1'b0;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$817#sampled$1199  = 1'b0;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$828#sampled$1209  = 1'b0;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$839#sampled$1219  = 1'b0;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$850#sampled$1229  = 1'b0;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$861#sampled$1239  = 1'b0;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$872#sampled$1249  = 1'b0;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$883#sampled$1259  = 1'b0;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$894#sampled$1269  = 1'b0;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$905#sampled$1279  = 1'b0;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$916#sampled$1289  = 1'b0;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$927#sampled$1299  = 1'b0;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$938#sampled$1309  = 1'b0;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$949#sampled$1319  = 1'b0;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$960#sampled$1329  = 1'b0;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$971#sampled$1339  = 1'b0;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$982#sampled$1349  = 1'b0;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$993#sampled$1359  = 1'b0;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[0]#sampled$1057  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[10]#sampled$1277  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[11]#sampled$1267  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[12]#sampled$1257  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[13]#sampled$1247  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[14]#sampled$1237  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[15]#sampled$1227  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[16]#sampled$1217  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[17]#sampled$1207  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[18]#sampled$1197  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[19]#sampled$1187  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[1]#sampled$1047  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[20]#sampled$1177  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[21]#sampled$1167  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[22]#sampled$1157  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[23]#sampled$1147  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[24]#sampled$1137  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[25]#sampled$1127  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[26]#sampled$1117  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[27]#sampled$1107  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[28]#sampled$1097  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[29]#sampled$1087  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[2]#sampled$1357  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[30]#sampled$1077  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[31]#sampled$1067  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[3]#sampled$1347  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[4]#sampled$1337  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[5]#sampled$1327  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[6]#sampled$1317  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[7]#sampled$1307  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[8]#sampled$1297  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[9]#sampled$1287  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/write_data_i#sampled$1361  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$1004#sampled$1049  = 1'b0;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$1015#sampled$1059  = 1'b0;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$674#sampled$1069  = 1'b0;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$685#sampled$1079  = 1'b0;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$696#sampled$1089  = 1'b0;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$707#sampled$1099  = 1'b0;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$718#sampled$1109  = 1'b0;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$729#sampled$1119  = 1'b0;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$740#sampled$1129  = 1'b0;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$751#sampled$1139  = 1'b0;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$762#sampled$1149  = 1'b0;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$773#sampled$1159  = 1'b0;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$784#sampled$1169  = 1'b0;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$795#sampled$1179  = 1'b0;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$806#sampled$1189  = 1'b0;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$817#sampled$1199  = 1'b0;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$828#sampled$1209  = 1'b0;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$839#sampled$1219  = 1'b0;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$850#sampled$1229  = 1'b0;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$861#sampled$1239  = 1'b0;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$872#sampled$1249  = 1'b0;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$883#sampled$1259  = 1'b0;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$894#sampled$1269  = 1'b0;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$905#sampled$1279  = 1'b0;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$916#sampled$1289  = 1'b0;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$927#sampled$1299  = 1'b0;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$938#sampled$1309  = 1'b0;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$949#sampled$1319  = 1'b0;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$960#sampled$1329  = 1'b0;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$971#sampled$1339  = 1'b0;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$982#sampled$1349  = 1'b0;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$993#sampled$1359  = 1'b0;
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
      UUT.write_addr <= 5'b00000;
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
