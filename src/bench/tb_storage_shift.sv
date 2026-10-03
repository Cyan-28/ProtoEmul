`timescale 1ns/1ps
// GPT developer smoke test. Claude owns independent acceptance tests and proofs.
module tb_storage_shift;
    parameter integer DEPTH = 32;
    parameter integer USE_LATCHES = 1;
    reg clk = 0;
    always #5 clk = ~clk;
    reg reset_n = 0;
    reg write_valid = 0, write_channel = 0;
    reg [4:0] write_addr = 0;
    reg [15:0] write_data = 0;
    wire write_accept, write_reject, write_pending, pending_channel;
    reg [1:0] locked = 0, promote = 0;
    wire [1:0] promote_accept, active_bank;
    reg [4:0] fetch_addr_0 = 0, fetch_addr_1 = 0;
    wire [15:0] fetch_data_0, fetch_data_1;
    reg [1:0] width = 0;
    reg lsb_first = 0, tx_load = 0, tx_advance = 0;
    reg rx_clear = 0, rx_sample = 0, serial_in = 0;
    reg [31:0] tx_input = 0;
    wire serial_out;
    wire [31:0] tx_output, rx_output;
    integer address, channel, direction, width_code, bit_index, bit_count;
    reg [31:0] payload, received, mask;

    pe_storage_shift_benchmark #(.DEPTH(DEPTH), .USE_LATCHES(USE_LATCHES)) dut (
        .clk_i(clk), .reset_n_i(reset_n),
        .write_valid_i(write_valid), .write_channel_i(write_channel),
        .write_addr_i(write_addr), .write_data_i(write_data),
        .write_accept_o(write_accept), .write_reject_o(write_reject),
        .write_pending_o(write_pending), .pending_channel_o(pending_channel),
        .staging_locked_i(locked), .promote_i(promote),
        .promote_accept_o(promote_accept), .active_bank_o(active_bank),
        .fetch_addr_0_i(fetch_addr_0), .fetch_addr_1_i(fetch_addr_1),
        .fetch_data_0_o(fetch_data_0), .fetch_data_1_o(fetch_data_1),
        .shift_width_i(width), .shift_lsb_first_i(lsb_first),
        .shift_tx_load_i(tx_load), .shift_tx_data_i(tx_input),
        .shift_tx_advance_i(tx_advance), .shift_rx_clear_i(rx_clear),
        .shift_rx_sample_i(rx_sample), .shift_serial_i(serial_in),
        .shift_serial_o(serial_out), .shift_tx_data_o(tx_output),
        .shift_rx_data_o(rx_output)
    );

    task cycle;
        begin @(posedge clk); #1; @(negedge clk); #1; end
    endtask
    task check(input condition, input string message);
        begin if (condition !== 1'b1) $fatal(1, "%s", message); end
    endtask
    task write_word(input integer ch, input integer addr, input [15:0] data,
                    input expect_accept);
        begin
            write_channel = ch; write_addr = addr; write_data = data;
            write_valid = 1; #1;
            check(write_accept === expect_accept, "write admission");
            check(write_reject === !expect_accept, "write rejection response");
            cycle(); write_valid = 0;
        end
    endtask
    task check_image(input [15:0] base_0, input [15:0] base_1);
        begin
            for (integer a = 0; a < DEPTH; a = a + 1) begin
                fetch_addr_0 = a; fetch_addr_1 = a; #1;
                check(fetch_data_0 === (base_0 + 16'(a)), "channel 0 image");
                check(fetch_data_1 === (base_1 + 16'(a)), "channel 1 image");
            end
            // Return to a safe drive phase after asynchronous read sweeps.
            @(negedge clk); #1;
        end
    endtask

    initial begin
        // Wall-clock guard catches hangs, including accidentally stopped clocks.
        #100000; $fatal(1, "smoke-test timeout");
    end
    initial begin
        cycle();
        check(active_bank === 0 && write_pending === 0, "reset state");
        check(fetch_data_0 === 0 && fetch_data_1 === 0, "reset fetch masking");
        reset_n = 1;
        // Fill both first staging banks, with a host write on every system edge.
        for (address = 0; address < DEPTH; address = address + 1) begin
            write_word(0, address, 16'h1000 + address, 1);
            write_word(1, address, 16'h2000 + address, 1);
        end
        cycle(); locked = 3; promote = 3; #1;
        check(promote_accept === 3, "both channels can promote together");
        cycle(); promote = 0;
        check(active_bank === 3, "first bank promotion");
        check_image(16'h1000, 16'h2000);

        // Locked channel 0 cannot load; channel 1 can still load its other bank.
        locked = 1;
        write_word(0, 0, 16'hdead, 0);
        for (address = 0; address < DEPTH; address = address + 1)
            write_word(1, address, 16'h4000 + address, 1);
        cycle();
        check_image(16'h1000, 16'h2000);
        locked = 0;
        for (address = 0; address < DEPTH; address = address + 1)
            write_word(0, address, 16'h3000 + address, 1);

        // A newly locked staging bank must finish its accepted write. Its pending
        // write blocks its own promotion for one edge, not the other channel's.
        locked = 3; promote = 3; #1;
        check(write_pending && pending_channel === 0, "pending final channel 0 write");
        check(promote_accept === 2, "pending write only blocks its own promotion");
        cycle(); promote = 1; #1;
        check(active_bank === 1, "channel 1 promoted during channel 0 drain");
        check(promote_accept === 1, "channel 0 promotes after write completion");
        cycle(); promote = 0;
        check(active_bank === 0, "second bank promotion");
        check_image(16'h3000, 16'h4000);

        // Neither an unlocked promotion request nor a conflicting write is accepted.
        locked = 0; promote = 1;
        write_word(0, 0, 16'hbeef, 0);
        check(active_bank === 0 && promote_accept === 0, "unqualified promotion rejected");
        promote = 0;
        if (DEPTH == 16) begin
            write_word(0, 16, 16'hffff, 0);
            write_word(1, 31, 16'hffff, 0);
            fetch_addr_0 = 16; fetch_addr_1 = 31; #1;
            check(fetch_data_0 === 0 && fetch_data_1 === 0, "out-of-range reads are zero");
        end
        // Rejected writes must not corrupt the old staging image.
        locked = 3; promote = 3; cycle(); promote = 0;
        check_image(16'h1000, 16'h2000);

        // Every supported width/direction: compare wire order and a reconstructed
        // RX word against the original payload, rather than internal shift states.
        payload = 32'h96c35aa7;
        for (width_code = 0; width_code < 3; width_code = width_code + 1) begin
            bit_count = 8 << width_code;
            mask = 32'hffffffff >> (32-bit_count);
            for (direction = 0; direction < 2; direction = direction + 1) begin
                width = width_code; lsb_first = direction;
                tx_input = payload; tx_load = 1; rx_clear = 1;
                // Check control priority on this edge as well.
                tx_advance = 1; rx_sample = 1; serial_in = 1;
                cycle(); tx_load = 0; rx_clear = 0;
                check(tx_output === (payload & mask) && rx_output === 0, "load/clear priority");
                for (bit_index = 0; bit_index < bit_count; bit_index = bit_index + 1) begin
                    #1;
                    check(serial_out === payload[direction ? bit_index : bit_count-1-bit_index],
                          "TX bit order");
                    serial_in = payload[direction ? bit_index : bit_count-1-bit_index];
                    cycle();
                end
                tx_advance = 0; rx_sample = 0;
                check(rx_output === (payload & mask), "RX reconstructed payload");
                check(tx_output === 0, "TX zero fill after complete transfer");
                received = rx_output;
                cycle(); cycle();
                check(rx_output === received && tx_output === 0, "disabled SHIFT holds");
            end
        end
        width = 3; tx_load = 1; tx_advance = 1; rx_sample = 1; serial_in = 1;
        cycle();
        check(serial_out === 0 && tx_output === 0 && rx_output === received,
              "reserved width has no transfer effect");
        rx_clear = 1; cycle();
        check(rx_output === 0, "reserved width permits explicit RX clear");

        // Reset suppresses admissions and forces control/SHIFT state to baseline.
        reset_n = 0; write_valid = 1; promote = 3; #1;
        check(write_accept === 0 && write_reject === 0 && promote_accept === 0, "reset handshakes");
        check(active_bank === 0 && tx_output === 0 && rx_output === 0, "reset clears state");
        $display("PASS depth=%0d latches=%0d: banks, protection, promotion, SHIFT", DEPTH, USE_LATCHES);
        $finish;
    end
endmodule
