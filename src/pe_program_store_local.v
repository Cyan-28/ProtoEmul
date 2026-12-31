`timescale 1ns/1ps
// Integrated store with independent channel resets. The fixed area benchmark
// continues to use pe_program_store; charge this reset-control delta separately.
// Payload capture is shared, but its two one-hot validity bits reset locally.
module pe_program_store_local #(
    parameter integer DEPTH = 32,
    parameter integer USE_LATCHES = 1,
    parameter integer AW = (DEPTH > 32) ? 6 : 5,
    // Words past the program that the caller stores itself, written through the same one-word window.
    parameter integer EXTRA = 0,
    parameter integer WAW = (EXTRA == 0) ? AW : $clog2(DEPTH + EXTRA)
) (
    input wire clk_i, input wire reset_n_i,
    input wire [1:0] channel_reset_n_i,
    input wire write_valid_i, input wire write_channel_i,
    input wire [WAW-1:0] write_addr_i, input wire [15:0] write_data_i,
    output wire write_accept_o, output wire write_reject_o,
    output wire write_pending_o, output wire pending_channel_o,
    // The word being written, for the caller's own latches: which banks, {channel 1, channel 0} of each.
    output wire [1:0] window_0_o, output wire [1:0] window_1_o,
    output wire [WAW-1:0] window_addr_o, output wire [15:0] window_data_o,
    input wire [1:0] staging_locked_i, input wire [1:0] promote_i,
    output wire [1:0] promote_accept_o, output wire [1:0] active_bank_o,
    // Fetch from the inactive bank instead: the second half of a long program.
    // The caller keeps staging_locked_i set for as long as it does this.
    input wire [1:0] fetch_second_i,
    // Each channel's address comes twice, one copy per bank, to halve what each copy drives.
    // The two must be equal.
    input wire [AW-1:0] fetch_addr_0_i, input wire [AW-1:0] fetch_addr_1_i,
    input wire [AW-1:0] fetch_addr_0_bank_1_i, input wire [AW-1:0] fetch_addr_1_bank_1_i,
    output wire [15:0] fetch_data_0_o, output wire [15:0] fetch_data_1_o,
    // A second read of the running program, or with away_far_i of its other half.
    // Not forced to zero in reset, unlike the first, because this is the slower path.
    input wire [AW-1:0] away_addr_0_i, input wire [AW-1:0] away_addr_1_i,
    input wire [1:0] away_far_i,
    output wire [15:0] away_data_0_o, output wire [15:0] away_data_1_o
);
    wire [1:0] channel_live = {2{reset_n_i}} & channel_reset_n_i;
    reg [1:0] active_bank_q, pending_q;
    // Never reset payload/selectors: reset only closes the affected latch gate.
    reg write_channel_q, write_bank_q;
    reg [WAW-1:0] write_addr_q;
    reg [15:0] write_data_q;

    // One word at a time: the payload must not change on the edge that closes the latches,
    // so a write is refused while the last one is still settling. src/project.sdc relies on
    // this, and formal/latch_window.sby proves it. The host link is far too slow to notice.
    assign write_accept_o = channel_live[write_channel_i] && write_valid_i && !write_pending_o &&
        (write_addr_i < DEPTH + EXTRA) && !staging_locked_i[write_channel_i] &&
        !promote_i[write_channel_i];
    // No response during global reset; locally reset targets explicitly reject.
    assign write_reject_o = reset_n_i && write_valid_i && !write_accept_o;
    assign write_pending_o = |pending_q;
    assign pending_channel_o = write_channel_q;
    assign active_bank_o = active_bank_q;
    assign window_0_o = pending_q & {2{!write_bank_q}};
    assign window_1_o = pending_q & {2{write_bank_q}};
    assign window_addr_o = write_addr_q;
    assign window_data_o = write_data_q;
    // A bank compares AW bits, so an extra word needs telling apart only if its address is longer.
    wire in_program = (WAW == AW) || write_addr_q < DEPTH;

    genvar channel;
    generate for (channel=0; channel<2; channel=channel+1) begin : g_channel
        wire local_reset_n = channel_live[channel];
        wire [AW-1:0] fetch_addr = (channel==0) ? fetch_addr_0_i : fetch_addr_1_i;
        wire [AW-1:0] fetch_addr_bank_1 = (channel==0) ? fetch_addr_0_bank_1_i : fetch_addr_1_bank_1_i;
        wire [AW-1:0] away_addr = (channel==0) ? away_addr_0_i : away_addr_1_i;
        wire [15:0] data_0, data_1, away_0, away_1;
        wire fetch_bank = active_bank_q[channel] ^ fetch_second_i[channel];
        wire away_bank = fetch_bank ^ away_far_i[channel];
        // Reset is not repeated here: it holds the register that this drives, and the activation
        // control that asks.
        assign promote_accept_o[channel] = promote_i[channel] && staging_locked_i[channel] && !pending_q[channel];

        always @(posedge clk_i or negedge local_reset_n) begin
            if (!local_reset_n) begin
                active_bank_q[channel] <= 0;
                pending_q[channel] <= 0;
            end else begin
                active_bank_q[channel] <= active_bank_q[channel] ^ promote_accept_o[channel];
                pending_q[channel] <= write_accept_o && (write_channel_i == channel);
            end
        end
        // Reset clears pending_q at once, which closes the latches. Gating them with the
        // reset itself as well would put a chip-wide signal in a half-clock path.
        pe_program_bank #(.DEPTH(DEPTH), .USE_LATCHES(USE_LATCHES)) bank_0 (
            .clk_i(clk_i), .write_enable_i(window_0_o[channel] && in_program),
            .write_addr_i(write_addr_q[AW-1:0]), .write_data_i(write_data_q),
            .read_addr_i(fetch_addr), .read_data_o(data_0),
            .read_addr_2_i(away_addr), .read_data_2_o(away_0)
        );
        pe_program_bank #(.DEPTH(DEPTH), .USE_LATCHES(USE_LATCHES)) bank_1 (
            .clk_i(clk_i), .write_enable_i(window_1_o[channel] && in_program),
            .write_addr_i(write_addr_q[AW-1:0]), .write_data_i(write_data_q),
            .read_addr_i(fetch_addr_bank_1), .read_data_o(data_1),
            .read_addr_2_i(away_addr), .read_data_2_o(away_1)
        );
        if (channel==0) begin : g_fetch_0
            assign fetch_data_0_o = !local_reset_n ? 16'b0 : (fetch_bank ? data_1 : data_0);
            assign away_data_0_o = away_bank ? away_1 : away_0;
        end else begin : g_fetch_1
            assign fetch_data_1_o = !local_reset_n ? 16'b0 : (fetch_bank ? data_1 : data_0);
            assign away_data_1_o = away_bank ? away_1 : away_0;
        end
    end endgenerate

    always @(posedge clk_i) if (write_accept_o) begin
        write_channel_q <= write_channel_i;
        write_bank_q <= !active_bank_q[write_channel_i];
        write_addr_q <= write_addr_i;
        write_data_q <= write_data_i;
    end
`ifndef SYNTHESIS
    initial begin
        if (DEPTH != 16 && DEPTH != 32 && DEPTH != 48 && DEPTH!=58 && DEPTH != 64) $fatal(1, "DEPTH must be 16, 32, 48 or 64");
        if (USE_LATCHES != 0 && USE_LATCHES != 1) $fatal(1, "USE_LATCHES must be 0 or 1");
    end
`endif
endmodule
