`timescale 1ns/1ps
// Supports the two timing exceptions in src/project.sdc.
//
// A program latch opens halfway through the clock after its write is accepted.
// The exception says that the word cannot reach the instruction fetch of that clock
// or the next one. That holds if the bank just written is not the active bank in either.
module latch_window_fv (
    input wire clk
);
    (* anyseq *) wire reset_n;
    (* anyseq *) wire [1:0] channel_reset_n, staging_locked, promote;
    (* anyseq *) wire write_valid, write_channel;
    (* anyseq *) wire [5:0] write_addr, fetch_0, fetch_1;
    (* anyseq *) wire [15:0] write_data;
    wire accept, pending;
    wire [1:0] active_bank;
    pe_program_store_local #(.DEPTH(64), .USE_LATCHES(0), .EXTRA(4)) dut (.fetch_second_i(2'b0), 
        .clk_i(clk), .reset_n_i(reset_n), .channel_reset_n_i(channel_reset_n),
        .write_valid_i(write_valid), .write_channel_i(write_channel),
        .write_addr_i(write_addr), .write_data_i(write_data),
        .write_accept_o(accept), .write_reject_o(), .write_pending_o(pending), .pending_channel_o(),
        .staging_locked_i(staging_locked), .promote_i(promote), .promote_accept_o(),
        .active_bank_o(active_bank), .fetch_addr_0_i(fetch_0), .fetch_addr_0_bank_1_i(fetch_0), .fetch_addr_1_i(fetch_1), .fetch_addr_1_bank_1_i(fetch_1),
        .away_addr_0_i(fetch_0), .away_addr_1_i(fetch_1), .away_far_i(2'b0), .away_data_0_o(), .away_data_1_o(),
        .fetch_data_0_o(), .fetch_data_1_o()
    );
    reg started = 0;
    always @(posedge clk) started <= 1;
    always @* if (!started) assume (!reset_n);

    // age 1: the clock in which the latch is open. age 2: the clock after it.
    reg [1:0] age = 0;
    reg channel, bank;
    always @(posedge clk) begin
        if (accept) begin
            age <= 1; channel <= write_channel; bank <= !active_bank[write_channel];
        end else if (age != 0) age <= (age == 2) ? 0 : 2;
    end
    // A reset channel is not executing and fetches zero, so it is excluded.
    reg undisturbed = 0;
    always @(posedge clk) undisturbed <= accept ? 1'b1 :
        (undisturbed && reset_n && channel_reset_n[channel]);
    wire live = undisturbed && reset_n && channel_reset_n[channel];
    always @(posedge clk) if (started && live && age != 0)
        assert (active_bank[channel] != bank);
    // Second exception: the payload registers load only on accept, so if no write is accepted
    // while one is pending, they are still on the edge that closes the latches.
    always @(posedge clk) if (started) begin
        assert (!(accept && pending));
        cover (pending && write_valid && reset_n && !accept && !staging_locked[write_channel]);
    end
    // The bank can become active in the clock after that, so the window is not vacuous.
    reg was_two = 0;
    always @(posedge clk) was_two <= live && age == 2 && !accept;
    always @(posedge clk) if (started) cover (was_two && live && active_bank[channel] == bank);
endmodule
