`timescale 1ns/1ps
// Independent acceptance test for the HEADLINE claim: a live channel swap on the
// peer must not disturb a channel that is already transmitting.
//
// METHOD: a true differential. Two instances of pe_programmable_proto run with
// BIT-IDENTICAL channel-0 stimulus. Instance A has its channel 1 reprogrammed and
// re-committed part way through. Instance B never is. Channel 0's transmit wire
// and host handshake are then required to agree between A and B on every single
// cycle. If reprogramming the peer perturbs channel 0 by even one cycle, the two
// wires diverge and this test fails.
//
// Why a differential rather than a recorded golden trace: the comparison is exact
// by construction, it needs no expected-value table that could itself be wrong,
// and it cannot be fooled by both runs being equally broken -- because the
// separate decoder below independently checks that channel 0 is really working.
//
// INDEPENDENCE: the 8N1 decoder is mine, written from the framing contract (start
// low, eight data bits LSB first, stop high, sampled at the bit midpoint). It does
// not read the sequencer, the shift register, the model, or any internal state --
// only the transmit wire. The expected bytes are the bytes channel 0's host
// interface actually ACCEPTED, observed at the port. No GPT model is called.
//
// TWO ANTI-VACUITY GUARDS, because "nothing was disturbed" is trivially true if
// nothing happened:
//   G1 the swap must be OBSERVED to occur in A and not in B (commit accepted,
//      active bank changed). Without this, an upload that was silently rejected
//      would pass.
//   G2 channel 0 must actually be transmitting across the swap: a minimum number
//      of decoded frames is required, and frames must be decoded both before and
//      after the swap instant.
module tb_claude_live_swap;
    parameter integer DEPTH = 16;
    parameter integer USE_LATCHES = 0;
    parameter integer PERIOD = 8;            // bit time in system clocks, from the image
    parameter integer MIN_FRAMES_EACH_SIDE = 3;
    localparam integer WORDS  = DEPTH + 4;
    localparam integer IW     = $clog2(WORDS + 1);
    localparam integer RECORD = WORDS + 4;

    reg clk = 1'b0;
    always #5 clk = ~clk;

    reg reset_n = 1'b0;
    // Separate per-instance local resets. B is never touched; A's channel-0 line
    // is the lever the negative control pulls to prove this test can fail.
    reg [1:0] local_n_a = 2'b11;
    reg [1:0] local_n_b = 2'b11;
    reg disturb = 1'b0;      // set by +disturb, the negative control
    reg spiswap = 1'b0;      // set by +spiswap when the target image is an SPI program
    // set by +faultpeer when the target image deliberately runs off its program
    // into TRAP padding. Tests CROSS-CHANNEL FAULT ISOLATION: a broken program on
    // one channel must not disturb, or leak status into, the other.
    reg faultpeer = 1'b0;
    reg [1:0] ce      = 2'b11;
    reg [31:0] timeout_value = {16'd8000, 16'd8000};

    // ---- shared channel-0 stimulus -------------------------------------------
    // Driven from a free-running schedule, NOT from either instance's accept, so
    // the stimulus is identical by construction and cannot drift if one instance
    // misbehaves. That is the whole point: divergence must show up in the DUT
    // outputs, never in what we feed them.
    reg        push0 = 1'b0;
    reg [7:0]  data0 = 8'h00;
    // The peer is fed too, identically in both instances. Without this the SPI
    // swap target would block on its first POP and never assert chip select, so
    // the protocol change would be unobservable.
    reg        push1 = 1'b0;
    reg [7:0]  data1 = 8'h00;

    // ---- per-instance command buses ------------------------------------------
    // Separate, so the peer reprogramming can be applied to A alone.
    reg        cmd_a = 1'b0, cmd_ch_a = 1'b0, cmd_bank_a = 1'b0;
    reg [1:0]  op_a  = 2'b00, commit_a = 2'b00;
    reg [IW-1:0] idx_a = {IW{1'b0}};
    reg [15:0] dat_a = 16'h0, tag_a = 16'h0, crc_a = 16'h0;

    reg        cmd_b = 1'b0, cmd_ch_b = 1'b0, cmd_bank_b = 1'b0;
    reg [1:0]  op_b  = 2'b00, commit_b = 2'b00;
    reg [IW-1:0] idx_b = {IW{1'b0}};
    reg [15:0] dat_b = 16'h0, tag_b = 16'h0, crc_b = 16'h0;

    reg [7:0] pins = 8'hff;

    // ---- instance A outputs ---------------------------------------------------
    wire acc_a, rej_a, ret_a;
    wire [1:0] htacc_a, hracc_a, bank_a, ready_a, valid_a, err_a, fault_a;
    wire [1:0] ca_a, cr_a, cap_a, exp_a, init_a, retire_a, ev_a, act_a;
    wire [7:0] pads_a, oes_a;
    wire [11:0] pc_a;
    wire [5:0] txc_a;
    wire [15:0] rxd_a;

    // ---- instance B outputs ---------------------------------------------------
    wire acc_b, rej_b, ret_b;
    wire [1:0] htacc_b, hracc_b, bank_b, ready_b, valid_b, err_b, fault_b;
    wire [1:0] ca_b, cr_b, cap_b, exp_b, init_b, retire_b, ev_b, act_b;
    wire [7:0] pads_b, oes_b;
    wire [11:0] pc_b;
    wire [5:0] txc_b;
    wire [15:0] rxd_b;

    pe_programmable_proto #(.DEPTH(DEPTH), .USE_LATCHES(USE_LATCHES)) a (.commit_keep_i(1'b0), 
        .clk_i(clk), .reset_n_i(reset_n), .channel_reset_n_i(local_n_a), .execution_enable_i(ce),
        .command_i(cmd_a), .command_channel_i(cmd_ch_a), .command_bank_i(cmd_bank_a),
        .operation_i(op_a), .index_i(idx_a), .data_i(dat_a), .tag_i(tag_a), .crc_i(crc_a),
        .load_accept_o(acc_a), .load_reject_o(rej_a), .load_retry_o(ret_a),
        .commit_i(commit_a), .timeout_i(timeout_value), .flush_i(4'b0),
        .host_tx_push_i({push1, push0}), .host_rx_pop_i(2'b11),
        .host_tx_data_i({data1, data0}), .host_tx_accept_o(htacc_a), .host_tx_retry_o(),
        .host_rx_accept_o(hracc_a), .host_rx_retry_o(), .host_rx_data_o(rxd_a),
        .asynchronous_pins_i(pins), .pin_data_o(pads_a), .pin_oe_o(oes_a),
        .bank_o(bank_a), .ready_o(ready_a), .valid_o(valid_a), .error_o(err_a),
        .seq_fault_o(fault_a), .commit_accept_o(ca_a), .commit_reject_o(cr_a),
        .capture_o(cap_a), .timeout_o(exp_a), .initialize_o(init_a), .retire_o(retire_a),
        .pc_o(pc_a), .event_o(ev_a), .runtime_active_o(act_a), .tx_count_o(txc_a),
        .rx_drop_o(), .rx_overflow_o()
    );

    pe_programmable_proto #(.DEPTH(DEPTH), .USE_LATCHES(USE_LATCHES)) b (.commit_keep_i(1'b0), 
        .clk_i(clk), .reset_n_i(reset_n), .channel_reset_n_i(local_n_b), .execution_enable_i(ce),
        .command_i(cmd_b), .command_channel_i(cmd_ch_b), .command_bank_i(cmd_bank_b),
        .operation_i(op_b), .index_i(idx_b), .data_i(dat_b), .tag_i(tag_b), .crc_i(crc_b),
        .load_accept_o(acc_b), .load_reject_o(rej_b), .load_retry_o(ret_b),
        .commit_i(commit_b), .timeout_i(timeout_value), .flush_i(4'b0),
        .host_tx_push_i({push1, push0}), .host_rx_pop_i(2'b11),
        .host_tx_data_i({data1, data0}), .host_tx_accept_o(htacc_b), .host_tx_retry_o(),
        .host_rx_accept_o(hracc_b), .host_rx_retry_o(), .host_rx_data_o(rxd_b),
        .asynchronous_pins_i(pins), .pin_data_o(pads_b), .pin_oe_o(oes_b),
        .bank_o(bank_b), .ready_o(ready_b), .valid_o(valid_b), .error_o(err_b),
        .seq_fault_o(fault_b), .commit_accept_o(ca_b), .commit_reject_o(cr_b),
        .capture_o(cap_b), .timeout_o(exp_b), .initialize_o(init_b), .retire_o(retire_b),
        .pc_o(pc_b), .event_o(ev_b), .runtime_active_o(act_b), .tx_count_o(txc_b),
        .rx_drop_o(), .rx_overflow_o()
    );

    // Channel 0 local pin 0 is the UART transmit line. An unenabled output idles
    // high, the same convention the line would have with a pull-up.
    wire tx0_a = oes_a[0] ? pads_a[0] : 1'b1;
    wire tx0_b = oes_b[0] ? pads_b[0] : 1'b1;
    // Channel 1 pin 0, watched only to confirm the peer is doing something.
    wire tx1_a = oes_a[4] ? pads_a[4] : 1'b1;
    // Channel 1 local pin 3 is SPI chip select. The UART programs never drive it,
    // so it stays undriven and idles high until an SPI image is running.
    wire peer_cs_a = oes_a[7] ? pads_a[7] : 1'b1;
    wire peer_cs_b = oes_b[7] ? pads_b[7] : 1'b1;

    integer errors = 0;
    integer checks = 0;
    task check(input cond, input [511:0] name);
        begin
            checks = checks + 1;
            if (!cond) begin
                errors = errors + 1;
                $display("FAIL: %0s (t=%0t)", name, $time);
            end
        end
    endtask

    // ---- image vectors --------------------------------------------------------
    // [channel, bank, tag, crc] then WORDS payload words, per the documented
    // simulation exchange format.
    reg [15:0] vectors [0:3*RECORD-1];
    string p_ch0, p_ch1a, p_ch1b;

    task send_word(input integer id, input [1:0] operation, input integer address,
                   input [15:0] value, input which_a);
        begin
            if (which_a) begin
                cmd_ch_a   = vectors[id*RECORD + 0][0];
                cmd_bank_a = vectors[id*RECORD + 1][0];
                tag_a      = vectors[id*RECORD + 2];
                crc_a      = vectors[id*RECORD + 3];
                op_a = operation; idx_a = address[IW-1:0]; dat_a = value; cmd_a = 1'b1;
                #1;
                if (!(acc_a && !rej_a && !ret_a) && errors < 3)
                    $display("  diag A: op=%0d idx=%0d ch=%b bank=%b tag=%04x crc=%04x dat=%04x -> acc=%b rej=%b ret=%b ready=%b valid=%b",
                             operation, address, cmd_ch_a, cmd_bank_a, tag_a, crc_a, dat_a,
                             acc_a, rej_a, ret_a, ready_a, valid_a);
                check(acc_a && !rej_a && !ret_a, "A: load command accepted");
                @(posedge clk); #1;
                cmd_a = 1'b0;
                @(posedge clk); #1;   // the store takes no new word while one is settling
            end else begin
                cmd_ch_b   = vectors[id*RECORD + 0][0];
                cmd_bank_b = vectors[id*RECORD + 1][0];
                tag_b      = vectors[id*RECORD + 2];
                crc_b      = vectors[id*RECORD + 3];
                op_b = operation; idx_b = address[IW-1:0]; dat_b = value; cmd_b = 1'b1;
                #1;
                check(acc_b && !rej_b && !ret_b, "B: load command accepted");
                @(posedge clk); #1;
                cmd_b = 1'b0;
                @(posedge clk); #1;   // the store takes no new word while one is settling
            end
        end
    endtask

    // Upload one whole image: open, every word, close.
    task load_image(input integer id, input which_a);
        integer i;
        begin
            send_word(id, 2'd0, 0, 16'h0, which_a);
            for (i = 0; i < WORDS; i = i + 1)
                send_word(id, 2'd1, i, vectors[id*RECORD + 4 + i], which_a);
            send_word(id, 2'd2, 0, 16'h0, which_a);
        end
    endtask

    // ---- my own 8N1 receiver on channel 0's wire ------------------------------
    // Sampled at the bit midpoint. Reads the wire and nothing else.
    integer decoded_a = 0, decoded_b = 0;
    reg [7:0] got_a [0:1023];
    reg [7:0] got_b [0:1023];

    // Icarus does not support ref ports, so there is one task per instance. They
    // are deliberately identical apart from which wire they read and where they
    // store the byte, so neither instance gets a more forgiving decoder.
    task decode_a_frame;
        integer i;
        reg [7:0] value;
        begin
            repeat (PERIOD/2) @(posedge clk); #1;
            check(tx0_a === 1'b0, "A: start bit is low at its midpoint");
            for (i = 0; i < 8; i = i + 1) begin
                repeat (PERIOD) @(posedge clk); #1;
                value[i] = tx0_a;                  // LSB first
            end
            repeat (PERIOD) @(posedge clk); #1;
            check(tx0_a === 1'b1, "A: stop bit is high at its midpoint");
            got_a[decoded_a] = value;
            decoded_a = decoded_a + 1;
        end
    endtask

    task decode_b_frame;
        integer i;
        reg [7:0] value;
        begin
            repeat (PERIOD/2) @(posedge clk); #1;
            check(tx0_b === 1'b0, "B: start bit is low at its midpoint");
            for (i = 0; i < 8; i = i + 1) begin
                repeat (PERIOD) @(posedge clk); #1;
                value[i] = tx0_b;                  // LSB first
            end
            repeat (PERIOD) @(posedge clk); #1;
            check(tx0_b === 1'b1, "B: stop bit is high at its midpoint");
            got_b[decoded_b] = value;
            decoded_b = decoded_b + 1;
        end
    endtask

    reg decoding_enabled = 1'b0;
    initial forever begin
        @(negedge tx0_a);
        if (decoding_enabled) decode_a_frame;
    end
    initial forever begin
        @(negedge tx0_b);
        if (decoding_enabled) decode_b_frame;
    end

    // ---- oracle: the bytes channel 0's host interface actually accepted -------
    integer accepted_n = 0;
    reg [7:0] accepted [0:1023];
    always @(posedge clk) if (reset_n && decoding_enabled) begin
        if (htacc_b[0] && push0) begin
            accepted[accepted_n] = data0;
            accepted_n = accepted_n + 1;
        end
    end

    // ---- the differential ----------------------------------------------------
    // Checked continuously from the moment both channels are running. Any
    // divergence on the transmit wire or the host handshake is a failure.
    integer diverged = 0;
    integer peer_cs_before = 0, peer_cs_after = 0, peer_cs_b_total = 0;
    reg swap_done = 1'b0;
    always @(negedge peer_cs_a) if (reset_n) begin
        if (swap_done) peer_cs_after = peer_cs_after + 1;
        else           peer_cs_before = peer_cs_before + 1;
    end
    always @(negedge peer_cs_b) if (reset_n) peer_cs_b_total = peer_cs_b_total + 1;
    reg comparing = 1'b0;
    always @(posedge clk) if (comparing) begin
        if (tx0_a !== tx0_b) begin
            if (diverged == 0)
                $display("FAIL: channel 0 transmit wire diverged, A=%b B=%b (t=%0t)",
                         tx0_a, tx0_b, $time);
            diverged = diverged + 1;
        end
        if (htacc_a[0] !== htacc_b[0]) begin
            if (diverged == 0)
                $display("FAIL: channel 0 host accept diverged, A=%b B=%b (t=%0t)",
                         htacc_a[0], htacc_b[0], $time);
            diverged = diverged + 1;
        end
    end

    // ---- stimulus schedule ----------------------------------------------------
    // Free running: one push offered every PUSH_GAP clocks with an incrementing
    // payload, independent of whether it is accepted.
    localparam integer PUSH_GAP = PERIOD * 11;
    integer gap = 0;
    always @(posedge clk) if (reset_n && decoding_enabled) begin
        gap <= gap + 1;
        if (gap >= PUSH_GAP) begin
            gap   <= 0;
            push0 <= 1'b1;
            data0 <= data0 + 8'h1d;      // odd stride so all 8 bits exercise
            push1 <= 1'b1;
            data1 <= data1 + 8'h2b;
        end else if (push0) begin
            push0 <= 1'b0;
            push1 <= 1'b0;
        end
    end

    integer frames_before_swap = 0;
    integer swap_seen = 0;
    reg [1:0] bank_a_before;
    integer i;

    initial begin
        disturb = $test$plusargs("disturb");
        spiswap = $test$plusargs("spiswap");
        faultpeer = $test$plusargs("faultpeer");
        if (!$value$plusargs("ch0=%s",  p_ch0))  $fatal(1, "missing +ch0=");
        if (!$value$plusargs("ch1a=%s", p_ch1a)) $fatal(1, "missing +ch1a=");
        if (!$value$plusargs("ch1b=%s", p_ch1b)) $fatal(1, "missing +ch1b=");
        $readmemh(p_ch0,  vectors, 0,          RECORD-1);
        $readmemh(p_ch1a, vectors, RECORD,     2*RECORD-1);
        $readmemh(p_ch1b, vectors, 2*RECORD,   3*RECORD-1);

        $display("  diag vectors: ch0 hdr=%04x %04x %04x %04x w0=%04x | ch1a hdr=%04x %04x | ch1b hdr=%04x %04x",
                 vectors[0], vectors[1], vectors[2], vectors[3], vectors[4],
                 vectors[RECORD+0], vectors[RECORD+1],
                 vectors[2*RECORD+0], vectors[2*RECORD+1]);
        repeat (4) @(posedge clk); #1;
        reset_n = 1'b1;
        @(posedge clk); #1;

        // Bootstrap both instances identically: channel 0 program and the peer's
        // first program, then commit both channels.
        load_image(0, 1'b1); load_image(1, 1'b1);
        load_image(0, 1'b0); load_image(1, 1'b0);
        commit_a = 2'b11; commit_b = 2'b11; #1;
        check(ca_a == 2'b11, "A: both channels commit on bootstrap");
        check(ca_b == 2'b11, "B: both channels commit on bootstrap");
        @(posedge clk); #1;
        commit_a = 2'b00; commit_b = 2'b00;

        // Promotion completes at the channel's next boundary, not in the commit
        // cycle, so wait for it with a bounded deadline rather than sampling the
        // instant after commit.
        for (i = 0; i < 200 && !(valid_a == 2'b11 && valid_b == 2'b11); i = i + 1)
            @(posedge clk);
        check(valid_a == 2'b11, "A: both images active after bootstrap");
        check(valid_b == 2'b11, "B: both images active after bootstrap");

        decoding_enabled = 1'b1;
        comparing        = 1'b1;

        // Let channel 0 transmit for a while, undisturbed, so there is a
        // before-the-swap sample.
        repeat (PERIOD * 12 * MIN_FRAMES_EACH_SIDE + 200) @(posedge clk);
        frames_before_swap = decoded_b;
        check(frames_before_swap >= MIN_FRAMES_EACH_SIDE,
              "G2: channel 0 produced frames BEFORE the swap");

        // ---- THE LIVE SWAP, applied to instance A only ----------------------
        bank_a_before = bank_a;
        load_image(2, 1'b1);                  // upload the new peer image to bank 1
        check(ready_a[1], "A: peer staging image is admitted and ready");
        commit_a = 2'b10; #1;                 // commit channel 1 only
        check(ca_a[1] && !cr_a[1], "G1: A: peer commit accepted");
        @(posedge clk); #1;
        commit_a = 2'b00;

        // The swap completes at the peer's next SAFE boundary. Wait for the
        // active bank to actually change, with a bounded deadline.
        for (i = 0; i < PERIOD * 400 && bank_a[1] == bank_a_before[1]; i = i + 1)
            @(posedge clk);
        check(bank_a[1] !== bank_a_before[1], "G1: A: peer ACTIVE BANK changed");
        check(bank_b[1] === bank_a_before[1], "G1: B: peer bank did not change");
        swap_seen = 1;
        swap_done = 1'b1;

        // NEGATIVE CONTROL. With +disturb, channel 0 of instance A is briefly
        // reset. That is a real disturbance to the channel under observation, so
        // the differential MUST notice it. If this run still reports no
        // divergence, the comparison is not comparing and every PASS above is
        // worthless.
        if (disturb) begin
            local_n_a[0] = 1'b0;
            repeat (3) @(posedge clk);
            local_n_a[0] = 1'b1;
        end

        // Keep going well past the swap so there is an after sample.
        repeat (PERIOD * 12 * MIN_FRAMES_EACH_SIDE + 400) @(posedge clk);
        check(decoded_b >= frames_before_swap + MIN_FRAMES_EACH_SIDE,
              "G2: channel 0 produced frames AFTER the swap");

        comparing = 1'b0;

        // ---- results ---------------------------------------------------------
        $display({"  evidence: peer bank A %0d->%0d, B stayed %0d; frames before=%0d ",
                  "after=%0d; peer CS before=%0d after=%0d (B=%0d); peer fault A=%0d B=%0d; divergent cycles=%0d"},
                 bank_a_before[1], bank_a[1], bank_b[1], frames_before_swap,
                 decoded_b - frames_before_swap, peer_cs_before, peer_cs_after,
                 peer_cs_b_total, fault_a[1], fault_b[1], diverged);
        if (!disturb)
            check(diverged == 0,
                  "channel 0 is bit-identical with and without the peer swap");
        check(decoded_a == decoded_b,
              "both instances decoded the same number of channel 0 frames");
        if (faultpeer) begin
            // The peer was deliberately given a program that falls into TRAP
            // padding. The trap must fire, and must stay entirely on its own
            // channel: no fault, no error, and no disturbance on channel 0, and
            // nothing at all in the instance that was never swapped.
            check(fault_a[1] === 1'b1,
                  "F1: the swapped-in faulting program does trap the peer sequencer");
            check(fault_a[0] === 1'b0,
                  "F2: the peer trap does NOT set a fault on channel 0");
            check(err_a[0] === 1'b0,
                  "F2: the peer trap does NOT put channel 0 into ERROR");
            check(fault_b === 2'b00,
                  "F3: the unswapped instance shows no fault on either channel");
        end else
            check(fault_a == 2'b00 && fault_b == 2'b00, "no sequencer fault in either instance");
        check(err_a[0] == 1'b0 && err_b[0] == 1'b0, "channel 0 never entered ERROR");
        check(swap_seen == 1, "G1: the swap was observed, so the comparison is not vacuous");

        // G3, only when the swap target is an SPI image. The UART programs never
        // drive local pin 3, so peer chip-select activity is a protocol-level
        // witness that the peer is genuinely running a DIFFERENT protocol after
        // the swap, not merely a reloaded copy of the same one. Instance B, which
        // was never swapped, must show none at all.
        if (spiswap) begin
            check(peer_cs_before == 0,
                  "G3: the peer asserted no chip select BEFORE the swap, as UART");
            check(peer_cs_after > 0,
                  "G3: the peer asserts chip select AFTER the swap, so the protocol changed");
            check(peer_cs_b_total == 0,
                  "G3: the unswapped instance never asserts chip select");
        end

        // Channel 0's decoded bytes must match the bytes its host interface
        // accepted, in order. This is what makes "identical" mean "still correct"
        // rather than "identically broken".
        check(decoded_b > 0, "channel 0 decoded at least one frame");
        if (decoded_b > accepted_n)
            check(1'b0, "decoded more frames than bytes were accepted");
        for (i = 0; i < decoded_b; i = i + 1) begin
            if (got_b[i] !== accepted[i]) begin
                $display("FAIL: frame %0d decoded %02x, host accepted %02x",
                         i, got_b[i], accepted[i]);
                errors = errors + 1;
            end
            if (got_a[i] !== got_b[i]) begin
                $display("FAIL: frame %0d differs between A and B: %02x vs %02x",
                         i, got_a[i], got_b[i]);
                errors = errors + 1;
            end
        end

        if (disturb) begin
            // Under the negative control the ONLY acceptable outcome is that the
            // differential noticed. Everything else is reported but does not
            // decide the verdict.
            if (diverged > 0)
                $display("PASS claude-live-swap-negctl: a deliberate channel 0 disturbance was detected (%0d divergent cycles)", diverged);
            else
                $display("FAIL claude-live-swap-negctl: a deliberate channel 0 disturbance went UNDETECTED, so the differential proves nothing");
            $finish;
        end

        if (errors == 0)
            $display({"PASS claude-live-swap: DEPTH=%0d USE_LATCHES=%0d, %0d frames on ",
                      "channel 0 bit-identical across a peer swap (%0d checks)"},
                     DEPTH, USE_LATCHES, decoded_b, checks);
        else
            $display("FAIL claude-live-swap: %0d error(s) in %0d checks", errors, checks);
        $finish;
    end

    initial begin
        #40000000;
        $display("FAIL claude-live-swap: timeout");
        $finish;
    end
endmodule
