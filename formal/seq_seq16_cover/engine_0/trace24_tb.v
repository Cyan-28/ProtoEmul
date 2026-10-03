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
  seq_fv UUT (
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
    // UUT.$auto$async2sync.\cc:116:execute$1719  = 1'b1;
    // UUT.$auto$async2sync.\cc:116:execute$1725  = 1'b1;
    // UUT.$auto$async2sync.\cc:116:execute$1731  = 1'b1;
    // UUT.$auto$async2sync.\cc:116:execute$1737  = 1'b1;
    // UUT.$auto$async2sync.\cc:116:execute$1743  = 1'b1;
    // UUT.$auto$async2sync.\cc:116:execute$1749  = 1'b1;
    // UUT.$auto$async2sync.\cc:116:execute$1755  = 1'b1;
    // UUT.$auto$async2sync.\cc:116:execute$1761  = 1'b1;
    // UUT.$auto$async2sync.\cc:116:execute$1767  = 1'b1;
    // UUT.$auto$async2sync.\cc:116:execute$1773  = 1'b1;
    // UUT.$auto$async2sync.\cc:116:execute$1779  = 1'b1;
    // UUT.$auto$async2sync.\cc:116:execute$1785  = 1'b1;
    // UUT.$auto$async2sync.\cc:116:execute$1791  = 1'b1;
    // UUT.$auto$async2sync.\cc:116:execute$1797  = 1'b1;
    // UUT.$auto$async2sync.\cc:116:execute$1803  = 1'b1;
    // UUT.$auto$async2sync.\cc:116:execute$1809  = 1'b1;
    // UUT.$auto$async2sync.\cc:116:execute$1815  = 1'b1;
    // UUT.$auto$async2sync.\cc:116:execute$1821  = 1'b1;
    // UUT.$auto$async2sync.\cc:116:execute$1827  = 1'b1;
    // UUT.$auto$async2sync.\cc:116:execute$1833  = 1'b1;
    // UUT.$auto$async2sync.\cc:116:execute$1839  = 1'b1;
    // UUT.$auto$async2sync.\cc:116:execute$1845  = 1'b1;
    // UUT.$auto$async2sync.\cc:116:execute$1851  = 1'b1;
    // UUT.$auto$async2sync.\cc:116:execute$1857  = 1'b1;
    // UUT.$auto$async2sync.\cc:116:execute$1863  = 1'b1;
    // UUT.$auto$async2sync.\cc:116:execute$1869  = 1'b1;
    // UUT.$auto$async2sync.\cc:116:execute$1875  = 1'b1;
    // UUT.$auto$async2sync.\cc:116:execute$1881  = 1'b1;
    // UUT.$auto$async2sync.\cc:116:execute$1887  = 1'b1;
    // UUT.$auto$async2sync.\cc:116:execute$1893  = 1'b1;
    // UUT.$auto$async2sync.\cc:116:execute$1899  = 1'b1;
    // UUT.$auto$async2sync.\cc:253:execute$1901  = 8'b00000000;
    UUT.dut._witness_.anyinit_procdff_1349 = 16'b0000000000000000;
    UUT.dut._witness_.anyinit_procdff_1354 = 7'b0000000;
    UUT.dut._witness_.anyinit_procdff_1359 = 1'b0;
    UUT.dut._witness_.anyinit_procdff_1364 = 6'b000000;
    UUT.dut._witness_.anyinit_procdff_1369 = 32'b00000000000000000000000000000000;
    UUT.dut._witness_.anyinit_procdff_1374 = 8'b00000000;
    UUT.dut._witness_.anyinit_procdff_1379 = 1'b0;
    UUT.h_branch_taken = 1'b0;
    UUT.h_m_loop = 8'b00000001;
    UUT.h_valid = 1'b0;

    // state 0
    PI_reset_n = 1'b0;
    UUT.active_valid = 1'b0;
    UUT.instruction = 16'b1101000001000000;
    UUT.enable = 1'b0;
    UUT.execution_allowed = 1'b0;
    UUT.initialize = 1'b0;
    UUT.input_levels = 4'b0000;
    UUT.input_ready = 1'b0;
    UUT.launch_accept = 1'b0;
    UUT.period = 16'b0000000000000000;
    UUT.pin_accept = 1'b0;
    UUT.pop_accept = 1'b0;
    UUT.pop_data = 8'b00000000;
    UUT.push_accept = 1'b0;
    UUT.receive_data = 32'b00000000000000000000000000000000;
    UUT.runtime_active = 1'b0;
    UUT.safe_accept = 1'b0;
  end
  always @(posedge clock) begin
    // state 1
    if (cycle == 0) begin
      PI_reset_n <= 1'b1;
      UUT.active_valid <= 1'b1;
      UUT.instruction <= 16'b1101000000001111;
      UUT.enable <= 1'b1;
      UUT.execution_allowed <= 1'b1;
      UUT.initialize <= 1'b0;
      UUT.input_levels <= 4'b1101;
      UUT.input_ready <= 1'b1;
      UUT.launch_accept <= 1'b1;
      UUT.period <= 16'b0000000000000000;
      UUT.pin_accept <= 1'b1;
      UUT.pop_accept <= 1'b1;
      UUT.pop_data <= 8'b11111111;
      UUT.push_accept <= 1'b0;
      UUT.receive_data <= 32'b00100000000000000000000000000000;
      UUT.runtime_active <= 1'b0;
      UUT.safe_accept <= 1'b1;
    end

    // state 2
    if (cycle == 1) begin
      PI_reset_n <= 1'b1;
      UUT.active_valid <= 1'b1;
      UUT.instruction <= 16'b1100000000000001;
      UUT.enable <= 1'b1;
      UUT.execution_allowed <= 1'b1;
      UUT.initialize <= 1'b0;
      UUT.input_levels <= 4'b0011;
      UUT.input_ready <= 1'b1;
      UUT.launch_accept <= 1'b1;
      UUT.period <= 16'b1000000000000000;
      UUT.pin_accept <= 1'b1;
      UUT.pop_accept <= 1'b1;
      UUT.pop_data <= 8'b11111111;
      UUT.push_accept <= 1'b0;
      UUT.receive_data <= 32'b11111111111111111111111111111111;
      UUT.runtime_active <= 1'b1;
      UUT.safe_accept <= 1'b1;
    end

    // state 3
    if (cycle == 2) begin
      PI_reset_n <= 1'b1;
      UUT.active_valid <= 1'b1;
      UUT.instruction <= 16'b1100000000000001;
      UUT.enable <= 1'b1;
      UUT.execution_allowed <= 1'b1;
      UUT.initialize <= 1'b0;
      UUT.input_levels <= 4'b0011;
      UUT.input_ready <= 1'b1;
      UUT.launch_accept <= 1'b1;
      UUT.period <= 16'b0000000000000000;
      UUT.pin_accept <= 1'b1;
      UUT.pop_accept <= 1'b1;
      UUT.pop_data <= 8'b00000000;
      UUT.push_accept <= 1'b0;
      UUT.receive_data <= 32'b00000000000000000000000000000000;
      UUT.runtime_active <= 1'b1;
      UUT.safe_accept <= 1'b1;
    end

    // state 4
    if (cycle == 3) begin
      PI_reset_n <= 1'b1;
      UUT.active_valid <= 1'b1;
      UUT.instruction <= 16'b1011100000000000;
      UUT.enable <= 1'b1;
      UUT.execution_allowed <= 1'b1;
      UUT.initialize <= 1'b0;
      UUT.input_levels <= 4'b1010;
      UUT.input_ready <= 1'b1;
      UUT.launch_accept <= 1'b1;
      UUT.period <= 16'b0000000000000001;
      UUT.pin_accept <= 1'b1;
      UUT.pop_accept <= 1'b1;
      UUT.pop_data <= 8'b00000000;
      UUT.push_accept <= 1'b0;
      UUT.receive_data <= 32'b00000000000000000000000000000000;
      UUT.runtime_active <= 1'b1;
      UUT.safe_accept <= 1'b1;
    end

    genclock <= cycle < 4;
    cycle <= cycle + 1;
  end
endmodule
