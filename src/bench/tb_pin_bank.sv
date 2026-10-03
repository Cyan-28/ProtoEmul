`timescale 1ns/1ps
module tb_pin_bank;
    reg clk = 0;
    always #5 clk = ~clk;
    reg reset_n = 0, hold_pins = 0, write_pins = 0;
    reg [3:0] mask = 0, value = 0, enables = 0, od = 0;
    wire accepted;
    wire [3:0] data, oe;
    reg [3:0] expected_data = 0, expected_oe = 0;
    integer m, v, mode, checks = 0;
    pe_pin_bank dut (.clk_i(clk), .reset_n_i(reset_n), .hold_i(hold_pins), .write_i(write_pins),
        .mask_i(mask), .data_i(value), .oe_i(enables), .open_drain_i(od),
        .write_accept_o(accepted), .data_o(data), .oe_o(oe));
    task cycle;
        begin @(posedge clk); #1; @(negedge clk); #1; end
    endtask
    task check;
        begin checks = checks+1; if (data !== expected_data || oe !== expected_oe) $fatal(1,"pin data/OE mismatch"); end
    endtask
    initial begin
        cycle(); check(); reset_n = 1; write_pins = 1;
        for (mode = 0; mode < 16; mode = mode+1)
            for (m = 0; m < 16; m = m+1)
                for (v = 0; v < 16; v = v+1) begin
                    od = mode; mask = m; value = v; enables = ~v;
                    for (integer pin = 0; pin < 4; pin = pin+1)
                        if (mask[pin]) begin expected_data[pin] = od[pin] ? 0 : value[pin]; expected_oe[pin] = enables[pin]; end
                    cycle(); check();
                    hold_pins = 1; value = ~value; enables = ~enables; od = ~od; #1;
                    if (accepted) $fatal(1,"held pin write accepted");
                    cycle(); check(); hold_pins = 0;
                end
        write_pins = 0; cycle(); check();
        reset_n = 0; #1; expected_data = 0; expected_oe = 0; check();
        $display("PASS pin_bank checks=%0d: masks, open drain, held data/OE, reset", checks);
        $finish;
    end
    initial begin #1000000; $fatal(1,"pin test timeout"); end
endmodule
