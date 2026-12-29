`timescale 1ns/1ps
// Independent acceptance tests for pe_program_store, written from the contract in
// docs/development-notes/gpt-benchmark-handoff.md sections 1-2. The lead testbench is not reused.
// Covers the four cases named in that handoff, item 1 of the next-handoff list.
module tb_claude_storage;
    parameter integer DEPTH = 32;
    parameter integer USE_LATCHES = 1;

    reg clk = 1'b0;
    reg reset_n = 1'b0;
    reg write_valid = 1'b0, write_channel = 1'b0;
    reg [4:0] write_addr = 5'd0;
    reg [15:0] write_data = 16'd0;
    reg [1:0] staging_locked = 2'b00, promote = 2'b00;
    reg [4:0] fetch_addr_0 = 5'd0, fetch_addr_1 = 5'd0;

    wire write_accept, write_reject, write_pending, pending_channel;
    wire [1:0] promote_accept, active_bank;
    wire [15:0] fetch_data_0, fetch_data_1;

    integer errors = 0;
    reg [1:0] bank_before;
    reg d_target_bank;

    pe_program_store #(.DEPTH(DEPTH), .USE_LATCHES(USE_LATCHES)) dut (
        .clk_i(clk), .reset_n_i(reset_n),
        .write_valid_i(write_valid), .write_channel_i(write_channel),
        .write_addr_i(write_addr), .write_data_i(write_data),
        .write_accept_o(write_accept), .write_reject_o(write_reject),
        .write_pending_o(write_pending), .pending_channel_o(pending_channel),
        .staging_locked_i(staging_locked), .promote_i(promote),
        .promote_accept_o(promote_accept), .active_bank_o(active_bank),
        .fetch_addr_0_i(fetch_addr_0), .fetch_addr_1_i(fetch_addr_1),
        .fetch_data_0_o(fetch_data_0), .fetch_data_1_o(fetch_data_1)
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

    task do_write(input ch, input [4:0] a, input [15:0] d);
        begin
            @(negedge clk);
            write_valid = 1'b1; write_channel = ch; write_addr = a; write_data = d;
            @(posedge clk); #1;
            @(negedge clk);
            write_valid = 1'b0;
        end
    endtask

    task do_promote(input integer ch);
        begin
            @(negedge clk);
            staging_locked[ch] = 1'b1; promote[ch] = 1'b1;
            @(posedge clk); #1;
            @(negedge clk);
            promote[ch] = 1'b0; staging_locked[ch] = 1'b0;
        end
    endtask

    initial begin
        repeat (3) @(negedge clk);
        reset_n = 1'b1;
        @(negedge clk);

        // Case A: a lock raised after acceptance must not cancel the write.
        @(negedge clk);
        write_valid = 1'b1; write_channel = 1'b0; write_addr = 5'd3; write_data = 16'hBEEF;
        @(posedge clk); #1;
        check(write_accept === 1'b1, "A: write accepted while unlocked");
        @(negedge clk);
        write_valid = 1'b0;
        staging_locked[0] = 1'b1;
        check(write_pending === 1'b1, "A: write pending after acceptance");
        @(posedge clk); #1;
        @(negedge clk);
        check(write_pending === 1'b0, "A: pending clears at k+1");
        @(negedge clk);
        promote[0] = 1'b1;
        @(posedge clk); #1;
        check(promote_accept[0] === 1'b1, "A: promotion accepted once pending is clear");
        @(negedge clk);
        promote[0] = 1'b0; staging_locked[0] = 1'b0;
        fetch_addr_0 = 5'd3;
        #1;
        check(fetch_data_0 === 16'hBEEF, "A: write landed despite lock rising after accept");

        // Case B: same-channel promotion is blocked while a write is pending.
        // do_write returns in the low phase after the accept edge, where pending is set.
        do_write(1'b0, 5'd4, 16'h1234);
        check(write_pending === 1'b1 && pending_channel === 1'b0, "B: pending on ch0");
        bank_before = active_bank;
        staging_locked[0] = 1'b1; promote[0] = 1'b1;
        // The pointer update at an edge uses the pre-edge handshake, so observe the
        // pointer rather than sampling the combinational accept after the edge.
        @(posedge clk); #1;
        check(active_bank === bank_before, "B: pointer unchanged at k+1, promotion blocked");
        @(posedge clk); #1;
        check(active_bank === (bank_before ^ 2'b01), "B: pointer flips at k+2");
        @(negedge clk);
        promote[0] = 1'b0; staging_locked[0] = 1'b0;

        // Case C: the other channel is serviced while ch0 has a write in flight.
        @(negedge clk);
        write_valid = 1'b1; write_channel = 1'b0; write_addr = 5'd5; write_data = 16'hCAFE;
        @(posedge clk); #1;
        @(negedge clk);
        check(write_pending === 1'b1 && pending_channel === 1'b0, "C: ch0 write in flight");
        write_valid = 1'b1; write_channel = 1'b1; write_addr = 5'd6; write_data = 16'hD00D;
        staging_locked[1] = 1'b1; promote[1] = 1'b1;
        @(posedge clk); #1;
        check(write_accept === 1'b0, "C: ch1 write excluded by its own promote request");
        check(promote_accept[1] === 1'b1, "C: ch1 promotes while ch0 write is in flight");
        @(negedge clk);
        write_valid = 1'b0; promote[1] = 1'b0; staging_locked[1] = 1'b0;
        @(negedge clk);
        staging_locked[0] = 1'b1; promote[0] = 1'b1;
        @(posedge clk); #1;
        @(negedge clk);
        promote[0] = 1'b0; staging_locked[0] = 1'b0;
        fetch_addr_0 = 5'd5; #1;
        check(fetch_data_0 === 16'hCAFE, "C: ch0 write completed despite ch1 activity");

        // Case D: reset asserted while a write is in flight.
        do_write(1'b0, 5'd7, 16'hAAAA); do_promote(0);
        do_write(1'b0, 5'd7, 16'hBBBB); do_promote(0);
        fetch_addr_0 = 5'd7; #1;
        check(fetch_data_0 === 16'hBBBB, "D: seed value readable before reset");

        @(negedge clk);
        d_target_bank = ~active_bank[0];   // writes always target the inactive bank
        write_valid = 1'b1; write_channel = 1'b0; write_addr = 5'd7; write_data = 16'hCCCC;
        @(posedge clk); #1;
        check(write_accept === 1'b1, "D: write accepted before reset");
        @(negedge clk);
        write_valid = 1'b0;
        #2 reset_n = 1'b0;
        #1;
        check(write_pending === 1'b0, "D: reset clears pending");
        check(fetch_data_0 === 16'h0000, "D: fetch forced to zero during reset");
        @(negedge clk);
        reset_n = 1'b1;
        @(negedge clk);
        check(active_bank === 2'b00, "D: reset clears active pointers");
        fetch_addr_0 = 5'd7; #1;
        $display("NOTE D: post-reset bank0 word7 = 0x%04h (target bank was %0d)",
                 fetch_data_0, d_target_bank);
        // The abort window is storage-technology dependent. A latch commits during the
        // low phase, so a mid-low-phase reset is too late to abort it. A flip-flop
        // commits at edge k+1, so the same reset does abort it.
        if (USE_LATCHES != 0)
            check(fetch_data_0 === 16'hCCCC,
                  "D: latch write commits in the low phase, reset does not abort it");
        else
            check(fetch_data_0 === 16'hAAAA,
                  "D: flip-flop write is aborted by reset before edge k+1");

        if (errors == 0)
            $display("PASS claude-storage depth=%0d latches=%0d: lock-after-accept, promote race, cross-channel, reset-in-flight", DEPTH, USE_LATCHES);
        else
            $display("FAIL claude-storage depth=%0d latches=%0d: %0d error(s)", DEPTH, USE_LATCHES, errors);
        $finish;
    end
endmodule
