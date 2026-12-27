`timescale 1ns/1ps
// Actual guard + queue connection. Loader/activation results remain test inputs.
module tb_guard_queues;
    reg clk = 0;
    always #5 clk = ~clk;
    reg reset_n = 0, enable = 1, safe_request = 0, commit = 0;
    reg [3:0] deadline = 4;
    reg complete = 0, failed = 0;
    wire effect_ready, effect_accept, safe_flag, held, error, drain;
    wire commit_accept, capture, timeout_event, release_event;
    reg [1:0] policy = 0;
    wire pending, consumed;
    wire [1:0] applied;
    reg host_push = 0, host_pop = 0, program_pop = 0, program_push = 0;
    reg [7:0] host_data = 0, program_data = 0;
    wire tx_ready, rx_ready, program_pop_accept, program_push_accept;
    wire host_push_accept, host_pop_accept, tx_retry, rx_retry;
    wire [7:0] host_read, program_read;
    wire [2:0] tx_count, rx_count;
    integer checks = 0;
    assign effect_ready = (program_pop && tx_ready) || (program_push && rx_ready);
    pe_safe_drain #(.WATCHDOG_WIDTH(4)) guard (.keep_i(1'b0), .cancel_o(), .revoke_i(1'b0), 
        .clk_i(clk), .reset_n_i(reset_n), .execution_enable_i(enable), .quiescent_i(1'b1),
        .safe_request_i(safe_request), .instruction_effect_i(effect_ready), .autonomous_effect_i(1'b0),
        .instruction_effect_accept_o(effect_accept), .autonomous_effect_accept_o(),
        .safe_accept_o(), .execution_allowed_o(), .commit_i(commit), .image_ready_i(1'b1),
        .timeout_i(deadline), .commit_accept_o(commit_accept), .commit_reject_o(),
        .boundary_capture_o(capture), .timeout_o(timeout_event),
        .activation_complete_i(complete), .activation_failed_i(failed), .release_o(release_event),
        .safe_o(safe_flag), .drain_o(drain), .held_o(held), .error_o(error), .remaining_o()
    );
    pe_channel_queues #(.DEPTH(4)) queues (.cancel_i(1'b0), 
        .clk_i(clk), .reset_n_i(reset_n), .commit_accept_i(commit_accept), .commit_flush_i(policy),
        .activation_success_i(release_event), .activation_abort_i(error || (held && failed)),
        .update_pending_o(pending), .frozen_flush_o(), .activation_consumed_o(consumed), .flush_applied_o(applied),
        .host_tx_push_i(host_push), .host_tx_data_i(host_data), .host_tx_accept_o(host_push_accept),
        .host_tx_retry_flush_o(tx_retry), .host_tx_would_block_o(),
        .host_rx_pop_i(host_pop), .host_rx_data_o(host_read), .host_rx_accept_o(host_pop_accept),
        .host_rx_retry_flush_o(rx_retry), .host_rx_would_block_o(),
        .program_allow_i(effect_accept), .program_tx_pop_i(program_pop), .program_tx_ready_o(tx_ready),
        .program_tx_accept_o(program_pop_accept), .program_tx_data_o(program_read),
        .program_rx_push_i(program_push), .program_rx_data_i(program_data), .program_rx_ready_o(rx_ready),
        .program_rx_accept_o(program_push_accept), .tx_empty_o(), .tx_full_o(), .rx_empty_o(), .rx_full_o(),
        .tx_count_o(tx_count), .rx_count_o(rx_count)
    );
    task check(input condition, input string message);
        begin checks = checks+1; if (condition !== 1'b1) $fatal(1, "%s", message); end
    endtask
    task cycle;
        begin @(posedge clk); #1; @(negedge clk); #1; end
    endtask
    task reset_case;
        begin
            reset_n = 0; enable = 1; safe_request = 0; commit = 0; complete = 0; failed = 0;
            host_push = 0; host_pop = 0; program_pop = 0; program_push = 0; policy = 0; deadline = 4;
            cycle(); reset_n = 1;
        end
    endtask
    task seed_queues;
        begin
            host_push = 1; program_push = 1; host_data = 8'h11; program_data = 8'ha1;
            cycle(); host_data = 8'h22; program_data = 8'hb2; cycle();
            host_push = 0; program_push = 0;
            check(tx_count == 2 && rx_count == 2, "seed queue counts");
        end
    endtask
    task declare_safe;
        begin safe_request = 1; cycle(); safe_request = 0; check(safe_flag, "SAFE declared"); end
    endtask
    initial begin #100000; $fatal(1, "guard/queues integration timeout"); end
    initial begin
        reset_case(); seed_queues(); declare_safe();
        commit = 1; program_pop = 1; #1;
        check(commit_accept && capture && !program_pop_accept, "SAFE capture vetoes ready POP");
        cycle(); commit = 0;
        check(held && pending && tx_count == 2 && rx_count == 2, "capture preserves queued bytes");
        host_push = 1; host_data = 8'h33; host_pop = 1; #1;
        check(host_push_accept && host_pop_accept && host_read == 8'ha1, "host service during hold");
        cycle(); host_push = 0; host_pop = 0;
        complete = 1; #1;
        check(release_event && consumed && applied == 0 && !program_pop_accept, "default release preserves FIFO");
        cycle(); complete = 0;
        check(!held && !pending && tx_count == 3 && rx_count == 1, "release keeps ordered contents");
        #1; check(program_pop_accept && program_read == 8'h11, "first replacement POP sees old head");
        cycle(); program_pop = 0;
        check(!safe_flag && tx_count == 2, "accepted replacement effect invalidates SAFE");

        // Unsafe drain can consume queue bytes; pending flush cannot destroy them.
        commit = 1; policy = 3; program_pop = 1; #1;
        check(!capture && program_pop_accept && program_read == 8'h22, "unsafe commit permits drain effect");
        cycle(); commit = 0;
        check(drain && pending && tx_count == 1 && applied == 0, "flush waits through unsafe drain");
        host_push = 1; host_data = 8'h44; #1;
        check(program_read == 8'h33 && host_push_accept, "drain consumes and host supplies next byte");
        cycle(); host_push = 0; program_pop = 0; safe_request = 1; #1;
        check(capture && applied == 0, "new SAFE captures without early flush");
        cycle(); safe_request = 0;
        check(held && tx_count == 1 && rx_count == 1, "boundary capture still preserves queues");
        host_push = 1; host_data = 8'h55; cycle();
        check(tx_count == 2, "post-commit host byte is queued until flush");
        complete = 1; host_data = 8'h66; host_pop = 1; program_pop = 1; #1;
        check(release_event && applied == 3 && tx_retry && rx_retry, "flush edge returns explicit retries");
        check(!host_push_accept && !host_pop_accept && host_read == 0 && !program_pop_accept,
              "flush conflicts have no accepted queue operation or valid payload");
        cycle();
        check(tx_count == 0 && rx_count == 0 && !pending, "both queues flushed exactly at release");
        #1; check(host_push_accept && !tx_retry && !rx_retry && applied == 0, "retry can succeed next edge");
        cycle(); complete = 0; host_push = 0; host_pop = 0;
        check(tx_count == 1, "retry accepted once with no empty bypass");
        #1; check(program_pop_accept && program_read == 8'h66, "only retried byte reaches replacement");
        cycle(); program_pop = 0;

        reset_case(); seed_queues(); enable = 0; commit = 1; policy = 3; deadline = 2;
        cycle(); commit = 0; cycle(); #1;
        check(timeout_event && applied == 0, "timeout abort never flushes");
        cycle(); check(error && pending && tx_count == 2 && rx_count == 2, "timeout preserves data before registered abort");
        complete = 1; cycle();
        check(error && !pending && tx_count == 2 && rx_count == 2, "registered abort clears policy; late completion cannot flush");

        reset_case(); seed_queues(); declare_safe(); commit = 1; policy = 3;
        cycle(); commit = 0; complete = 1; failed = 1; #1;
        check(!release_event && applied == 0, "activation failure wins completion");
        cycle(); check(error && !pending && tx_count == 2 && rx_count == 2, "activation failure preserves data");
        $display("PASS guard_queues checks=%0d: safe POP veto, unsafe drain, preserve, flush retry, failures", checks);
        $finish;
    end
endmodule
