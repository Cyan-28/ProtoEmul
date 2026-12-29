`timescale 1ns/1ps
// Independent SHIFT acceptance tests, written from the contract in
// docs/development-notes/gpt-benchmark-handoff.md section 3. The lead testbench is not reused.
// Expected values are derived from the documented wire order, not from GPT code.
module tb_claude_shift;
    reg clk = 1'b0;
    reg reset_n = 1'b0;
    reg [1:0] width = 2'b00;
    reg lsb_first = 1'b0;
    reg tx_load = 1'b0, tx_advance = 1'b0;
    reg [31:0] tx_data = 32'b0;
    reg rx_clear = 1'b0, rx_sample = 1'b0;
    reg loopback = 1'b1;
    reg serial_drive = 1'b0;

    wire serial_o;
    wire [31:0] tx_data_o, rx_data_o;
    wire serial_i = loopback ? serial_o : serial_drive;

    integer errors = 0;
    integer i, wsel, dsel;
    reg [31:0] pattern, expected, mask;
    integer nbits;

    pe_shift dut (
        .clk_i(clk), .reset_n_i(reset_n),
        .width_i(width), .lsb_first_i(lsb_first),
        .tx_load_i(tx_load), .tx_data_i(tx_data), .tx_advance_i(tx_advance),
        .rx_clear_i(rx_clear), .rx_sample_i(rx_sample),
        .serial_i(serial_i), .serial_o(serial_o),
        .tx_data_o(tx_data_o), .rx_data_o(rx_data_o)
    );

    always #5 clk = ~clk;

    task check(input cond, input [511:0] name);
        begin
            if (!cond) begin
                errors = errors + 1;
                $display("FAIL: %0s (t=%0t)", name, $time);
            end
        end
    endtask

    task edge_step;
        begin
            @(posedge clk); #1;
        end
    endtask

    initial begin
        repeat (2) @(negedge clk);
        reset_n = 1'b1;
        @(negedge clk);

        // S1/S2/S3: full-duplex loopback across every supported width and direction.
        // Transmitting a word and sampling the same wire must reconstruct it.
        for (wsel = 0; wsel < 3; wsel = wsel + 1) begin
            for (dsel = 0; dsel < 2; dsel = dsel + 1) begin
                nbits = (wsel == 0) ? 8 : (wsel == 1) ? 16 : 32;
                mask = (nbits == 8) ? 32'h000000ff :
                       (nbits == 16) ? 32'h0000ffff : 32'hffffffff;
                pattern = 32'hA53C7E91 & mask;
                @(negedge clk);
                width = wsel[1:0]; lsb_first = dsel[0];
                loopback = 1'b1;
                tx_data = pattern; tx_load = 1'b1; rx_clear = 1'b1;
                edge_step;
                @(negedge clk);
                tx_load = 1'b0; rx_clear = 1'b0;
                check(tx_data_o === pattern, "S1: TX load stores masked pattern");
                check(rx_data_o === 32'b0, "S2: RX clear empties receive register");

                // Simultaneous advance and sample: full duplex on one wire.
                for (i = 0; i < nbits; i = i + 1) begin
                    @(negedge clk);
                    tx_advance = 1'b1; rx_sample = 1'b1;
                    edge_step;
                    @(negedge clk);
                    tx_advance = 1'b0; rx_sample = 1'b0;
                end
                check(rx_data_o === pattern,
                      "S3: full-duplex loopback reconstructs the transmitted word");
                check(tx_data_o === 32'b0, "S1: TX register empties after width advances");
            end
        end

        // S4: control priority. Load beats advance; clear beats sample.
        @(negedge clk);
        width = 2'b00; lsb_first = 1'b0; loopback = 1'b0; serial_drive = 1'b1;
        tx_data = 32'h000000AA; tx_load = 1'b1; rx_clear = 1'b1;
        edge_step;
        @(negedge clk);
        tx_load = 1'b0; rx_clear = 1'b0;
        // Simultaneous load and advance on the same edge.
        tx_data = 32'h0000005C; tx_load = 1'b1; tx_advance = 1'b1;
        edge_step;
        @(negedge clk);
        tx_load = 1'b0; tx_advance = 1'b0;
        check(tx_data_o === 32'h0000005C, "S4: TX load takes priority over advance");
        // Simultaneous clear and sample on the same edge.
        rx_sample = 1'b1;
        edge_step;
        @(negedge clk);
        rx_sample = 1'b0;
        check(rx_data_o !== 32'b0, "S4: RX sample alone changes the register");
        rx_clear = 1'b1; rx_sample = 1'b1;
        edge_step;
        @(negedge clk);
        rx_clear = 1'b0; rx_sample = 1'b0;
        check(rx_data_o === 32'b0, "S4: RX clear takes priority over sample");

        // S5: reserved width performs no TX or RX shifting and drives serial low.
        @(negedge clk);
        width = 2'b10; lsb_first = 1'b0; tx_data = 32'hDEADBEEF; tx_load = 1'b1;
        edge_step;
        @(negedge clk);
        tx_load = 1'b0;
        check(tx_data_o === 32'hDEADBEEF, "S5: 32-bit load before reserved switch");
        width = 2'b11;
        #1;
        check(serial_o === 1'b0, "S5: reserved width drives serial low");
        tx_advance = 1'b1; rx_sample = 1'b1; serial_drive = 1'b1;
        edge_step;
        @(negedge clk);
        tx_advance = 1'b0; rx_sample = 1'b0;
        check(tx_data_o === 32'hDEADBEEF, "S5: reserved width ignores TX advance");
        check(rx_data_o === 32'b0, "S5: reserved width ignores RX sample");
        tx_data = 32'h12345678; tx_load = 1'b1;
        edge_step;
        @(negedge clk);
        tx_load = 1'b0;
        check(tx_data_o === 32'hDEADBEEF, "S5: reserved width ignores TX load");
        rx_sample = 1'b1;
        edge_step;
        @(negedge clk);
        rx_sample = 1'b0;
        rx_clear = 1'b1;
        edge_step;
        @(negedge clk);
        rx_clear = 1'b0;
        check(rx_data_o === 32'b0, "S5: RX clear still works at reserved width");

        // Reset clears both registers regardless of width.
        @(negedge clk);
        width = 2'b10; tx_data = 32'hFFFFFFFF; tx_load = 1'b1;
        edge_step;
        @(negedge clk);
        tx_load = 1'b0;
        check(tx_data_o === 32'hFFFFFFFF, "S1: reload before reset");
        reset_n = 1'b0;
        #1;
        check(tx_data_o === 32'b0 && rx_data_o === 32'b0, "S1: reset clears TX and RX");
        check(serial_o === 1'b0, "S1: serial low during reset");
        @(negedge clk);
        reset_n = 1'b1;

        if (errors == 0)
            $display("PASS claude-shift: widths, directions, full duplex, priority, reserved, reset");
        else
            $display("FAIL claude-shift: %0d error(s)", errors);
        $finish;
    end
endmodule
