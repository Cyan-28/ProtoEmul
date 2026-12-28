`timescale 1ns/1ps
// Independent acceptance tests for pe_uart_rx_demo, written from the 8N1 contract
// in docs/development-notes/gpt-uart-rx-handoff.md. The lead testbench is not reused.
//
// The stimulus is my own 8N1 encoder driving the asynchronous wire. The checks
// read only the host queue interface. Nothing reads internal framing state, and
// frame timing is not taken from frame_start_o / frame_done_o.
module tb_claude_uart_rx;
    parameter integer FIFO_DEPTH = 4;

    reg clk = 1'b0;
    reg reset_n = 1'b0;
    reg execution_enable = 1'b1;
    reg rx_line = 1'b1;                 // idle high
    reg [15:0] bit_clocks = 16'd8;   // RX requires >= 8; below that invalid_baud_o asserts
    reg host_pop = 1'b0;
    reg commit = 1'b0, image_ready = 1'b1;
    reg [15:0] timeout = 16'd2000;
    reg flush_rx = 1'b0;
    reg activation_complete = 1'b0, activation_failed = 1'b0;

    wire [7:0] host_data;
    wire host_accept, host_retry, host_block;
    wire [$clog2(FIFO_DEPTH):0] rx_count;
    wire commit_accept, commit_reject, capture, held, error, safe, timed_out;
    wire input_ready, armed, frame_active, frame_start, frame_done, byte_accept;
    wire false_start, framing_error, overrun, invalid_baud;

    integer errors = 0;
    integer i, k;
    reg [7:0] got;

    pe_uart_rx_demo #(.FIFO_DEPTH(FIFO_DEPTH)) dut (
        .clk_i(clk), .reset_n_i(reset_n), .execution_enable_i(execution_enable),
        .asynchronous_rx_i(rx_line), .bit_clocks_i(bit_clocks),
        .host_pop_i(host_pop), .host_data_o(host_data),
        .host_accept_o(host_accept), .host_retry_flush_o(host_retry),
        .host_would_block_o(host_block), .rx_count_o(rx_count),
        .commit_i(commit), .image_ready_i(image_ready), .timeout_i(timeout),
        .flush_rx_i(flush_rx),
        .activation_complete_i(activation_complete),
        .activation_failed_i(activation_failed),
        .commit_accept_o(commit_accept), .commit_reject_o(commit_reject),
        .boundary_capture_o(capture), .held_o(held), .error_o(error),
        .safe_o(safe), .timeout_o(timed_out),
        .input_ready_o(input_ready), .armed_o(armed), .frame_active_o(frame_active),
        .frame_start_o(frame_start), .frame_done_o(frame_done),
        .byte_accept_o(byte_accept), .false_start_o(false_start),
        .framing_error_o(framing_error), .overrun_o(overrun),
        .invalid_baud_o(invalid_baud)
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

    // My own 8N1 encoder: start low, eight data bits LSB first, stop high.
    task send_byte(input [7:0] value);
        integer b, c;
        begin
            rx_line = 1'b0;
            for (c = 0; c < bit_clocks; c = c + 1) @(posedge clk);
            for (b = 0; b < 8; b = b + 1) begin
                rx_line = value[b];
                for (c = 0; c < bit_clocks; c = c + 1) @(posedge clk);
            end
            rx_line = 1'b1;
            for (c = 0; c < bit_clocks; c = c + 1) @(posedge clk);
        end
    endtask

    // Idle the wire for n bit periods.
    task idle(input integer n);
        integer c;
        begin
            rx_line = 1'b1;
            for (c = 0; c < n * bit_clocks; c = c + 1) @(posedge clk);
        end
    endtask

    // Pop one byte from the host side, waiting until one is available.
    task pop_byte(output [7:0] value);
        integer guard;
        begin
            value = 8'hxx;
            guard = 0;
            while (rx_count == 0 && guard < 20000) begin
                @(posedge clk);
                guard = guard + 1;
            end
            check(rx_count != 0, "a byte became available to pop");
            // host_accept_o and host_data_o are COMBINATIONAL and are consumed by
            // the edge that performs the pop. Sample them in the low phase, before
            // that edge; reading them afterwards shows the post-pop recomputation
            // with the queue already drained.
            @(negedge clk);
            host_pop = 1'b1;
            #1;
            check(host_accept === 1'b1, "host pop accepted when queue nonempty");
            value = host_data;
            @(posedge clk); #1;
            @(negedge clk);
            host_pop = 1'b0;
        end
    endtask

    initial begin
        repeat (4) @(negedge clk);
        reset_n = 1'b1;

        // ---- R1: nothing is received before qualification completes ----
        // The contract requires ten complete bit periods of synchronized idle
        // high before arming. Send a byte immediately; it must NOT be accepted.
        send_byte(8'h5A);
        check(rx_count === 0, "R1: no byte accepted before qualification");

        // ---- R2: after idle qualification, framing works for many values ----
        idle(14);
        check(armed === 1'b1, "R2: receiver arms after sustained idle");
        check(input_ready === 1'b1, "R2: input path reports settled");

        send_byte(8'h00); idle(2); pop_byte(got);
        check(got === 8'h00, "R2: byte 0x00 received");
        send_byte(8'hFF); idle(2); pop_byte(got);
        check(got === 8'hFF, "R2: byte 0xFF received");
        send_byte(8'hA5); idle(2); pop_byte(got);
        check(got === 8'hA5, "R2: byte 0xA5 received");
        send_byte(8'h5A); idle(2); pop_byte(got);
        check(got === 8'h5A, "R2: byte 0x5A received");
        send_byte(8'h01); idle(2); pop_byte(got);
        check(got === 8'h01, "R2: byte 0x01 received");
        send_byte(8'h80); idle(2); pop_byte(got);
        check(got === 8'h80, "R2: byte 0x80 received");

        // ---- R3: byte ORDER is preserved across a burst ----
        send_byte(8'h11); send_byte(8'h22); send_byte(8'h33);
        idle(3);
        pop_byte(got); check(got === 8'h11, "R3: first byte of burst");
        pop_byte(got); check(got === 8'h22, "R3: second byte of burst");
        pop_byte(got); check(got === 8'h33, "R3: third byte of burst");

        // ---- R4: a false start is rejected and does not enqueue a byte ----
        idle(12);
        rx_line = 1'b0;
        for (k = 0; k < bit_clocks / 2; k = k + 1) @(posedge clk);
        rx_line = 1'b1;                 // returns high before the start completes
        idle(12);
        check(rx_count === 0, "R4: a glitch shorter than a start bit enqueues nothing");

        // ---- R5: a framing error (stop bit low) enqueues no byte ----
        idle(12);
        rx_line = 1'b0;                 // start
        for (k = 0; k < bit_clocks; k = k + 1) @(posedge clk);
        for (i = 0; i < 8; i = i + 1) begin
            rx_line = 1'b1;
            for (k = 0; k < bit_clocks; k = k + 1) @(posedge clk);
        end
        rx_line = 1'b0;                 // WRONG stop bit
        for (k = 0; k < bit_clocks; k = k + 1) @(posedge clk);
        idle(14);
        check(rx_count === 0, "R5: a bad stop bit enqueues no byte");

        // ---- R6: recovery after the error, a good byte is still received ----
        idle(12);
        send_byte(8'h7E); idle(3);
        pop_byte(got);
        check(got === 8'h7E, "R6: receiver recovers and frames a fresh byte");

        // ---- R7: a bit period below the documented minimum is rejected ----
        // invalid_baud_o is (bit_clocks_i < 8): the receiver needs enough samples
        // per bit to find a midpoint, so it rejects faster settings outright.
        @(negedge clk);
        bit_clocks = 16'd7;
        #1;
        check(invalid_baud === 1'b1, "R7: sub-minimum bit period flagged invalid");
        check(armed === 1'b0, "R7: receiver disarms at an invalid bit period");
        @(negedge clk);
        bit_clocks = 16'd0;
        #1;
        check(invalid_baud === 1'b1, "R7: zero bit period flagged invalid");
        @(negedge clk);
        bit_clocks = 16'd8;

        // ---- R8: reset clears the queue ----
        idle(12);
        send_byte(8'hC3); idle(3);
        check(rx_count !== 0, "R8: a byte is queued before reset");
        @(negedge clk);
        reset_n = 1'b0;
        repeat (2) @(posedge clk);
        @(negedge clk);
        reset_n = 1'b1;
        @(negedge clk);
        check(rx_count === 0, "R8: reset clears the receive queue");

        if (errors == 0)
            $display("PASS claude-uart-rx: qualification, framing, order, false start, framing error, recovery, zero baud, reset");
        else
            $display("FAIL claude-uart-rx: %0d error(s)", errors);
        $finish;
    end

    initial begin
        #20000000;
        $display("FAIL claude-uart-rx: timeout");
        $finish;
    end
endmodule
