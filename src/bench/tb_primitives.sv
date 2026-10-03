`timescale 1ns/1ps
module tb_primitives;
    reg clk = 0;
    always #5 clk = ~clk;
    reg reset_n = 0;
    reg div_start = 0, div_stop = 0, periodic = 0, enable = 0, ready = 0, last_event = 0;
    reg [15:0] first_delay = 0, period_value = 0;
    wire div_start_accept, div_start_reject, event_valid, event_accept, div_active;
    wire [15:0] div_remaining;
    reg cnt_start = 0, cnt_stop = 0, cnt_event = 0;
    reg [5:0] count_value = 0;
    wire cnt_start_accept, cnt_start_reject, cnt_accept, cnt_done, cnt_active;
    wire [5:0] cnt_remaining;
    reg edge_enable = 0, rearm = 0;
    reg [3:0] levels = 0;
    wire [3:0] rising, falling;
    wire history_valid;
    integer first, interval, ticks, n, cycles, checks = 0;
    pe_div div (
        .clk_i(clk), .reset_n_i(reset_n), .start_i(div_start), .stop_i(div_stop),
        .first_delay_i(first_delay), .period_i(period_value), .periodic_i(periodic),
        .enable_i(enable), .event_ready_i(ready), .last_event_i(last_event),
        .start_accept_o(div_start_accept), .start_reject_o(div_start_reject),
        .event_valid_o(event_valid), .event_accept_o(event_accept), .active_o(div_active), .remaining_o(div_remaining)
    );
    pe_cnt cnt (
        .clk_i(clk), .reset_n_i(reset_n), .start_i(cnt_start), .stop_i(cnt_stop),
        .count_i(count_value), .event_i(cnt_event), .start_accept_o(cnt_start_accept),
        .start_reject_o(cnt_start_reject), .event_accept_o(cnt_accept), .done_o(cnt_done),
        .active_o(cnt_active), .remaining_o(cnt_remaining)
    );
    pe_edge edge_detector (
        .clk_i(clk), .reset_n_i(reset_n), .sample_enable_i(edge_enable), .rearm_i(rearm),
        .levels_i(levels), .rising_o(rising), .falling_o(falling), .history_valid_o(history_valid)
    );
    task cycle;
        begin @(posedge clk); #1; @(negedge clk); #1; end
    endtask
    task check(input condition, input string message);
        begin checks = checks+1; if (condition !== 1'b1) $fatal(1, "%s", message); end
    endtask
    initial begin #3000000; $fatal(1, "primitive test timeout"); end
    initial begin
        cycle(); reset_n = 1; enable = 1; ready = 1;
        // Separate first delay from reload period; changing inputs after launch
        // must not change either captured setting.
        for (first = 1; first <= 5; first = first+1) begin
            for (interval = 1; interval <= 5; interval = interval+1) begin
                first_delay = first; period_value = interval; periodic = 1; div_start = 1;
                #1; check(div_start_accept && !event_accept, "DIV start has no immediate tick");
                cycle(); div_start = 0; first_delay = 0; period_value = 0; periodic = 0;
                for (ticks = 0; ticks < 3; ticks = ticks+1) begin
                    cycles = (ticks == 0) ? first : interval;
                    for (n = 1; n <= cycles; n = n+1) begin
                        #1; check(event_accept === (n == cycles), "DIV event spacing");
                        cycle();
                    end
                end
                div_stop = 1; cycle(); div_stop = 0;
                check(!div_active && div_remaining == 0, "DIV stop clears running timer");
            end
        end
        first_delay = 3; period_value = 2; periodic = 1; div_start = 1; cycle(); div_start = 0;
        enable = 0; repeat (4) begin cycle(); check(div_remaining == 3 && !event_valid, "DIV pause freezes phase"); end
        enable = 1; ready = 0; cycle(); cycle();
        repeat (4) begin
            #1; check(event_valid && !event_accept && div_remaining == 1, "DIV backpressure retains due event");
            cycle();
        end
        // A busy start is rejected without restarting or cancelling the current work.
        div_start = 1; first_delay = 9; #1;
        check(div_start_reject && !div_start_accept, "DIV rejects busy start");
        cycle(); div_start = 0; ready = 1; last_event = 1; #1;
        check(event_accept, "last event is still accepted");
        cycle(); last_event = 0;
        check(!div_active && div_remaining == 0, "last event terminates periodic timer");
        first_delay = 0; div_start = 1; #1;
        check(div_start_reject, "zero first delay rejected"); cycle();
        first_delay = 1; period_value = 0; periodic = 1; #1;
        check(div_start_reject, "zero periodic reload rejected"); cycle();
        periodic = 0; #1; check(div_start_accept, "one-shot ignores unused reload period");
        cycle(); div_start = 0; #1; check(event_accept, "one-shot event at edge one");
        cycle(); check(!div_active, "one-shot terminates");
        div_start = 1; div_stop = 1; #1;
        check(div_start_reject && !event_accept, "stop wins start"); cycle(); div_start = 0; div_stop = 0;
        first_delay = 16'hffff; periodic = 0; div_start = 1; cycle(); div_start = 0;
        for (n = 1; n <= 65535; n = n+1) begin
            #1; check(event_accept === (n == 65535), "full-width DIV deadline"); cycle();
        end
        check(!div_active && div_remaining == 0, "DIV does not wrap after maximum delay");

        // Counter sees only accepted events, with bubbles between them.
        cnt_event = 1; count_value = 0; cnt_start = 1; #1;
        check(cnt_start_reject && !cnt_accept, "zero CNT launch and idle event rejected");
        cycle(); cnt_start = 0;
        for (ticks = 1; ticks <= 63; ticks = ticks+1) begin
            count_value = ticks; cnt_start = 1; #1;
            check(cnt_start_accept && !cnt_accept && !cnt_done, "CNT launch does not consume event");
            cycle(); cnt_start = 0; count_value = 0;
            for (n = 1; n <= ticks; n = n+1) begin
                cnt_event = 0; cycle(); check(cnt_remaining == ticks-n+1, "CNT ignores no-event clocks");
                cnt_event = 1; #1; check(cnt_accept && cnt_done === (n == ticks), "CNT final-event done");
                cycle();
            end
            check(!cnt_active && cnt_remaining == 0 && !cnt_accept, "CNT stops without underflow");
        end
        count_value = 2; cnt_start = 1; cycle(); #1;
        check(cnt_start_reject && cnt_accept, "busy CNT start rejected while old event proceeds");
        cycle(); cnt_start = 0; cnt_stop = 1; #1;
        check(!cnt_done && !cnt_accept, "CNT stop cancels final event");
        cycle(); cnt_stop = 0;
        check(!cnt_active && cnt_remaining == 0, "CNT stop clears state");

        // The first sample and explicit rearm establish history without an edge.
        levels = 4'b1010; edge_enable = 1; #1;
        check(!history_valid && rising == 0 && falling == 0, "EDGE first sample suppresses fabricated edge");
        cycle(); levels = 4'b1100; #1;
        check(rising == 4'b0100 && falling == 4'b0010, "EDGE independent rising and falling pins");
        cycle(); #1; check(rising == 0 && falling == 0, "EDGE not repeated at stable level");
        edge_enable = 0; levels = 0; cycle();
        check(rising == 0 && falling == 0, "disabled EDGE emits no events");
        edge_enable = 1; #1;
        check(falling == 4'b1100, "resumed EDGE compares with last enabled sample");
        cycle(); edge_enable = 0; rearm = 1; levels = 15; #1;
        check(rising == 0 && falling == 0, "rearm suppresses edge");
        cycle(); rearm = 0; edge_enable = 1; #1;
        check(rising == 0 && falling == 0, "rearm updates history even when sampling disabled");
        cycle();
        reset_n = 0; div_start = 1; cnt_start = 1; #1;
        check(!div_active && !cnt_active && !history_valid && !event_accept && !cnt_accept && rising == 0 && falling == 0,
              "reset clears state and suppresses events");
        $display("PASS primitives checks=%0d: DIV timing/pause, CNT completion, EDGE rearm", checks);
        $finish;
    end
endmodule
