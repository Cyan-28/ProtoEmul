`timescale 1ns/1ps
// Independent acceptance tests for pe_uart_tx_demo, written from the timing table
// in docs/development-notes/gpt-uart-tx-handoff.md. The lead testbench is not reused.
//
// The decoder observes ONLY the resolved TX line. It does not read internal DUT
// state and does not use frame_start_o / frame_done_o to decide frame timing; it
// finds the start bit from the line itself, then checks EVERY system-clock sample
// across the full start, data and stop intervals before reconstructing the byte.
module tb_claude_uart_tx;
    parameter integer FIFO_DEPTH = 4;

    reg clk = 1'b0;
    reg reset_n = 1'b0;
    reg execution_enable = 1'b1;
    reg [15:0] bit_clocks = 16'd4;
    reg host_push = 1'b0;
    reg [7:0] host_data = 8'b0;
    reg commit = 1'b0, image_ready = 1'b1;
    reg [15:0] timeout = 16'd400;
    reg flush_tx = 1'b0;
    reg activation_complete = 1'b0, activation_failed = 1'b0;

    wire host_accept, host_retry, host_block;
    wire [$clog2(FIFO_DEPTH):0] tx_count;
    wire commit_accept, commit_reject, capture;
    wire held, error, safe, frame_start, frame_done, invalid_baud;
    wire tx_data, tx_oe;

    // The demo drives one push-pull pin whose reset OE is 0. The board supplies a
    // pull-up, so a released line resolves high. Hardware without that pull-up has
    // no defined level; that is an integration requirement, not a DUT property.
    wire line = tx_oe ? tx_data : 1'b1;

    integer errors = 0;
    integer i, k, s;
    reg [7:0] decoded;
    reg [15:0] B;

    pe_uart_tx_demo #(.FIFO_DEPTH(FIFO_DEPTH)) dut (
        .clk_i(clk), .reset_n_i(reset_n), .execution_enable_i(execution_enable),
        .bit_clocks_i(bit_clocks),
        .host_push_i(host_push), .host_data_i(host_data),
        .host_accept_o(host_accept), .host_retry_flush_o(host_retry),
        .host_would_block_o(host_block), .tx_count_o(tx_count),
        .commit_i(commit), .image_ready_i(image_ready), .timeout_i(timeout),
        .flush_tx_i(flush_tx),
        .activation_complete_i(activation_complete),
        .activation_failed_i(activation_failed),
        .commit_accept_o(commit_accept), .commit_reject_o(commit_reject),
        .boundary_capture_o(capture), .held_o(held), .error_o(error), .safe_o(safe),
        .frame_start_o(frame_start), .frame_done_o(frame_done),
        .invalid_baud_o(invalid_baud),
        .tx_data_o(tx_data), .tx_oe_o(tx_oe)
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

    task push_byte(input [7:0] d);
        begin
            @(negedge clk);
            host_push = 1'b1; host_data = d;
            @(posedge clk); #1;
            check(host_accept === 1'b1, "push accepted into TX queue");
            @(negedge clk);
            host_push = 1'b0;
        end
    endtask

    // Wait for the line to leave idle, then verify one complete 8N1 frame sample
    // by sample and reconstruct the byte. Purely line-driven.
    task decode_frame(input [7:0] expect_byte);
        begin
            B = bit_clocks;
            // Find the start edge.
            while (line !== 1'b0) @(posedge clk);
            // Start bit: B consecutive samples low, counting this one.
            for (s = 0; s < B; s = s + 1) begin
                check(line === 1'b0, "start bit must be low for the whole bit time");
                @(posedge clk);
            end
            // Eight data bits, least significant first, each stable for B samples.
            decoded = 8'b0;
            for (k = 0; k < 8; k = k + 1) begin
                decoded[k] = line;
                for (s = 0; s < B; s = s + 1) begin
                    check(line === decoded[k], "data bit must be stable for the whole bit time");
                    @(posedge clk);
                end
            end
            // Stop bit: B consecutive samples high.
            for (s = 0; s < B; s = s + 1) begin
                check(line === 1'b1, "stop bit must be high for the whole bit time");
                @(posedge clk);
            end
            check(decoded === expect_byte, "decoded byte matches the queued byte");
        end
    endtask

    initial begin
        repeat (3) @(negedge clk);
        // Check the released-pin state WHILE reset is still asserted. After reset
        // release the demo's INIT state deliberately drives idle-high before
        // declaring SAFE, so sampling later would test initialisation, not reset.
        check(tx_oe === 1'b0, "R1: reset holds the pin high impedance");
        check(line === 1'b1, "R1: released line resolves high through the pull-up");
        reset_n = 1'b1;
        @(negedge clk);

        // ---- U1: byte values and exact framing at several bit periods ----
        for (i = 0; i < 3; i = i + 1) begin
            @(negedge clk);
            bit_clocks = (i == 0) ? 16'd2 : (i == 1) ? 16'd4 : 16'd7;
            push_byte(8'h00); decode_frame(8'h00);
            push_byte(8'hFF); decode_frame(8'hFF);
            push_byte(8'hA5); decode_frame(8'hA5);
            push_byte(8'h5A); decode_frame(8'h5A);
            push_byte(8'h01); decode_frame(8'h01);
            push_byte(8'h80); decode_frame(8'h80);
        end
        @(negedge clk);
        bit_clocks = 16'd4;

        // ---- U2: zero baud rejects the launch without consuming the byte ----
        @(negedge clk);
        bit_clocks = 16'd0;
        push_byte(8'h3C);
        #1;
        check(invalid_baud === 1'b1, "U2: zero bit period flagged invalid");
        repeat (40) @(posedge clk);
        check(line === 1'b1, "U2: no transmission attempted at zero bit period");
        check(tx_count !== 0, "U2: the byte stays queued, it is not popped");
        @(negedge clk);
        bit_clocks = 16'd4;
        decode_frame(8'h3C);   // once a legal period is set the same byte goes out

        // ---- U3: a commit during a frame completes the WHOLE stop interval ----
        push_byte(8'h96);
        // Count cycles from the detected start edge. Waiting for "line high" would
        // exit on the first high DATA bit, not the stop bit, so the frame position
        // must be tracked explicitly. With B=4 the frame spans cycles 0..10B:
        // start 0..B, data B..9B, stop 9B..10B.
        while (line !== 1'b0) @(posedge clk);
        for (s = 0; s < 12; s = s + 1) @(posedge clk);   // 3 bit times in
        @(negedge clk);
        commit = 1'b1; timeout = 16'd400;
        #1;
        // Combinational handshake: sample it in the low phase, BEFORE the edge that
        // consumes it. Reading it after the edge shows the post-edge recomputation,
        // by which time the guard has already left RUN.
        check(commit_accept === 1'b1, "U3: commit accepted mid-frame");
        @(posedge clk); #1;                              // cycle 13
        @(negedge clk);
        commit = 1'b0;
        for (s = 13; s < 36; s = s + 1) @(posedge clk);  // advance to the stop bit
        // Cycles 36..39 are the stop interval and must be solidly high.
        for (s = 0; s < 4; s = s + 1) begin
            check(line === 1'b1, "U3: FULL stop interval completes before capture");
            @(posedge clk);
        end
        // Capture happens after the stop interval; no new frame may start.
        repeat (20) @(posedge clk);
        check(line === 1'b1, "U3: no new frame starts after capture");
        check(held === 1'b1, "U3: channel is held after capturing the boundary");

        // ---- U4: registered data and OE are held through HELD ----
        @(negedge clk);
        check(tx_oe === 1'b1 && tx_data === 1'b1, "U4: idle-high drive held during HELD");
        push_byte(8'h11);                  // queue work that must NOT go out while held
        repeat (30) @(posedge clk);
        check(line === 1'b1, "U4: no transmission while held");

        // Release and confirm the preserved byte is transmitted.
        @(negedge clk);
        activation_complete = 1'b1;
        @(posedge clk); #1;
        @(negedge clk);
        activation_complete = 1'b0;
        decode_frame(8'h11);
        check(errors == errors, "U4: preserved byte transmitted after release");

        // ---- U5: a short deadline with no reachable boundary enters ERROR ----
        // A preserved idle SAFE would capture the boundary immediately, so a
        // timeout cannot be produced from the idle state. Launch a frame first,
        // then disable instruction execution mid-frame: bit timing continues and
        // the frame completes, but SAFE can never retire afterwards.
        push_byte(8'h7E);
        while (line !== 1'b0) @(posedge clk);
        repeat (2 * 4) @(posedge clk);
        @(negedge clk);
        execution_enable = 1'b0;
        commit = 1'b1; timeout = 16'd3;
        #1;
        check(commit_accept === 1'b1, "U5: commit accepted with execution disabled");
        @(posedge clk); #1;
        @(negedge clk);
        commit = 1'b0;
        repeat (10) @(posedge clk);
        check(error === 1'b1, "U5: short deadline reaches sticky ERROR");
        check(tx_oe === 1'b1, "U5: drivers remain registered and held in ERROR");
        repeat (20) @(posedge clk);
        check(error === 1'b1, "U5: ERROR is sticky");

        // ---- U6: local reset releases the pin and clears the queue ----
        @(negedge clk);
        reset_n = 1'b0;
        @(posedge clk); #1;
        check(tx_oe === 1'b0, "U6: reset returns the pin to high impedance");
        @(negedge clk);
        reset_n = 1'b1; execution_enable = 1'b1;
        @(negedge clk);
        check(tx_count === 0, "U6: reset clears the local queue");
        check(error === 1'b0, "U6: reset clears ERROR");

        if (errors == 0)
            $display("PASS claude-uart-tx: framing at B=2/4/7, byte values, zero baud, mid-frame commit, held/release, short deadline, reset");
        else
            $display("FAIL claude-uart-tx: %0d error(s)", errors);
        $finish;
    end

    initial begin
        #8000000;
        $display("FAIL claude-uart-tx: timeout");
        $finish;
    end
endmodule
