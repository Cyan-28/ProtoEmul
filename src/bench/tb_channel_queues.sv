`timescale 1ns/1ps
// GPT developer scoreboard. Claude owns independent verification acceptance.
module tb_channel_queues;
    parameter integer DEPTH = 4;
    localparam integer AW = (DEPTH <= 1) ? 1 : $clog2(DEPTH);
    reg clk = 0;
    always #5 clk = ~clk;
    reg reset_n = 0, commit = 0, success = 0, abort_update = 0;
    reg [1:0] flush_policy = 0;
    wire pending, consumed;
    wire [1:0] frozen, applied;
    reg host_push = 0, host_pop = 0, allow_program = 0, program_pop = 0, program_push = 0;
    reg [7:0] host_data = 0, program_data = 0;
    wire host_push_accept, host_push_retry, host_push_block;
    wire host_pop_accept, host_pop_retry, host_pop_block;
    wire program_pop_ready, program_push_ready, program_pop_accept, program_push_accept;
    wire [7:0] host_read, program_read;
    wire tx_empty, tx_full, rx_empty, rx_full;
    wire [AW:0] tx_count, rx_count;
    // Ordered lists, deliberately not the implementation's circular pointers.
    reg [7:0] expected_tx [0:DEPTH];
    reg [7:0] expected_rx [0:DEPTH];
    integer ntx = 0, nrx = 0, steps = 0;
    reg expected_pending = 0;
    reg [1:0] expected_policy = 0;
    integer policy, i, iteration, seed;
    reg [31:0] random_state;

    pe_channel_queues #(.DEPTH(DEPTH)) dut (.cancel_i(1'b0), 
        .clk_i(clk), .reset_n_i(reset_n), .commit_accept_i(commit), .commit_flush_i(flush_policy),
        .activation_success_i(success), .activation_abort_i(abort_update),
        .update_pending_o(pending), .frozen_flush_o(frozen),
        .activation_consumed_o(consumed), .flush_applied_o(applied),
        .host_tx_push_i(host_push), .host_tx_data_i(host_data), .host_tx_accept_o(host_push_accept),
        .host_tx_retry_flush_o(host_push_retry), .host_tx_would_block_o(host_push_block),
        .host_rx_pop_i(host_pop), .host_rx_data_o(host_read), .host_rx_accept_o(host_pop_accept),
        .host_rx_retry_flush_o(host_pop_retry), .host_rx_would_block_o(host_pop_block),
        .program_allow_i(allow_program), .program_tx_pop_i(program_pop),
        .program_tx_ready_o(program_pop_ready), .program_tx_accept_o(program_pop_accept),
        .program_tx_data_o(program_read), .program_rx_push_i(program_push),
        .program_rx_data_i(program_data), .program_rx_ready_o(program_push_ready),
        .program_rx_accept_o(program_push_accept), .tx_empty_o(tx_empty), .tx_full_o(tx_full),
        .rx_empty_o(rx_empty), .rx_full_o(rx_full), .tx_count_o(tx_count), .rx_count_o(rx_count)
    );
    task check(input condition, input string message);
        if (condition !== 1'b1) $fatal(1, "%s depth=%0d seed=%0d step=%0d", message, DEPTH, seed, steps);
    endtask
    task quiet;
        begin
            commit = 0; success = 0; abort_update = 0; host_push = 0; host_pop = 0;
            program_pop = 0; program_push = 0; allow_program = 0;
        end
    endtask
    task step;
        reg do_consume, do_tx_flush, do_rx_flush;
        reg tx_pop, tx_push, rx_pop, rx_push, tx_ready, rx_ready;
        integer j;
        begin
            #1;
            do_consume = reset_n && expected_pending && success && !abort_update;
            do_tx_flush = do_consume && expected_policy[0];
            do_rx_flush = do_consume && expected_policy[1];
            tx_ready = reset_n && !do_tx_flush && ntx != 0;
            tx_pop = tx_ready && program_pop && allow_program;
            tx_push = reset_n && !do_tx_flush && host_push && ((ntx < DEPTH) || tx_pop);
            rx_pop = reset_n && !do_rx_flush && host_pop && nrx != 0;
            rx_ready = reset_n && !do_rx_flush && ((nrx < DEPTH) || rx_pop);
            rx_push = rx_ready && program_push && allow_program;
            check(consumed === do_consume && applied === {do_rx_flush,do_tx_flush}, "activation/flush events");
            check(program_pop_ready === tx_ready && program_push_ready === rx_ready, "pre-arbiter readiness");
            check(program_pop_accept === tx_pop && program_push_accept === rx_push, "program grants");
            check(host_push_accept === tx_push && host_pop_accept === rx_pop, "host grants");
            check(host_push_retry === (reset_n && host_push && do_tx_flush), "TX RETRY_FLUSH");
            check(host_pop_retry === (reset_n && host_pop && do_rx_flush), "RX RETRY_FLUSH");
            check(host_push_block === (reset_n && host_push && !do_tx_flush && !tx_push), "TX would-block");
            check(host_pop_block === (reset_n && host_pop && !do_rx_flush && !rx_pop), "RX would-block");
            check(program_read === (tx_pop ? expected_tx[0] : 8'b0), "TX byte order/read validity");
            check(host_read === (rx_pop ? expected_rx[0] : 8'b0), "RX byte order/read validity");
            if (!reset_n) begin
                ntx = 0; nrx = 0; expected_pending = 0; expected_policy = 0;
            end else begin
                if (do_tx_flush) ntx = 0;
                else begin
                    if (tx_pop) begin
                        for (j = 0; j < ntx-1; j = j + 1) expected_tx[j] = expected_tx[j+1];
                        ntx = ntx-1;
                    end
                    if (tx_push) begin expected_tx[ntx] = host_data; ntx = ntx+1; end
                end
                if (do_rx_flush) nrx = 0;
                else begin
                    if (rx_pop) begin
                        for (j = 0; j < nrx-1; j = j + 1) expected_rx[j] = expected_rx[j+1];
                        nrx = nrx-1;
                    end
                    if (rx_push) begin expected_rx[nrx] = program_data; nrx = nrx+1; end
                end
                if (expected_pending) begin
                    if (abort_update || do_consume) begin expected_pending = 0; expected_policy = 0; end
                end else if (commit && !abort_update) begin expected_pending = 1; expected_policy = flush_policy; end
            end
            @(posedge clk); #1;
            check(tx_count == ntx && rx_count == nrx, "queue counts");
            check(tx_empty === (ntx == 0) && rx_empty === (nrx == 0), "empty status");
            check(tx_full === (ntx == DEPTH) && rx_full === (nrx == DEPTH), "full status");
            check(pending === expected_pending && frozen === expected_policy, "frozen update state");
            steps = steps+1;
            @(negedge clk); #1;
        end
    endtask
    task reset_case;
        begin quiet(); reset_n = 0; step(); reset_n = 1; end
    endtask
    task fill_both;
        begin
            allow_program = 1; host_push = 1; program_push = 1;
            for (integer a = 0; a < DEPTH; a = a+1) begin
                host_data = 8'h20+a; program_data = 8'ha0+a; step();
            end
            quiet();
        end
    endtask
    initial begin #10000000; $fatal(1, "queue smoke timeout"); end
    initial begin
        if (!$value$plusargs("seed=%d", seed)) seed = 1;
        random_state = seed;
        @(negedge clk); #1;
        for (policy = 0; policy < 4; policy = policy+1) begin
            reset_case(); fill_both();
            commit = 1; flush_policy = policy; step();
            // Repeated commit and policy changes cannot replace the frozen policy.
            flush_policy = ~policy; step(); commit = 0;
            // Drain may still consume TX and produce RX, including full exchanges.
            allow_program = 1; program_pop = 1; program_push = 1;
            host_push = 1; host_pop = 1; host_data = 8'h55; program_data = 8'haa;
            step(); quiet();
            check(tx_full && rx_full, "unsafe drain did not flush data");
            // Capture blocks program effects but ordinary host traffic is separate.
            program_pop = 1; program_push = 1; host_push = 1; host_pop = 1;
            success = 1; step();
            // A held success cannot reapply a flush. Retry reaches normal admission.
            host_data = 8'h77; step(); quiet();
            allow_program = 1; program_pop = 1; host_pop = 1;
            repeat (DEPTH+1) step(); quiet();
        end
        reset_case(); fill_both(); commit = 1; flush_policy = 3; step(); commit = 0;
        abort_update = 1; success = 1; step();
        check(tx_full && rx_full, "abort wins success and preserves queues");
        abort_update = 0; step();
        check(tx_full && rx_full, "late success after abort is ignored");
        quiet();
        // Reset, not activation initialization, clears queues and pending policy.
        commit = 1; flush_policy = 3; step();
        reset_n = 0; host_push = 1; host_pop = 1; program_push = 1; program_pop = 1;
        allow_program = 1; success = 1; step(); quiet(); reset_n = 1;
        // Empty simultaneous push/pop has no fall-through; the byte remains queued.
        host_push = 1; program_pop = 1; program_push = 1; host_pop = 1; allow_program = 1;
        step(); check(ntx == 1 && nrx == 1, "no empty bypass"); quiet();
        for (iteration = 0; iteration < 5000; iteration = iteration+1) begin
            random_state = {random_state[30:0], random_state[31]^random_state[21]^random_state[1]^random_state[0]};
            host_push = random_state[0]; host_pop = random_state[1];
            program_pop = random_state[2]; program_push = random_state[3];
            allow_program = random_state[4];
            commit = random_state[5] && random_state[6];
            flush_policy = random_state[8:7];
            success = random_state[9] && random_state[10];
            abort_update = random_state[11] && random_state[12];
            host_data = random_state[23:16]; program_data = random_state[31:24];
            step();
        end
        $display("PASS queues depth=%0d seed=%0d steps=%0d: ordering, arbitration, frozen flush, retry", DEPTH, seed, steps);
        $finish;
    end
endmodule
