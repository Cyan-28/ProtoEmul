`timescale 1ns/1ps
// Two channels, each with its own active and staging program bank.
// Promotion qualification (SAFE, complete image, CRC) is EXTERNAL to this benchmark.
module pe_program_store #(
    parameter integer DEPTH = 32,
    parameter integer USE_LATCHES = 1
) (
    input  wire        clk_i,
    input  wire        reset_n_i,
    input  wire        write_valid_i,
    input  wire        write_channel_i,
    input  wire [4:0]  write_addr_i,
    input  wire [15:0] write_data_i,
    output wire        write_accept_o,
    output wire        write_reject_o,
    output wire        write_pending_o,
    output wire        pending_channel_o,
    input  wire [1:0]  staging_locked_i,
    input  wire [1:0]  promote_i,
    output wire [1:0]  promote_accept_o,
    output wire [1:0]  active_bank_o,
    input  wire [4:0]  fetch_addr_0_i,
    input  wire [4:0]  fetch_addr_1_i,
    output wire [15:0] fetch_data_0_o,
    output wire [15:0] fetch_data_1_o
);
    reg [1:0] active_bank_q;
    reg write_pending_q;
    reg write_channel_q;
    reg write_bank_q;
    reg [4:0] write_addr_q;
    reg [15:0] write_data_q;

    // Combinational handshakes are sampled on the rising edge. A promotion request
    // excludes a new write to that channel, even when the request cannot proceed.
    assign write_accept_o = reset_n_i && write_valid_i &&
                            (write_addr_i < DEPTH) &&
                            !staging_locked_i[write_channel_i] &&
                            !promote_i[write_channel_i];
    assign write_reject_o = reset_n_i && write_valid_i && !write_accept_o;
    assign write_pending_o = write_pending_q;
    assign pending_channel_o = write_channel_q;
    assign active_bank_o = active_bank_q;

    genvar channel;
    generate
        for (channel = 0; channel < 2; channel = channel + 1) begin : g_channel
            wire [4:0] fetch_addr;
            wire [15:0] bank_0_data;
            wire [15:0] bank_1_data;
            wire pending_here;
            assign fetch_addr = (channel == 0) ? fetch_addr_0_i : fetch_addr_1_i;
            assign pending_here = write_pending_q && (write_channel_q == channel);
            assign promote_accept_o[channel] = reset_n_i && promote_i[channel] &&
                staging_locked_i[channel] && !pending_here;

            pe_program_bank #(.DEPTH(DEPTH), .USE_LATCHES(USE_LATCHES)) bank_0 (
                .clk_i(clk_i),
                .write_enable_i(reset_n_i && pending_here && !write_bank_q),
                .write_addr_i(write_addr_q), .write_data_i(write_data_q),
                .read_addr_i(fetch_addr), .read_data_o(bank_0_data),
                .read_addr_2_i(fetch_addr), .read_data_2_o()
            );
            pe_program_bank #(.DEPTH(DEPTH), .USE_LATCHES(USE_LATCHES)) bank_1 (
                .clk_i(clk_i),
                .write_enable_i(reset_n_i && pending_here && write_bank_q),
                .write_addr_i(write_addr_q), .write_data_i(write_data_q),
                .read_addr_i(fetch_addr), .read_data_o(bank_1_data),
                .read_addr_2_i(fetch_addr), .read_data_2_o()
            );
            if (channel == 0) begin : g_fetch_0
                assign fetch_data_0_o = !reset_n_i ? 16'b0 :
                    (active_bank_q[channel] ? bank_1_data : bank_0_data);
            end else begin : g_fetch_1
                assign fetch_data_1_o = !reset_n_i ? 16'b0 :
                    (active_bank_q[channel] ? bank_1_data : bank_0_data);
            end
        end
    endgenerate

    always @(posedge clk_i or negedge reset_n_i) begin
        if (!reset_n_i) begin
            active_bank_q <= 2'b00;
            write_pending_q <= 1'b0;
        end else begin
            active_bank_q <= active_bank_q ^ promote_accept_o;
            write_pending_q <= write_accept_o;
        end
    end

    // Intentionally unreset: asynchronous reset must close the latch write gate
    // without also changing its channel/bank/address/data through another path.
    // All payload fields are captured together before pending can enable a word.
    // Their values are irrelevant while write_pending_q is zero.
    always @(posedge clk_i) begin
        if (write_accept_o) begin
            write_channel_q <= write_channel_i;
            write_bank_q <= !active_bank_q[write_channel_i];
            write_addr_q <= write_addr_i;
            write_data_q <= write_data_i;
        end
    end

`ifndef SYNTHESIS
    initial begin
        if (DEPTH != 16 && DEPTH != 32) $fatal(1, "DEPTH must be 16 or 32");
        if (USE_LATCHES != 0 && USE_LATCHES != 1)
            $fatal(1, "USE_LATCHES must be 0 or 1");
    end
`endif
endmodule
