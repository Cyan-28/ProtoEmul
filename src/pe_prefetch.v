`timescale 1ns/1ps
// Holds the instruction being run, and has the next one ready when it retires.
//
// Reading a program word and acting on it used to share one clock, which was the slowest path
// on the chip. Here the two words that could come next are read while the present instruction
// runs: the following word, and the one word this instruction could go to instead. Only the
// choice between them waits for the instruction to finish. Every instruction still takes the
// same number of clocks. formal/prefetch.sby proves that instruction_o is always the word at
// the program counter.
module pe_prefetch #(
    parameter integer AW = 6, PROGRAM_WORDS = 58, EXTENDED = 1
) (
    input wire clk_i, input wire reset_n_i,
    input wire initialize_i,          // start again at word 0. The clock after it reads that word,
                                      // so nothing may retire then: activation checks the image.
    input wire retire_i,              // the present instruction finishes in this clock
    input wire away_i,                // and goes to its other word: a jump taken, or a skip
    input wire [AW-1:0] return_i,     // where RET goes, and whether that is in the other half;
    input wire return_far_i,          // both steady from the clock after the CALL
    output wire [15:0] instruction_o,
    output wire [16:0] kind_o,        // pe_decode of instruction_o, from a register
    // The following word. Each program bank has its own copy of the address, to halve the load.
    output wire [AW-1:0] ahead_o, output wire [AW-1:0] ahead_bank_1_o,
    input wire [15:0] ahead_data_i,
    // The other word, and whether it is in the other half of a long program.
    output wire [AW-1:0] away_o, output wire away_far_o,
    input wire [15:0] away_data_i
);
    reg [15:0] instruction_q;
    reg [16:0] kind_q;
    // Both words are sorted before the choice between them, which is known last.
    wire [16:0] ahead_kind, away_kind;
    pe_decode #(.PROGRAM_WORDS(PROGRAM_WORDS), .EXTENDED(EXTENDED)) ahead_decode (.word_i(ahead_data_i), .kind_o(ahead_kind));
    pe_decode #(.PROGRAM_WORDS(PROGRAM_WORDS), .EXTENDED(EXTENDED)) away_decode (.word_i(away_data_i), .kind_o(away_kind));
    reg [AW-1:0] ahead_q, ahead_1_n_q; // the second is inverted, or synthesis would merge them
    reg start_q;                       // word 0 is being read
    // Only skips have a clear top bit among the instructions that can go elsewhere. The rest
    // name their target, and JBIT alone keeps its sixth target bit in bit 11. For any other
    // instruction the address does not matter, because its other word is never used.
    wire jbit = instruction_q[14] && !instruction_q[13];
    wire [5:0] target = {jbit ? instruction_q[11] : instruction_q[5], instruction_q[4:0]};
    wire [AW-1:0] after_next = ahead_q + 1'b1;
    // RET, told apart from the other jumps; then FJMP and FCALL.
    wire returns = instruction_q[13] && instruction_q[11] && instruction_q[10] && instruction_q[9];
    assign away_o = !instruction_q[15] ? after_next : returns ? return_i : target[AW-1:0];
    assign away_far_o = instruction_q[15] && instruction_q[13] && instruction_q[11] && instruction_q[9] &&
        (!instruction_q[10] || return_far_i);
    assign instruction_o = instruction_q;
    assign kind_o = kind_q;
    assign ahead_o = ahead_q;
    assign ahead_bank_1_o = ~ahead_1_n_q;

    wire [AW-1:0] after_away = away_o + 1'b1;
    wire [AW-1:0] ahead_next = (retire_i && away_i) ? after_away : after_next;
    always @(posedge clk_i or negedge reset_n_i) begin
        if (!reset_n_i) begin
            instruction_q <= 0; kind_q <= 0; start_q <= 0; ahead_q <= 0; ahead_1_n_q <= {AW{1'b1}};
        end else if (initialize_i) begin
            start_q <= 1; ahead_q <= 0; ahead_1_n_q <= {AW{1'b1}};
        end else if (start_q || retire_i) begin
            start_q <= 0;
            instruction_q <= (retire_i && away_i) ? away_data_i : ahead_data_i;
            kind_q <= (retire_i && away_i) ? away_kind : ahead_kind;
            ahead_q <= ahead_next; ahead_1_n_q <= ~ahead_next;
        end
    end
endmodule
