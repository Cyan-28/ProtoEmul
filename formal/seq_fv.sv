`timescale 1ns/1ps
// Formal harness for pe_seq_proto: instruction legality, retirement rules and
// PC containment. This answers the sequencer-model handoff ask that Claude
// "independently check instruction legality and retirement rules".
//
// WHERE THE INDEPENDENT REFERENCE COMES FROM
// ------------------------------------------
// There is no numeric ISA table in the first architecture document (since rewritten); section 8 calls the
// encoding provisional and "gated design work". So the only artifact that
// states the encoding independently of pe_seq_proto is the ASSEMBLER,
// tools/assembler/proto_asm.py. The legality predicate below is derived from
// the assembler's EMISSION RULES -- which words it can produce and the operand
// limits it enforces -- and NOT transcribed from the RTL case statement.
//
// That makes this a differential check between the tool that produces programs
// and the hardware that runs them. A disagreement is a real defect whichever
// side is wrong. Agreement does not validate the ISA itself: both artifacts
// could encode the same misunderstanding, and this harness cannot see that.
//
// Derivation, rule by rule, from proto_asm.py:
//   ODBIT pin,bit = 0x0800|bit<<2|pin, bit limit 31 and pin limit 3
//                              -> opcode 0 also legal when [11:7]==5'b10000
//   simple{NOP,SAFE,POP,WAIT,PUSH} emit EXACT words 0x0000/0x2000/0x3000/
//     0x8000/0xC000            -> opcodes 0,2,3,8,c legal only with [11:0]==0
//   PIN  = 0x1000|mask<<8|data<<4|oe, each operand 4 bits, filling [11:0]
//                              -> opcode 1 legal for all 12 low bits
//   MOVI/ORI take imm limit 4095, filling [11:0]
//                              -> opcodes 4,5 legal for all 12 low bits
//   SHL/SHR take limit 31      -> opcodes 6,e legal iff [11:5]==0
//   RXFER takes limit 63       -> opcode a legal iff [11:6]==0
//   Opcode 7 has TWO forms, so its predicate is the union of both:
//     XFER  = 0x7000|count, count limit 63       -> bit 6 clear, [5:0] free
//     PXFER = 0x7040|count, count limit 62 and
//             REJECTED when odd                  -> bit 6 set, bit 0 clear
//     union -> legal iff [11:7]==0 and NOT (bit6 AND bit0)
//   PXFER is the paired/half-cycle transfer the SPI program uses. It is
//   implemented in the assembler and the RTL and, at the time of writing, is
//   documented in neither -- see the reporting note below.
//   JMP  = 0x9000|target, target<depth, no other bits set
//                              -> opcode 9 legal iff [11:6]==0 and [5:0]<depth
//   JBIT = 0xD000|bit<<6|level<<5|target, with target bit 5 in [11]
//                              -> opcode d legal iff {[11],[4:0]}<depth
//   SAMPLESHIFT pin = 0xB110|pin -> opcode b also legal when [15:2]==14'h2c44,
//                              i.e. b110..b113. Documented in the proto handoff
//                              encoding table as: shift accumulator left one,
//                              append the synchronized level, discard old bit 31.
//   SAMPLE pin = 0xB108|pin, pin limit 3 -> opcode b also legal when
//                              [15:2]==14'h2c42, i.e. b108..b10b. UNDOCUMENTED in
//                              any handoff at the time of writing; derived from
//                              the assembler alone.
//   READRX  = exact 0xB000
//   WAITPIN = 0xB100|level<<2|pin   -> [11:8]==1 and [7:3]==0
//   QUALIFY = 0xB400|periods<<3|level<<2|pin, periods 1..127 and rejected at 0
//                                   -> [15:10]==6'b101101 and [9:3]!=0
//   PUSH = 0xC000 and TRYPUSH = 0xC001, so opcode c is legal iff [11:1]==0.
//     TRYPUSH is the streaming variant: it retires whether or not the RX FIFO
//     accepts, and flags the discard. So "no retirement without a grant" is NOT
//     universal on this ISA -- it holds for PUSH and every other accepting
//     opcode, and TRYPUSH is specified to retire on refusal. That asymmetry is
//     stated as its own property group below rather than smoothed over.
//
// REVISION SENSITIVITY. This predicate is pinned to a revision of the assembler.
// It went stale once already: pe_seq_proto.v and proto_asm.py both gained
// TRYPUSH mid-session, the predicate still called 0xC001 illegal, and the
// differential failed. That was the harness working, but the finding was "the
// predicate is out of date", not "the design is wrong". flow/seq_formal.sh now
// records the digest of both the RTL and the assembler with every verdict.
//
// UNDOCUMENTED AT THE TIME OF WRITING: the encoding table in
// docs/development-notes/gpt-programmable-rx-handoff.md lists 0xC000 PUSH and no 0xC001. The RTL
// and the assembler agree that 0xC001 exists; the prose table lags them. The
// predicate follows the two implementations, and the gap is reported.
//   SETLOOP N = 0xF100|N with N limited to 1..255, so the assembler can never
//     emit 0xF100 itself -> opcode f legal when [11:8]==1 and [7:0]!=0
//   LOOP target = 0xF200|target, target bounded to the bank
//                                -> opcode f legal when [11:5]==7'h10 and
//                                   [5:0] < PROGRAM_WORDS
//     Both come from docs/development-notes/gpt-sequencer-loop-handoff.md, whose table states the
//     ranges f101..f1ff and f200..f21f and says every other fxxx word stays
//     illegal, f000 and f100 included.
//   TRAP = 0xF000 is emitted, and is also the PADDING the assembler writes into
//     every unused word of the bank. It is deliberately NOT legal: reaching
//     padding must trap. It is the one word the assembler emits that this
//     predicate classifies illegal, and that asymmetry is intentional.
//
// Open-source constraints: no concurrent SVA, so every property is an immediate
// assertion in a clocked block with $past guarded by f_past_valid. No
// hierarchical references: everything observed is a port. Legality is not a
// port, so it is observed through its specified consequence, the fault output.
module seq_fv #(
    parameter integer PROGRAM_WORDS = 16,
    parameter integer AW = (PROGRAM_WORDS > 32) ? 6 : 5
) (
    input wire clk,
    input wire reset_n
);
    // ---------------- free inputs ----------------
    (* anyseq *) wire        initialize;
    (* anyseq *) wire        active_valid;
    (* anyseq *) wire        enable;
    (* anyseq *) wire        execution_allowed;
    (* anyseq *) wire [15:0] instruction;
    (* anyseq *) wire        safe_accept, pop_accept, pin_accept, launch_accept;
    (* anyseq *) wire        push_accept, input_ready;
    (* anyseq *) wire [7:0]  pop_data;
    (* anyseq *) wire        runtime_active;
    (* anyseq *) wire [3:0]  input_levels;
    (* anyseq *) wire [31:0] receive_data;
    (* anyseq *) wire [15:0] period;

    wire [AW-1:0] address;
    wire away;
    wire        safe_off, pop_off, pin_off, launch_off, push_off;
    wire        receive_only;
    wire        paired;
    wire [3:0]  pin_mask, pin_data, pin_oe;
    wire [5:0]  transfer_count;
    wire [31:0] accumulator;
    wire        retire, fault;
    wire [5:0]  pc;
    wire        push_drop, push_overflow;

    pe_seq_proto #(.PROGRAM_WORDS(PROGRAM_WORDS)) dut (
        .clk_i(clk), .reset_n_i(reset_n),
        .initialize_i(initialize), .active_valid_i(active_valid),
        .enable_i(enable), .execution_allowed_i(execution_allowed),
        .instruction_i(instruction),
        .address_o(address), .away_o(away),
        .safe_o(safe_off), .pop_o(pop_off), .pin_o(pin_off),
        .launch_o(launch_off), .push_o(push_off),
        .receive_only_o(receive_only), .paired_o(paired),
        .pin_mask_o(pin_mask), .pin_data_o(pin_data), .pin_oe_o(pin_oe),
        .transfer_count_o(transfer_count),
        .accumulator_o(accumulator),
        .safe_accept_i(safe_accept), .pop_accept_i(pop_accept),
        .pin_accept_i(pin_accept), .launch_accept_i(launch_accept),
        .pop_data_i(pop_data), .runtime_active_i(runtime_active),
        .push_accept_i(push_accept), .input_ready_i(input_ready),
        .input_levels_i(input_levels), .receive_data_i(receive_data),
        .period_i(period),
        .retire_o(retire), .fault_o(fault), .pc_o(pc),
        .push_drop_o(push_drop), .push_overflow_o(push_overflow)
    );

    // ---------------- loop counter mirror ----------------
    // The bounded-loop counter is INTERNAL, and open-source Yosys turns a
    // hierarchical reference into a silently undriven wire, so it cannot be read
    // directly. It is however an exact function of port-visible events: reset,
    // initialize, and retired opcode-f instructions. The mirror below is written
    // from the DOCUMENTED contract in the loop handoff --
    //   SETLOOP sets the counter to N; LOOP decrements it if nonzero and branches
    //   iff the OLD count was greater than one; zero falls through and never wraps
    // -- not transcribed from the RTL. A disagreement between the documentation
    // and the implementation therefore shows up as a failed branch property.
    //
    // The mirror is exact from reset, so mirror-dependent properties are sound
    // BOUNDED. They are not sound for k-induction, which may start in a state
    // where the mirror and the real counter disagree, so they are guarded to the
    // bounded task only.
    reg [7:0] m_loop = 8'd0;
    wire is_setloop = (instruction[15:8] == 8'hf1);
    // ODBIT occupies 0800..087f, i.e. opcode 0 with bit 11 set and bits 10:7 clear.
    wire is_odbit   = (instruction[15:7] == 9'h010);
    wire is_sample  = (instruction[15:2] == 14'h2c42);
    wire is_sshift  = (instruction[15:2] == 14'h2c44);
    wire is_loop    = (instruction[15:6] == 10'h3c8);
    always @(posedge clk or negedge reset_n)
        if (!reset_n)                 m_loop <= 8'd0;
        else if (initialize)          m_loop <= 8'd0;
        else if (retire && opc == 4'hf) begin
            if (instruction[8])       m_loop <= instruction[7:0];
            else if (m_loop != 8'd0)  m_loop <= m_loop - 8'd1;
        end

    reg f_past_valid = 1'b0;
    always @(posedge clk) f_past_valid <= 1'b1;

    // ---------------- independent legality predicate ----------------
    // Derived from proto_asm.py as documented above.
    wire [3:0] opc = instruction[15:12];
    // A target has six bits. JBIT keeps the sixth in bit 11, because bit 5 is the level it tests.
    wire [5:0] jump_target = {(opc == 4'hd) ? instruction[11] : instruction[5], instruction[4:0]};
    wire word_legal =
        // Opcode 0 carries NOP and the open-drain bit driver ODBIT, which the
        // I2C work added. proto_asm.py emits ODBIT as 0x0800 | (bit<<2) | pin
        // with bit limited to 31 and pin to 3, so bit 11 is set and bits 10:7
        // are clear; NOP remains the all-zero word.
        (opc == 4'h0) ? ((instruction[11:0] == 12'd0) ||
                         (instruction[11:7] == 5'b10000)) :
        (opc == 4'h2 || opc == 4'h3 ||
         opc == 4'h8) ? (instruction[11:0] == 12'd0) :
        // PUSH 0xC000 and TRYPUSH 0xC001: bit 0 is the only operand bit.
        (opc == 4'hc) ? (instruction[11:1] == 11'd0) :
        (opc == 4'h1 || opc == 4'h4 || opc == 4'h5) ? 1'b1 :
        (opc == 4'h6 || opc == 4'he) ? (instruction[11:5] == 7'd0) :
        (opc == 4'ha) ? (instruction[11:6] == 6'd0) :
        // XFER and PXFER share opcode 7; PXFER sets bit 6 and forbids an odd count.
        (opc == 4'h7) ? (instruction[11:7] == 5'd0 &&
                         !(instruction[6] && instruction[0])) :
        (opc == 4'h9) ? (instruction[11:6] == 6'd0 && jump_target < PROGRAM_WORDS) :
        (opc == 4'hd) ? (jump_target < PROGRAM_WORDS) :
        // Opcode f carries the two bounded-loop instructions. Everything else
        // under f, including TRAP 0xF000 and the reserved 0xF100, stays illegal.
        (opc == 4'hf) ? ((instruction[11:8] == 4'h1 && instruction[7:0] != 8'd0) ||
                         (instruction[11:6] == 6'h08 && jump_target < PROGRAM_WORDS)) :
        (opc == 4'hb) ? ((instruction == 16'hb000) ||
                         // SAMPLE pin = 0xB108|pin, i.e. b108..b10b. Disjoint from
                         // WAITPIN at b100..b107 because bit 3 is set.
                         (instruction[15:2] == 14'h2c42) ||
                         // SAMPLESHIFT pin = 0xB110|pin, b110..b113.
                         (instruction[15:2] == 14'h2c44) ||
                         (instruction[11:8] == 4'h1 && instruction[7:3] == 5'd0) ||
                         (instruction[15:10] == 6'b101101 && instruction[9:3] != 7'd0)) :
        1'b0;

    // An instruction is legal to EXECUTE only if the PC is inside the bank.
    // pc_o has six bits, so with 64 words the place just past the end reads as 0. Tell it from a real 0.
    reg over = 0;
    wire [6:0] wide_pc = {over, pc};
    always @(posedge clk or negedge reset_n)
        if (!reset_n) over <= 0;
        else if (initialize) over <= 0;
        else if (retire) over <= &pc && opc != 4'h9 && !(is_loop && m_loop > 1) &&
            !(opc == 4'hd && accumulator[instruction[10:6]] == instruction[5]);

    wire my_legal = (wide_pc < PROGRAM_WORDS) && word_legal;

    // An offer is live. Offers deliberately do NOT depend on execution_allowed:
    // the guard must see them to arbitrate old-program effects.
    wire offer_live = reset_n && active_valid && enable && !initialize && !fault;

    // ---------------- ASSUMPTIONS (complete list) ----------------
    // A1: start from reset. reset_n is free afterwards, so asynchronous reset
    //     pulses between any two cycles are explored. There is no other
    //     assumption: every input above is unconstrained every cycle, so input
    //     combinations a real channel would never present are included.
    always @(posedge clk) if (!f_past_valid) assume (!reset_n);

    // ---------------- registered history ----------------
    // Registered explicitly rather than via $past so each property reads the
    // same sampled values and the intent is visible.
    reg        h_valid = 1'b0;
    reg        h_reset_n, h_initialize, h_offer_live, h_exec, h_legal;
    reg        h_retire, h_fault, h_branch_taken;
    reg        h_push_drop, h_push_overflow;
    reg [7:0]  h_m_loop;
    reg        h_is_loop, h_is_setloop, h_is_odbit, h_is_sample, h_is_sshift;
    reg [5:0]  h_pc, h_target;
    reg [31:0] h_acc;
    reg [15:0] h_instruction;
    reg [3:0]  h_input_levels;
    wire       branch_taken_now = (opc == 4'h9) ||
                                  (opc == 4'hd && accumulator[instruction[10:6]] == instruction[5]);
    always @(posedge clk) begin
        h_valid        <= 1'b1;
        h_reset_n      <= reset_n;
        h_initialize   <= initialize;
        h_offer_live   <= offer_live;
        h_exec         <= execution_allowed;
        h_legal        <= my_legal;
        h_retire       <= retire;
        h_fault        <= fault;
        h_pc           <= pc;
        h_target       <= jump_target;
        h_acc          <= accumulator;
        h_instruction  <= instruction;
        h_input_levels <= input_levels;
        h_branch_taken <= branch_taken_now;
        h_push_drop     <= push_drop;
        h_m_loop        <= m_loop;
        h_is_loop       <= is_loop;
        h_is_setloop    <= is_setloop;
        h_is_odbit      <= is_odbit;
        h_is_sample     <= is_sample;
        h_is_sshift     <= is_sshift;
        h_push_overflow <= push_overflow;
    end

    // ---------------- PROPERTIES ----------------
    always @(posedge clk) begin
        // S1  Both copies of the fetch address follow the program counter. One
        //     past the end nothing is legal and the bank reads as zero.
        assert (address == pc[AW-1:0]);

        // S2  The PC never runs beyond one past the last address. Falling
        //     through the last word is allowed to reach PROGRAM_WORDS, where
        //     nothing is legal, but it must never wrap or run away.
        assert (wide_pc <= PROGRAM_WORDS);

        // S3  A fault suppresses every offer and any retirement. A trapped
        //     sequencer must not still be driving channel effects.
        if (fault) begin
            assert (!safe_off && !pop_off && !pin_off && !launch_off && !push_off);
            assert (!retire);
        end

        // S4  Retirement requires execution permission. The veto is absolute.
        if (retire) assert (execution_allowed);

        // S5  Retirement requires a live offer.
        if (retire) assert (active_valid && enable && !initialize && !fault);

        // S6  No retirement without the matching grant, per opcode. This is the
        //     "no retirement without grant" rule stated as one property per
        //     accepting opcode rather than a single aggregate.
        if (retire && opc == 4'h1) assert (pin_accept);
        if (retire && opc == 4'h2) assert (safe_accept);
        if (retire && opc == 4'h3) assert (pop_accept);
        if (retire && (opc == 4'h7 || opc == 4'ha)) assert (launch_accept);
        // PUSH only. TRYPUSH (bit 0 set) is specified to retire on refusal, so
        // it is excluded here and covered by T1 to T4 instead. Asserting the
        // grant for all of opcode c would be asserting the old ISA.
        if (retire && opc == 4'hc && !instruction[0]) assert (push_accept);

        // S7  Retirement requires legality, by my own predicate. An illegal
        //     word must never retire.
        if (retire) assert (my_legal);

        // S8  THE DIFFERENTIAL. With a live offer and execution permitted, the
        //     design faults on exactly the words my assembler-derived predicate
        //     calls illegal -- no more, no fewer. Both directions are asserted,
        //     so the design can neither trap a word the assembler can emit nor
        //     silently accept one it cannot.
        if (h_valid && h_reset_n && reset_n && !h_initialize &&
            h_offer_live && h_exec)
            assert (fault == !h_legal);

        // S9  The trap is sticky: once set it survives until reset or
        //     initialize. Nothing else clears it.
        if (h_valid && h_reset_n && reset_n && h_fault && !h_initialize)
            assert (fault);

        // S10 Initialize clears the trap and returns to entry. Entry is fixed at
        //     PC zero (first architecture document, line 66).
        if (h_valid && h_reset_n && reset_n && h_initialize) begin
            assert (pc == 6'd0);
            assert (!fault);
            assert (accumulator == 32'd0);
        end

        // S11 The PC only moves on a retirement. No retirement, no progress.
        if (h_valid && h_reset_n && reset_n && !h_initialize && !h_retire)
            assert (pc == h_pc);

        // S12 The accumulator only changes on a retirement.
        if (h_valid && h_reset_n && reset_n && !h_initialize && !h_retire)
            assert (accumulator == h_acc);

        // S13 A taken branch always lands inside the bank. Together with S2 this
        //     is the containment argument: the PC cannot be steered out of the
        //     configured bank by any instruction word.
        if (h_valid && h_reset_n && reset_n && !h_initialize &&
            h_retire && h_branch_taken)
            assert (wide_pc < PROGRAM_WORDS);

        // ---- TRYPUSH, the streaming variant of PUSH ----------------------
        // T1  TRYPUSH retires unconditionally when offered and permitted. A full
        //     RX FIFO must not stall a stream: that is the whole point of the
        //     instruction, and it is the one place this ISA retires on refusal.
        if (offer_live && execution_allowed && wide_pc < PROGRAM_WORDS &&
            instruction == 16'hc001)
            assert (retire);

        // T2  A discard is flagged exactly when TRYPUSH retires unaccepted --
        //     both directions, so a silently dropped byte is impossible and a
        //     spurious drop flag on an accepted push is impossible too.
        assert (push_drop == (retire && instruction == 16'hc001 && !push_accept));

        // T3  A dropped byte is never silent at the status level either: the
        //     overflow flag is set by the next edge after any discard.
        if (h_valid && h_reset_n && reset_n && !h_initialize && h_push_drop)
            assert (push_overflow);

        // T4  Overflow is sticky until reset or initialize, so a host that polls
        //     it cannot miss a discard that happened between polls.
        if (h_valid && h_reset_n && reset_n && !h_initialize && h_push_overflow)
            assert (push_overflow);

        // T5  Plain PUSH never reports a discard. The streaming behaviour must
        //     not leak into the blocking encoding.
        if (retire && opc == 4'hc && !instruction[0]) assert (!push_drop);

        // ---- transfer mode selection (PXFER) -----------------------------
        // M1  The paired-transfer mode line tracks the PXFER encoding exactly.
        //     docs/development-notes/gpt-programmable-spi-handoff.md pins PXFER to 7040..707e,
        //     i.e. opcode 7 with bit 6 set, so the mode line is asserted for
        //     exactly those words and no others. Asserted both directions.
        assert (paired == (opc == 4'h7 && instruction[6]));

        // M2  Paired and receive-only modes are mutually exclusive. The SPI
        //     handoff states this as a contract the decoder must not violate and
        //     that direct event-interface callers must also respect. It holds
        //     here because the two modes live on different opcodes, but pinning
        //     it means a later opcode reassignment cannot break it silently.
        assert (!(paired && receive_only));

        // ---- bounded loop -------------------------------------------------
        // L1  A retired LOOP branches to its target exactly when the count
        //     BEFORE the edge was greater than one, and otherwise advances by
        //     one. This is the whole documented rule, checked through the PC.
        //     BOUNDED ONLY: it depends on the mirror above.
`ifndef INDUCTION_SAFE_ONLY
        if (h_valid && h_reset_n && reset_n && !h_initialize && h_retire &&
            h_is_loop) begin
            if (h_m_loop > 8'd1) assert (pc == h_target);
            else                 assert (pc == h_pc + 6'd1);
        end
`endif

        // L2  Neither loop instruction touches the accumulator. The handoff says
        //     so explicitly, and it matters: a loop that clobbered the
        //     accumulator would corrupt the byte a protocol program is building.
        if (h_valid && h_reset_n && reset_n && !h_initialize && h_retire &&
            (h_is_loop || h_is_setloop))
            assert (accumulator == h_acc);

        // L3  Neither loop instruction offers a channel effect. They are pure
        //     control flow: no pin write, no queue operation, no SAFE.
        if (is_loop || is_setloop)
            assert (!safe_off && !pop_off && !pin_off && !launch_off && !push_off);

        // ---- SAMPLE, the synchronized input observation ----------------------
        // Undocumented in any handoff so far, so this group is derived from the
        // assembler encoding plus the one behaviour the name and the I2C program
        // imply: read a synchronized local input level into the accumulator.
        // If any of these is not the intended contract, that is worth knowing
        // BEFORE the instruction is documented, which is the point of checking it.

        // A1  SAMPLE retires only once the synchronized input path reports ready.
        //     Sampling an unsettled input is exactly the bug this gate prevents.
        if (retire && is_sample) assert (input_ready);

        // A2  It loads the addressed pin level, zero-extended, into the
        //     accumulator and nothing else.
        if (h_valid && h_reset_n && reset_n && !h_initialize && h_retire && h_is_sample)
            assert (accumulator == {31'b0, h_input_levels[h_instruction[1:0]]});

        // A3  It is an observation, not an effect: no pin write, no queue
        //     operation, no SAFE. A read of a bus line must not perturb it.
        if (is_sample)
            assert (!safe_off && !pop_off && !pin_off && !launch_off && !push_off);

        // A4  The reserved words just past SAMPLE stay illegal. b108..b10b is the
        //     documented range, so b10c..b10f must trap. This is the boundary most
        //     likely to be lost to an off-by-one in a decode mask, and the I2C
        //     write handoff asks specifically about reserved encodings.
        if (h_valid && h_reset_n && reset_n && !h_initialize &&
            h_offer_live && h_exec && h_instruction[15:2] == 14'h2c43)
            assert (fault);

        // ---- SAMPLESHIFT, the receive bit accumulator ------------------------
        // From the proto handoff encoding table: "Wait for input readiness; shift
        // accumulator left one, append synchronized pin level, discard old bit 31".
        // This is how a read program assembles a byte one bus bit at a time.

        // B1  It retires only once the synchronized input path reports ready, the
        //     same gate as SAMPLE.
        if (retire && is_sshift) assert (input_ready);

        // B2  It shifts left by exactly one and appends the addressed level. The
        //     previous bit 31 is discarded. Asserted as a full equality, so a wrong
        //     shift direction, a wrong pin, or a lost bit all fail.
        if (h_valid && h_reset_n && reset_n && !h_initialize && h_retire && h_is_sshift)
            assert (accumulator == {h_acc[30:0], h_input_levels[h_instruction[1:0]]});

        // B3  It is an observation, not an effect.
        if (is_sshift)
            assert (!safe_off && !pop_off && !pin_off && !launch_off && !push_off);

        // ---- ODBIT, the open-drain bit driver --------------------------------
        // Derived from the prose contract in docs/development-notes/gpt-i2c-probe-handoff.md, not
        // from the RTL: "It offers exactly one ordinary pin action, with mask
        // 1 << pin, data zero and output enable equal to that mask for
        // accumulator zero, or zero for accumulator one. Thus it drives low or
        // releases. Retirement requires the pin grant and normal execution
        // permission. It changes neither accumulator nor loop count."
        // Operand positions come from the assembler: pin at [1:0], bit at [6:2].
        //
        // The lead published this contract for independent review BEFORE their own
        // implementation tests finished, so this group is that review.

        // O1  The mask selects exactly the one addressed pin.
        if (is_odbit) assert (pin_mask == (4'b0001 << instruction[1:0]));

        // O2  Data is always zero. This is the safety property that makes the
        //     instruction usable on a shared open-drain bus at all: an I2C line
        //     must never be actively driven high, and with data pinned to zero the
        //     only reachable states are drive-low and release.
        if (is_odbit) assert (pin_data == 4'b0000);

        // O3  Output enable follows the selected accumulator bit: release on one,
        //     drive on zero. Asserted as an equality, so a wrong polarity or a
        //     wrong bit index fails.
        if (is_odbit)
            assert (pin_oe == (accumulator[instruction[6:2]] ? 4'b0000
                                                            : (4'b0001 << instruction[1:0])));

        // O4  Output enable never asserts a pin the mask does not name, so the
        //     instruction cannot disturb a neighbouring line. Stated separately
        //     from O3 because it is the containment claim rather than the value.
        if (is_odbit) assert ((pin_oe & ~pin_mask) == 4'b0000);

        // O5  It offers a pin action whenever it is offered at all.
        if (offer_live && is_odbit && wide_pc < PROGRAM_WORDS) assert (pin_off);

        // O6  It retires only on the pin grant. Unlike TRYPUSH there is no
        //     retire-on-refusal form here.
        if (retire && is_odbit) assert (pin_accept);

        // O7  It changes neither the accumulator nor the loop count. The
        //     accumulator is a port; the loop count is checked through the mirror
        //     in the bounded task.
        if (h_valid && h_reset_n && reset_n && !h_initialize && h_retire && h_is_odbit)
            assert (accumulator == h_acc);
`ifndef INDUCTION_SAFE_ONLY
        if (h_valid && h_reset_n && reset_n && !h_initialize && h_retire && h_is_odbit)
            assert (m_loop == h_m_loop);
`endif

        // S14 TRAP, which is also the assembler's bank padding, is never legal.
        //     Running off the end of a program into padding must trap rather
        //     than execute something.
        //
        //     NARROWED on 29 September. This used to assert that EVERY opcode-f
        //     word traps, which was true while all of fxxx was illegal. The
        //     bounded-loop instructions now occupy f101..f1ff and f200..f21f, so
        //     the old form asserted the previous ISA and failed. The claim worth
        //     keeping is about the padding word itself: falling off the end of a
        //     program must trap. Every other fxxx word is covered by the S8
        //     differential, which follows the predicate rather than the opcode.
        if (h_valid && h_reset_n && reset_n && !h_initialize &&
            h_offer_live && h_exec && h_instruction == 16'hf000)
            assert (fault);

        // S15 The reserved word 0xF100 stays illegal. SETLOOP counts start at 1,
        //     so the assembler can never emit it, and the loop handoff names it
        //     explicitly as still illegal. It is the boundary of the new encoding
        //     range and the one most likely to be got wrong by an off-by-one.
        if (h_valid && h_reset_n && reset_n && !h_initialize &&
            h_offer_live && h_exec && h_instruction == 16'hf100)
            assert (fault);
    end

    // ---------------- COVER: anti-vacuity ----------------
    // Every property above is an implication. If its antecedent is unreachable
    // the property passes while checking nothing. These covers require the
    // interesting antecedents to be reachable. A DIV harness in this project
    // once passed BMC while deadlocked in reset; cover is what caught it.
    always @(posedge clk) begin
        cover (retire);                                  // anything retires
        cover (retire && opc == 4'h3);                   // POP retires
        cover (retire && opc == 4'h7);                   // XFER retires
        cover (retire && opc == 4'h2);                   // SAFE retires
        cover (retire && opc == 4'hc);                   // PUSH retires
        cover (retire && h_branch_taken);                // a branch is taken
        cover (fault);                                   // the trap fires
        cover (wide_pc == PROGRAM_WORDS);                     // fall-through off the end
        cover (offer_live && !execution_allowed);        // offer with retirement vetoed
        cover (accumulator != 32'd0);                    // the accumulator does something
        cover (retire && instruction == 16'hc000);        // PUSH retires on a grant
        cover (retire && instruction == 16'hc001 && push_accept);  // TRYPUSH accepted
        cover (push_drop);                               // TRYPUSH discards a byte
        cover (push_overflow);                           // the overflow flag latches
        cover (retire && opc == 4'h7 && !instruction[6]); // XFER retires
        cover (retire && opc == 4'h7 && instruction[6]);  // PXFER retires
        cover (retire && is_sample);                      // SAMPLE retires
        cover (retire && is_sshift);                      // SAMPLESHIFT retires
        cover (retire && is_sshift && accumulator[0]);    // shifts in a one
        cover (retire && is_sshift && !accumulator[0]);   // shifts in a zero
        cover (retire && is_odbit && pin_oe != 4'b0);     // ODBIT drives the line low
        cover (retire && is_odbit && pin_oe == 4'b0);     // ODBIT releases the line
        cover (retire && instruction[15:8] == 8'hf1);     // SETLOOP retires
        cover (retire && instruction[15:5] == 11'h790);   // LOOP retires
        // The loop handoff asks specifically about counter hold on veto,
        // overwrite, saturation, reset and activation. L1 is the CHECK for all of
        // them -- a counter that moved when it should not have, or failed to clear,
        // makes the branch disagree with the mirror. These covers are the evidence
        // that each scenario is actually REACHED, so L1 is not passing on them
        // vacuously.
        cover (is_loop && offer_live && !execution_allowed);  // LOOP vetoed: hold
        cover (retire && is_setloop && m_loop != 8'd0);       // overwrite a live count
        cover (retire && is_loop && m_loop == 8'd0);          // saturated at zero
        cover (initialize && m_loop != 8'd0);                 // activation clears it
        // Witnessed through the PREVIOUS value, not the current one: the mirror is
        // cleared asynchronously by reset, so at any clock edge with reset low it
        // is already zero and the naive form of this cover is unreachable by
        // construction. The registered history still holds the pre-reset count.
        cover (!reset_n && h_m_loop != 8'd0);                 // reset clears it
        cover (paired);                                   // paired mode selected
        cover (receive_only);                             // receive-only selected
    end
endmodule
