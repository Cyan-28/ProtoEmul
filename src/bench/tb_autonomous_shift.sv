`timescale 1ns/1ps
// Timer + count + existing SHIFT, with one launch and no per-bit instructions.
module tb_autonomous_shift;
    reg clk = 0;
    always #5 clk = ~clk;
    reg reset_n = 0, launch = 0, cancel = 0, enable = 1, permit = 1;
    reg [1:0] width = 0;
    reg lsb_first = 0;
    reg [5:0] length = 8;
    reg [15:0] first_delay = 2, period_value = 3;
    reg [31:0] payload = 32'h96c35aa7;
    wire timer_active, count_active, valid, tick, done;
    wire [5:0] remaining;
    wire serial;
    wire [31:0] rx_data, tx_data;
    integer wc, direction, bits_seen, clock_edges, checks = 0;
    reg [31:0] expected_payload;
    pe_div timer (
        .clk_i(clk), .reset_n_i(reset_n), .start_i(launch), .stop_i(cancel),
        .first_delay_i(first_delay), .period_i(period_value), .periodic_i(1'b1),
        .enable_i(enable), .event_ready_i(permit && count_active), .last_event_i(remaining == 1),
        .start_accept_o(), .start_reject_o(), .event_valid_o(valid), .event_accept_o(tick),
        .active_o(timer_active), .remaining_o()
    );
    pe_cnt counter (
        .clk_i(clk), .reset_n_i(reset_n), .start_i(launch), .stop_i(cancel), .count_i(length),
        .event_i(tick), .start_accept_o(), .start_reject_o(), .event_accept_o(), .done_o(done),
        .active_o(count_active), .remaining_o(remaining)
    );
    pe_shift shift (
        .clk_i(clk), .reset_n_i(reset_n), .width_i(width), .lsb_first_i(lsb_first),
        .tx_load_i(launch), .tx_data_i(payload), .tx_advance_i(tick), .rx_clear_i(launch),
        .rx_sample_i(tick), .serial_i(serial), .serial_o(serial), .tx_data_o(tx_data), .rx_data_o(rx_data)
    );
    task cycle;
        begin @(posedge clk); #1; @(negedge clk); #1; end
    endtask
    task check(input condition, input string message);
        begin checks = checks+1; if (condition !== 1'b1) $fatal(1, "%s", message); end
    endtask
    initial begin #100000; $fatal(1, "autonomous SHIFT timeout"); end
    initial begin
        cycle(); reset_n = 1;
        for (wc = 0; wc < 3; wc = wc+1) begin
            for (direction = 0; direction < 2; direction = direction+1) begin
                width = wc; lsb_first = direction; length = 8 << wc;
                expected_payload = payload & (32'hffffffff >> (32-length));
                enable = 1; permit = 1; launch = 1; cycle(); launch = 0;
                bits_seen = 0; clock_edges = 0;
                while (count_active) begin
                    // Pause progression and stall due events independently.
                    enable = (clock_edges % 7 != 3);
                    permit = (clock_edges % 5 != 2);
                    #1;
                    if (tick) begin
                        check(serial === payload[direction ? bits_seen : length-1-bits_seen], "autonomous wire order");
                        bits_seen = bits_seen+1;
                        check(done === (bits_seen == length), "completion includes final shifted bit");
                    end else check(!done, "no completion without accepted bit");
                    cycle(); clock_edges = clock_edges+1;
                    if (clock_edges > 1000) $fatal(1, "transfer made no progress");
                end
                check(!timer_active && bits_seen == length, "timer and counter finish together");
                check(rx_data === expected_payload && tx_data === 0, "autonomous full-duplex payload");
                repeat (4) begin cycle(); check(!tick && !done && rx_data === expected_payload, "no stray event after completion"); end
            end
        end
        launch = 1; enable = 1; permit = 0; cycle(); launch = 0;
        repeat (4) cycle();
        check(valid && !tick, "due transfer waits for effect permission");
        cancel = 1; permit = 1; #1; check(!tick && !done, "cancel suppresses even a due event");
        cycle(); check(!timer_active && !count_active, "cancel leaves primitives quiescent");
        $display("PASS autonomous_shift checks=%0d: six formats, pauses, backpressure, final event, cancellation", checks);
        $finish;
    end
endmodule
