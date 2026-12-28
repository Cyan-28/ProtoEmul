`timescale 1ns/1ps
// Bit recovery for Manchester code: every bit has an edge in its middle, and the level
// after that edge is the bit.
//
// The wire is sampled on both clock edges, because an edge can move by a large part of
// the short half-bit. A phase counter follows the edges: it is set by the first few, which
// a preamble of alternating bits puts in the middle of each bit, and then only nudged by
// an eighth of each error, so that one badly timed edge cannot move it far. The preamble has
// no other edges, so up to there even an error of more than a quarter bit is taken as it is.
// Later edges may also be bit boundaries, and the nudge becomes a sixteenth.
//
// Positions are fractions of a bit, 4096 to a bit: the bit starts at 3072, its middle edge
// is at 1024 and it is read at 2048. Needs at least two clocks a bit, and four or more to
// tolerate real edge jitter.
module pe_manchester_rx (
    input wire clk_i, input wire reset_n_i, input wire enable_i,
    input wire first_i, input wire second_i,  // two samples half a clock apart, oldest first
    input wire [10:0] step_i,                 // bits per clock, in 4096ths
    output reg valid_o, output reg value_o,   // one recovered bit
    output reg lost_o                         // a whole bit passed with no edge: the signal ended
);
    reg last_q, first_q, second_q, early_q, late_q;
    reg [11:0] phase_q;
    reg taken_q, moved_q;
    reg [4:0] lock_q;                         // edges seen, up to TRACK
    reg [1:0] fix_q;                          // 1: nudge, 2: set the phase
    reg signed [8:0] nudge_q;
    reg late_set_q;
    wire edge_seen = early_q || late_q;
    wire [10:0] half = {1'b0, step_i[10:1]};      // one sample
    wire [10:0] quarter = {2'b0, step_i[10:2]};   // half a sample
    // Where the counter stands at the second sample, after the previous edge's correction.
    wire signed [11:0] nudge = {{3{nudge_q[8]}}, nudge_q};
    wire [11:0] base = (fix_q == 2) ? 12'd1024 + {1'b0, quarter} + (late_set_q ? 12'd0 : {1'b0, half}) :
                       (fix_q == 1) ? phase_q - nudge : phase_q;
    wire [12:0] next = {1'b0, base} + {2'b0, step_i};
    wire [11:0] threshold = 12'd2048 - {1'b0, quarter};
    // The edge lies on average half a sample before the sample that showed it.
    wire [11:0] edge_at = next[11:0] - {1'b0, quarter} - (late_q ? 12'd0 : {1'b0, half});
    wire [11:0] offset = edge_at - 12'd1024;      // the low 11 bits ignore which edge it was
    localparam [4:0] SET = 5'd6, TRACK = 5'd22;   // well inside the 62 edges of an Ethernet preamble
    wire waiting = !taken_q || next[12];
    wire at_first = waiting && !next[12] && next[11:0] >= threshold + {1'b0, half};
    wire at_second = waiting && next[11:0] >= threshold;
    wire read = at_first || at_second;
    // Whether the edge in this clock came before the bit was read, or belongs to the next one.
    wire moved_before = moved_q || early_q || (late_q && !at_first);
    always @(posedge clk_i or negedge reset_n_i) begin
        if (!reset_n_i) begin
            last_q <= 0; first_q <= 0; second_q <= 0; early_q <= 0; late_q <= 0; phase_q <= 0;
            taken_q <= 1; moved_q <= 0; lock_q <= 0; fix_q <= 0; nudge_q <= 0; late_set_q <= 0;
            valid_o <= 0; value_o <= 0; lost_o <= 0;
        end else begin
            valid_o <= 0; lost_o <= 0; fix_q <= 0;
            last_q <= second_i; first_q <= first_i; second_q <= second_i;
            // Two edges inside one clock are a spike, not a signal.
            early_q <= first_i != last_q && second_i == first_i;
            late_q <= second_i != first_i && first_i == last_q;
            if (!enable_i) begin
                taken_q <= 1; moved_q <= 0; lock_q <= 0; phase_q <= 0;
            end else begin
                phase_q <= next[11:0];
                if (next[12]) taken_q <= 0;
                if (edge_seen) begin
                    moved_q <= 1; late_set_q <= late_q;
                    nudge_q <= (lock_q == TRACK) ? {{2{offset[10]}}, offset[10:4]} : offset[11:3];
                    fix_q <= (lock_q < SET) ? 2'd2 : 2'd1;
                    if (lock_q < SET) taken_q <= 0;
                    if (lock_q != TRACK) lock_q <= lock_q + 1'b1;
                end
                if (read) begin
                    taken_q <= 1; moved_q <= late_q && at_first;
                    if (moved_before) begin
                        valid_o <= 1; value_o <= at_first ? first_q : second_q;
                    end else begin
                        lost_o <= 1; lock_q <= 0;
                    end
                end
            end
        end
    end
endmodule
