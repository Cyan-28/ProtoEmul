`timescale 1ns/1ps
// Developer wire checker: no reads of DUT state, SHIFT, timer or counter internals.
module tb_uart_tx_demo;
    reg clk = 0;
    always #5 clk = ~clk;
    reg reset_n = 0, enable = 1;
    reg [15:0] bit_clocks = 4, deadline = 1000;
    reg host_push = 0;
    reg [7:0] host_data = 0;
    wire host_accept, retry_flush, would_block;
    wire [2:0] queued;
    reg commit = 0, image_ready = 1, flush_tx = 0, complete = 0, failed = 0;
    wire commit_accept, commit_reject, capture, held, error, safe_flag, frame_start, frame_done, invalid_baud;
    wire tx_data, tx_oe;
    wire tx_line = tx_oe ? tx_data : 1'b1; // External pull-up for the reset high-Z state.
    reg monitor_enable = 0, receiving = 0;
    reg [7:0] expected [0:1023];
    integer expected_period [0:1023];
    integer offered = 0, received = 0, total_frames = 0;
    integer phase = 0, wire_bit = 0, active_period = 1;
    reg [9:0] expected_frame;
    reg [7:0] decoded;
    integer checks = 0, selector, baud_value, value, wait_cycles, offset;
    reg snapshot_data, snapshot_oe;
    reg [1023:0] vcd_path;
    pe_uart_tx_demo dut (
        .clk_i(clk), .reset_n_i(reset_n), .execution_enable_i(enable), .bit_clocks_i(bit_clocks),
        .host_push_i(host_push), .host_data_i(host_data), .host_accept_o(host_accept),
        .host_retry_flush_o(retry_flush), .host_would_block_o(would_block), .tx_count_o(queued),
        .commit_i(commit), .image_ready_i(image_ready), .timeout_i(deadline), .flush_tx_i(flush_tx),
        .activation_complete_i(complete), .activation_failed_i(failed), .commit_accept_o(commit_accept),
        .commit_reject_o(commit_reject), .boundary_capture_o(capture), .held_o(held), .error_o(error),
        .safe_o(safe_flag), .frame_start_o(frame_start), .frame_done_o(frame_done), .invalid_baud_o(invalid_baud),
        .tx_data_o(tx_data), .tx_oe_o(tx_oe)
    );
    task check(input condition, input string message);
        begin checks = checks+1; if (condition !== 1'b1) $fatal(1, "%s received=%0d offered=%0d", message, received, offered); end
    endtask
    task cycle;
        begin @(posedge clk); #1; @(negedge clk); #1; end
    endtask
    // Inspect every system-clock sample, including entire start and stop intervals.
    // Neither launch/done signals nor any internal DUT signal feed this checker.
    always @(negedge clk) begin
        if (!reset_n) begin received = 0; receiving = 0; end
        else if (!monitor_enable) receiving = 0;
        else begin
            if (!receiving && tx_line === 1'b0) begin
                check(received < offered, "unexpected UART frame");
                receiving = 1; phase = 0; wire_bit = 0; decoded = 0;
                expected_frame = {1'b1,expected[received],1'b0};
                active_period = expected_period[received];
            end
            if (receiving) begin
                check(tx_oe && tx_line === expected_frame[wire_bit], "UART pin level/bit duration");
                if (wire_bit >= 1 && wire_bit <= 8 && phase == (active_period-1)/2)
                    decoded[wire_bit-1] = tx_line;
                if (phase == active_period-1) begin
                    phase = 0;
                    if (wire_bit == 9) begin
                        check(decoded === expected[received], "UART decoded byte order");
                        received = received+1; total_frames = total_frames+1; receiving = 0;
                    end else wire_bit = wire_bit+1;
                end else phase = phase+1;
            end else check(tx_line === 1'b1, "UART idle high");
        end
    end
    task reset_case;
        begin
            monitor_enable = 0; reset_n = 0; host_push = 0; commit = 0;
            enable = 1; image_ready = 1; flush_tx = 0; complete = 0; failed = 0; deadline = 1000;
            offered = 0; cycle(); check(!tx_oe && tx_data, "reset high-Z with idle data");
            reset_n = 1; cycle(); cycle();
            check(safe_flag && tx_oe && tx_data, "initialized idle and SAFE");
            monitor_enable = 1;
        end
    endtask
    task send_byte(input [7:0] data, input integer expected_clocks, input expect_transmit);
        integer waited;
        begin
            host_data = data; host_push = 1; waited = 0; #1;
            while (!host_accept) begin
                check(would_block && !retry_flush, "normal enqueue may only block on full");
                cycle(); #1; waited = waited+1;
                if (waited > 10000) $fatal(1, "host enqueue timeout");
            end
            if (expect_transmit) begin
                expected[offered] = data; expected_period[offered] = expected_clocks; offered = offered+1;
            end
            cycle(); host_push = 0;
        end
    endtask
    task wait_received(input integer count);
        integer waited;
        begin
            waited = 0;
            while (received < count) begin
                cycle(); waited = waited+1;
                if (waited > 10000) $fatal(1, "UART receive timeout");
            end
        end
    endtask
    task wait_start;
        integer waited;
        begin
            waited = 0; #1;
            while (!frame_start) begin
                cycle(); #1; waited = waited+1;
                if (waited > 100) $fatal(1, "frame launch timeout");
            end
            cycle();
        end
    endtask
    initial begin
        if ($value$plusargs("vcd=%s", vcd_path)) begin $dumpfile(vcd_path); $dumpvars(0,tb_uart_tx_demo); end
        #5000000; $fatal(1, "UART demo test timeout");
    end
    initial begin
        // All byte values at minimum, even and odd integer baud divisors.
        for (selector = 0; selector < 4; selector = selector+1) begin
            case (selector) 0: baud_value = 1; 1: baud_value = 2; 2: baud_value = 7; 3: baud_value = 16; endcase
            bit_clocks = baud_value; reset_case();
            for (value = 0; value < 256; value = value+1) send_byte(value, baud_value, 1);
            wait_received(256); repeat (4) cycle(); check(safe_flag && queued == 0, "completed stream is idle-safe");
        end
        // Zero baud stalls admission without consuming data or destroying SAFE.
        bit_clocks = 0; reset_case(); send_byte(8'h81, 3, 1);
        repeat (8) begin cycle(); check(invalid_baud && queued == 1 && safe_flag && tx_data, "zero baud rejects launch atomically"); end
        bit_clocks = 3; wait_received(1); repeat (3) cycle();

        // Preserve queued bytes across idle capture, held host activity and release.
        bit_clocks = 4; reset_case(); enable = 0;
        send_byte(8'h35,4,1); commit = 1; #1;
        check(commit_accept && capture && !frame_start, "idle SAFE captures with execution disabled");
        cycle(); commit = 0; enable = 1; send_byte(8'ha6,4,1);
        repeat (3) begin cycle(); check(held && queued == 2 && tx_data && tx_oe, "hold preserves FIFO and pin registers"); end
        complete = 1; cycle(); complete = 0;
        check(!held && queued == 2 && tx_data, "release itself neither pops nor changes pin");
        wait_received(2); repeat (3) cycle();

        // Request drain at every system-cycle offset throughout a 4-clock-bit frame.
        for (offset = 0; offset < 40; offset = offset+1) begin
            bit_clocks = 4; reset_case(); enable = 0; send_byte(8'h5a,4,1); enable = 1; wait_start();
            repeat (offset) cycle(); commit = 1; #1; check(commit_accept && !capture, "in-frame commit starts unsafe drain");
            cycle(); commit = 0;
            wait_cycles = 0;
            while (!held) begin cycle(); wait_cycles = wait_cycles+1; if (wait_cycles > 45) $fatal(1, "drain missed completed frame"); end
            check(!error && received == 1 && tx_data && tx_oe && queued == 0, "drain captures only after complete stop interval");
        end

        // Commit is frame edge 1, SAFE can retire at frame edge 41: T=40.
        bit_clocks = 4; reset_case(); enable = 0; send_byte(8'ha5,4,1); enable = 1; wait_start();
        deadline = 40; commit = 1; cycle(); commit = 0;
        repeat (39) cycle(); check(!held && !error, "deadline not resolved before SAFE edge");
        #1; check(capture, "fresh SAFE wins exact drain expiry after stop");
        cycle(); check(held && !error && received == 1, "deadline boundary capture succeeds");

        // Baud is frozen by DIV at launch; autonomous frame ignores sequencer stalls.
        bit_clocks = 7; reset_case(); enable = 0; send_byte(8'h96,7,1); enable = 1; wait_start();
        enable = 0; bit_clocks = 1; wait_received(1); repeat (3) cycle();
        check(!safe_flag && tx_data, "completed autonomous frame waits for SAFE retirement");
        enable = 1; cycle(); check(safe_flag, "SAFE retires after execution resumes");

        // Flush pending during drain must not disrupt the byte already in flight.
        bit_clocks = 4; reset_case(); enable = 0;
        send_byte(8'h3c,4,1); send_byte(8'hde,4,0); enable = 1; wait_start();
        flush_tx = 1; commit = 1; cycle(); commit = 0;
        while (!held) cycle();
        check(received == 1 && queued == 1 && !error, "drain leaves queued sentinel for activation-time flush");
        host_push = 1; host_data = 8'h77; complete = 1; #1;
        check(retry_flush && !host_accept && !would_block, "release flush reports explicit retry");
        cycle(); complete = 0; check(queued == 0, "flush discards only at successful release");
        expected[offered] = 8'h77; expected_period[offered] = 4; offered = offered+1;
        #1; check(host_accept && !retry_flush, "retry accepted after flush");
        cycle(); host_push = 0; wait_received(2); repeat (3) cycle();

        // Timeout may freeze a partial frame; no automatic stop or bus recovery.
        monitor_enable = 0; bit_clocks = 4; reset_case(); monitor_enable = 0; enable = 0;
        send_byte(8'h00,4,0); send_byte(8'hcc,4,0); enable = 1; wait_start(); enable = 0;
        flush_tx = 1; commit = 1; deadline = 2; cycle(); commit = 0; cycle();
        snapshot_data = tx_data; snapshot_oe = tx_oe; cycle();
        check(error && held && queued == 1 && tx_data === snapshot_data && tx_oe === snapshot_oe, "timeout holds drivers and preserves queue");
        complete = 1; bit_clocks = 1;
        repeat (5) begin cycle(); check(error && tx_data === snapshot_data && tx_oe === snapshot_oe && queued == 1, "sticky ERROR has no late pin effect or flush"); end

        bit_clocks = 4; reset_case(); enable = 0; send_byte(8'hbb,4,0);
        commit = 1; flush_tx = 1; cycle(); commit = 0; complete = 1; failed = 1;
        cycle(); check(error && held && queued == 1 && tx_data && tx_oe, "activation failure preserves queued byte and idle pins");
        monitor_enable = 0;
        $display("PASS uart_tx_demo frames=%0d checks=%0d: 8N1, all bytes, drain offsets, stalls, preserve/flush, held errors", total_frames, checks);
        $finish;
    end
endmodule
