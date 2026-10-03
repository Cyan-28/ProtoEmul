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
  reg [0:0] PI_reset_n;
  wire [0:0] PI_clk = clock;
  gclk_store_fv UUT (
    .reset_n(PI_reset_n),
    .clk(PI_clk)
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
    // UUT.dut.$auto$clk2fflogic.\cc:101:sample_data$$0/active_bank_q[1:0]#sampled$945  = 2'b00;
    // UUT.dut.$auto$clk2fflogic.\cc:101:sample_data$$0/write_addr_q[4:0]#sampled$925  = 5'b00000;
    // UUT.dut.$auto$clk2fflogic.\cc:101:sample_data$$0/write_bank_q[0:0]#sampled$915  = 1'b0;
    // UUT.dut.$auto$clk2fflogic.\cc:101:sample_data$$0/write_channel_q[0:0]#sampled$905  = 1'b0;
    // UUT.dut.$auto$clk2fflogic.\cc:101:sample_data$$0/write_data_q[15:0]#sampled$935  = 16'b0000000000000000;
    // UUT.dut.$auto$clk2fflogic.\cc:101:sample_data$/active_bank_q#sampled$943  = 2'b00;
    // UUT.dut.$auto$clk2fflogic.\cc:101:sample_data$/write_accept_o#sampled$963  = 1'b0;
    // UUT.dut.$auto$clk2fflogic.\cc:101:sample_data$/write_addr_q#sampled$923  = 5'b00000;
    // UUT.dut.$auto$clk2fflogic.\cc:101:sample_data$/write_bank_q#sampled$913  = 1'b1;
    // UUT.dut.$auto$clk2fflogic.\cc:101:sample_data$/write_channel_q#sampled$903  = 1'b0;
    // UUT.dut.$auto$clk2fflogic.\cc:101:sample_data$/write_data_q#sampled$933  = 16'b0000000000000000;
    // UUT.dut.$auto$clk2fflogic.\cc:101:sample_data$/write_pending_q#sampled$961  = 1'b0;
    // UUT.dut.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$954#sampled$955  = 1'b0;
    // UUT.dut.$auto$clk2fflogic.\cc:87:sample_control_edge$/clk_i#sampled$965  = 1'b1;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[0]#sampled$893  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[10]#sampled$793  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[11]#sampled$783  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[12]#sampled$773  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[13]#sampled$763  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[14]#sampled$753  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[15]#sampled$743  = 16'b0111111111111111;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[1]#sampled$883  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[2]#sampled$873  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[3]#sampled$863  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[4]#sampled$853  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[5]#sampled$843  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[6]#sampled$833  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[7]#sampled$823  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[8]#sampled$813  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[9]#sampled$803  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/write_data_i#sampled$897  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$546#sampled$745  = 1'b0;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$557#sampled$755  = 1'b0;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$568#sampled$765  = 1'b0;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$579#sampled$775  = 1'b0;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$590#sampled$785  = 1'b0;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$601#sampled$795  = 1'b0;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$612#sampled$805  = 1'b0;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$623#sampled$815  = 1'b0;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$634#sampled$825  = 1'b0;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$645#sampled$835  = 1'b0;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$656#sampled$845  = 1'b0;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$667#sampled$855  = 1'b0;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$678#sampled$865  = 1'b0;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$689#sampled$875  = 1'b0;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$700#sampled$885  = 1'b0;
    // UUT.dut.\g_channel[0] .bank_0.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$711#sampled$895  = 1'b0;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[0]#sampled$893  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[10]#sampled$793  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[11]#sampled$783  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[12]#sampled$773  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[13]#sampled$763  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[14]#sampled$753  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[15]#sampled$743  = 16'b1111111111111111;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[1]#sampled$883  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[2]#sampled$873  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[3]#sampled$863  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[4]#sampled$853  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[5]#sampled$843  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[6]#sampled$833  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[7]#sampled$823  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[8]#sampled$813  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[9]#sampled$803  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/write_data_i#sampled$897  = 16'b0000000000000000;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$546#sampled$745  = 1'b0;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$557#sampled$755  = 1'b0;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$568#sampled$765  = 1'b0;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$579#sampled$775  = 1'b0;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$590#sampled$785  = 1'b0;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$601#sampled$795  = 1'b0;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$612#sampled$805  = 1'b0;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$623#sampled$815  = 1'b0;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$634#sampled$825  = 1'b0;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$645#sampled$835  = 1'b0;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$656#sampled$845  = 1'b0;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$667#sampled$855  = 1'b0;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$678#sampled$865  = 1'b0;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$689#sampled$875  = 1'b0;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$700#sampled$885  = 1'b0;
    // UUT.dut.\g_channel[0] .bank_1.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$711#sampled$895  = 1'b0;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[0]#sampled$893  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[10]#sampled$793  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[11]#sampled$783  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[12]#sampled$773  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[13]#sampled$763  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[14]#sampled$753  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[15]#sampled$743  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[1]#sampled$883  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[2]#sampled$873  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[3]#sampled$863  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[4]#sampled$853  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[5]#sampled$843  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[6]#sampled$833  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[7]#sampled$823  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[8]#sampled$813  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/words[9]#sampled$803  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:101:sample_data$/write_data_i#sampled$897  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$546#sampled$745  = 1'b0;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$557#sampled$755  = 1'b0;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$568#sampled$765  = 1'b0;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$579#sampled$775  = 1'b0;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$590#sampled$785  = 1'b0;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$601#sampled$795  = 1'b0;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$612#sampled$805  = 1'b0;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$623#sampled$815  = 1'b0;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$634#sampled$825  = 1'b0;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$645#sampled$835  = 1'b0;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$656#sampled$845  = 1'b0;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$667#sampled$855  = 1'b0;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$678#sampled$865  = 1'b0;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$689#sampled$875  = 1'b0;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$700#sampled$885  = 1'b0;
    // UUT.dut.\g_channel[1] .bank_0.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$711#sampled$895  = 1'b0;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[0]#sampled$893  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[10]#sampled$793  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[11]#sampled$783  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[12]#sampled$773  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[13]#sampled$763  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[14]#sampled$753  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[15]#sampled$743  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[1]#sampled$883  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[2]#sampled$873  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[3]#sampled$863  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[4]#sampled$853  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[5]#sampled$843  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[6]#sampled$833  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[7]#sampled$823  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[8]#sampled$813  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/words[9]#sampled$803  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:101:sample_data$/write_data_i#sampled$897  = 16'b0000000000000000;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$546#sampled$745  = 1'b0;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$557#sampled$755  = 1'b0;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$568#sampled$765  = 1'b0;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$579#sampled$775  = 1'b0;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$590#sampled$785  = 1'b0;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$601#sampled$795  = 1'b0;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$612#sampled$805  = 1'b0;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$623#sampled$815  = 1'b0;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$634#sampled$825  = 1'b0;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$645#sampled$835  = 1'b0;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$656#sampled$845  = 1'b0;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$667#sampled$855  = 1'b0;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$678#sampled$865  = 1'b0;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$689#sampled$875  = 1'b0;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$700#sampled$885  = 1'b0;
    // UUT.dut.\g_channel[1] .bank_1.$auto$clk2fflogic.\cc:75:sample_control$$auto$rtlil .\cc:3234:Not$711#sampled$895  = 1'b0;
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
