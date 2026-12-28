`timescale 1ns/1ps
// Independent acceptance test for the uploaded I2C write-address probe.
//
// WHY: the I2C handoff asks Claude to "supply an independent resolved-bus decoder
// and verify stretching, response-before-STOP, reset recovery assumptions and STOP
// ownership through stored execution". This is that decoder.
//
// WHAT MAKES IT A RESOLVED BUS, AND WHY THAT MATTERS
// -------------------------------------------------
// I2C is open drain with pull-ups: every participant may only pull a line LOW or
// release it, and the line reads high only when nobody is pulling. This file models
// that explicitly. Both lines are the AND of the master's drive, this file's drive,
// and the pull-up, and the RESOLVED value is fed back into the design's own input
// pins. So the design is not reading back what it drove; it is reading the bus.
//
// That closed loop is what makes clock stretching and acknowledgement testable at
// all: this file can hold SCL low and the master must wait, and it can pull SDA low
// in the acknowledge slot and the master must report an ACK.
//
// Pin map, from the handoff: local pin 0 = SDA, pin 1 = SCL. Channel 0 drives
// pin_data_o[3:0] / pin_oe_o[3:0] and reads asynchronous_pins_i[3:0].
//
// INDEPENDENCE: the decoder below is written from the documented contract and from
// NXP UM10204 (data validity, START/STOP, acknowledge, clock stretching), which the
// handoff cites. It reads the two bus wires and the host queue ports, and nothing
// internal. The transmit oracle is the address byte the host interface ACTUALLY
// ACCEPTED; the acknowledge oracle is the bit this file itself chose to drive. No
// GPT model is called.
module tb_claude_i2c_probe;
    parameter integer DEPTH = 48;            // the probe is 43 words: depth 48 only
    parameter integer USE_LATCHES = 0;
    parameter integer HALF = 8;              // H, the configured half period (>= 8)
    parameter integer PROBES = 4;            // address probes to run
    parameter integer STRETCH = 0;           // clocks this file holds SCL low per bit
    localparam integer WORDS  = DEPTH + 4;
    localparam integer IW     = $clog2(WORDS + 1);
    localparam integer RECORD = WORDS + 4;

    reg clk = 1'b0;
    always #5 clk = ~clk;

    reg reset_n = 1'b0;
    reg [1:0] local_n = 2'b11;
    reg [1:0] ce      = 2'b11;
    reg [31:0] timeout_value = {16'd60000, 16'd60000};

    reg        cmd = 1'b0, cmd_ch = 1'b0, cmd_bank = 1'b0;
    reg [1:0]  op = 2'b00, commit = 2'b00;
    reg [IW-1:0] idx = {IW{1'b0}};
    reg [15:0] dat = 16'h0, tag = 16'h0, crc = 16'h0;

    reg [1:0] push = 2'b00;
    reg [1:0] pop  = 2'b11;                  // responses are drained continuously
    reg [15:0] host_tx = 16'h0;

    wire acc, rej, ret;
    wire [1:0] htacc, hracc, bank, ready, valid, err, fault;
    wire [1:0] ca, cr, cap, expired, init, retire, ev, act;
    wire [7:0] pads, oes;
    wire [11:0] pc;
    wire [5:0] txc;
    wire [15:0] rxd;

    // ---- the resolved bus ----------------------------------------------------
    // The master may only pull low: it drives a line low when its output enable is
    // set and its data bit is zero. I1 below asserts it never tries to drive high.
    wire m_sda_low = oes[0] && !pads[0];
    wire m_scl_low = oes[1] && !pads[1];
    reg  s_sda_low = 1'b0;                   // this file pulling SDA low (ACK)
    reg  s_scl_low = 1'b0;                   // this file pulling SCL low (stretch)
    wire sda = !(m_sda_low || s_sda_low);    // pull-up resolution
    wire scl = !(m_scl_low || s_scl_low);

    // NEGATIVE CONTROL. With +breakbus the design is fed its OWN drive instead of
    // the resolved bus, so this file's pull-downs become invisible to it. The
    // acknowledge slot then reads a released line as high and every probe must
    // report NACK, and clock stretching stops having any effect. That run MUST
    // fail. If it passed, the resolved-bus loop would not be load-bearing and the
    // agreement in the normal run would prove nothing about the bus.
    reg breakbus = 1'b0;
    // A SECOND, SCL-SPECIFIC control. The broken-bus control above hides this file's
    // SDA pull-down as well as its SCL hold, so it can fail purely on the
    // acknowledge and say nothing about stretching. With +breakscl the design sees
    // the resolved SDA but its OWN SCL, so acknowledgement still works and only the
    // stretch becomes invisible: the controller advances on its own timeline while
    // this decoder sees the stretched edges, and the two disagree. That run must
    // fail whenever stretching is actually happening.
    reg breakscl = 1'b0;

    // Feed the RESOLVED bus back to the design. Channel 0 pins 0 and 1 are the bus;
    // the rest idle high.
    wire ctl_sda = oes[0] ? pads[0] : 1'b1;   // master drive only, pull-up elsewhere
    wire ctl_scl = oes[1] ? pads[1] : 1'b1;
    wire [7:0] pins_in = breakbus ? {4'b1111, 2'b11, ctl_scl, ctl_sda}
                       : breakscl ? {4'b1111, 2'b11, ctl_scl, sda}
                                  : {4'b1111, 2'b11, scl,     sda};

    pe_programmable_proto #(.DEPTH(DEPTH), .USE_LATCHES(USE_LATCHES)) dut (.commit_keep_i(1'b0), 
        .clk_i(clk), .reset_n_i(reset_n), .channel_reset_n_i(local_n), .execution_enable_i(ce),
        .command_i(cmd), .command_channel_i(cmd_ch), .command_bank_i(cmd_bank),
        .operation_i(op), .index_i(idx), .data_i(dat), .tag_i(tag), .crc_i(crc),
        .load_accept_o(acc), .load_reject_o(rej), .load_retry_o(ret),
        .commit_i(commit), .timeout_i(timeout_value), .flush_i(4'b0),
        .host_tx_push_i(push), .host_rx_pop_i(pop),
        .host_tx_data_i(host_tx), .host_tx_accept_o(htacc), .host_tx_retry_o(),
        .host_rx_accept_o(hracc), .host_rx_retry_o(), .host_rx_data_o(rxd),
        .asynchronous_pins_i(pins_in), .pin_data_o(pads), .pin_oe_o(oes),
        .bank_o(bank), .ready_o(ready), .valid_o(valid), .error_o(err),
        .seq_fault_o(fault), .commit_accept_o(ca), .commit_reject_o(cr),
        .capture_o(cap), .timeout_o(expired), .initialize_o(init), .retire_o(retire),
        .pc_o(pc), .event_o(ev), .runtime_active_o(act), .tx_count_o(txc),
        .rx_drop_o(), .rx_overflow_o()
    );

    integer errors = 0, checks = 0;
    task check(input cond, input [511:0] name);
        begin
            checks = checks + 1;
            if (!cond) begin
                errors = errors + 1;
                $display("FAIL: %0s (t=%0t)", name, $time);
            end
        end
    endtask

    // ---- I1: the master must never drive either bus line high ---------------
    // The single most important invariant for a shared open-drain bus: a
    // controller that actively drives high can contend with another controller or
    // with a stretching target and damage the bus.
    always @(posedge clk) if (reset_n) begin
        if (oes[0]) check(pads[0] === 1'b0, "I1: SDA is only ever pulled low, never driven high");
        if (oes[1]) check(pads[1] === 1'b0, "I1: SCL is only ever pulled low, never driven high");
    end

    // ---- oracles -------------------------------------------------------------
    integer sent_n = 0, read_n = 0, wire_n = 0;
    reg [7:0] sent_bytes [0:63];   // accepted by the host TX interface
    reg [7:0] wire_bytes [0:63];   // decoded off SDA by this file
    reg       ack_driven [0:63];   // what this file drove in the ACK slot (0 = ACK)
    reg [7:0] read_bytes [0:63];   // popped from the host RX interface

    always @(posedge clk) if (reset_n) begin
        if (htacc[0] && push[0]) begin
            sent_bytes[sent_n] = host_tx[7:0];
            sent_n = sent_n + 1;
        end
        if (hracc[0] && pop[0]) begin
            read_bytes[read_n] = rxd[7:0];
            read_n = read_n + 1;
        end
    end

    // ---- START and STOP detection, per UM10204 ------------------------------
    // START: SDA falls while SCL is high. STOP: SDA rises while SCL is high.
    integer starts = 0, stops = 0;
    reg in_frame = 1'b0;
    reg [7:0] shift_in = 8'h00;
    integer bit_count = 0;
    reg in_ack = 1'b0;
    reg this_ack = 1'b0;
    integer stretches = 0;

    always @(negedge sda) if (reset_n && scl) begin
        starts   = starts + 1;
        in_frame = 1'b1;
        bit_count = 0;
        shift_in  = 8'h00;
        in_ack    = 1'b0;
    end

    always @(posedge sda) if (reset_n && scl && in_frame) begin
        stops    = stops + 1;
        in_frame = 1'b0;
        // I5: a STOP must not truncate a byte. Per UM10204 the controller sets up a
        // STOP by pulling SDA low while SCL is low, raising SCL, then releasing SDA.
        // That sequence necessarily puts ONE rising edge between the acknowledge and
        // the STOP, and a decoder cannot tell it from the first bit of a new byte
        // until the SDA rise resolves it. So one pending bit is expected, and it
        // must be the low level of the setup; two to seven pending bits would mean a
        // genuinely truncated address byte.
        check(bit_count <= 1, "I5: STOP does not truncate an address byte");
        if (bit_count == 1)
            check(shift_in[7] === 1'b0,
                  "I5: the single pending bit before STOP is the low SDA setup level");
    end

    // ---- data capture on the rising clock edge ------------------------------
    // UM10204: data is valid while SCL is high, so the level at the rising edge is
    // the bit. Eight address bits MSB first, then the acknowledge slot.
    // Nine clocks per byte: eight data bits then the acknowledge slot. bit_count
    // deliberately RESTS AT 8 after the last data bit so the following rising edge
    // is recognised as the acknowledge clock. An earlier revision reset it to 0
    // there, so the acknowledge clock was captured as the first bit of a new byte,
    // in_ack was mismanaged, and this file never released its ACK pull-down --
    // leaving SDA low forever, which blocked the master and produced zero STOPs.
    always @(posedge scl) if (reset_n && in_frame) begin
        if (bit_count < 8) begin
            shift_in[7 - bit_count] = sda;    // MSB first
            bit_count = bit_count + 1;
            if (bit_count == 8) begin
                wire_bytes[wire_n] = shift_in;
                ack_driven[wire_n] = this_ack;
                wire_n = wire_n + 1;
                in_ack = 1'b1;                // the NEXT rising edge is the ACK
            end
        end else begin
            // This rising edge is the acknowledge clock. The master samples SDA
            // during this high phase, which still carries the pull-down set on the
            // preceding falling edge; release happens on the next falling edge.
            in_ack    = 1'b0;
            bit_count = 0;
        end
    end

    // ---- this file's acknowledge, and optional clock stretching -------------
    // The acknowledge is driven on the falling edge that opens the ACK slot and
    // released on the falling edge that closes it, so SDA is stable whenever SCL is
    // high, which is what I4 checks.
    always @(negedge scl) if (reset_n) begin
        if (in_ack) s_sda_low <= ~this_ack;   // this_ack==0 means ACK, so pull low
        else        s_sda_low <= 1'b0;
    end

    // Hold SCL low for STRETCH clocks from each falling edge. The controller is
    // itself holding SCL low at that moment, so only the part of the hold that
    // extends PAST the controller's own release actually stretches anything.
    //
    // CORRECTION, 30 September. An earlier revision counted one "stretch" per hold
    // and reported forty of them at STRETCH=6, which I described as stretching
    // acceptance. The lead reproduced the run and found **zero** clocks held after
    // the controller released SCL: with H=8 the controller's own low phase is longer
    // than a 6-clock hold, so the hold expired first and stretched nothing. The
    // counter was measuring my own action rather than its effect, which made the
    // claim vacuous. It now counts only clocks where this file holds SCL low WHILE
    // the controller has released it, and the test fails if that count is zero when
    // stretching was requested.
    integer sc;
    initial if (STRETCH > 0) forever begin
        @(negedge scl);
        if (reset_n && in_frame) begin
            s_scl_low = 1'b1;
            for (sc = 0; sc < STRETCH; sc = sc + 1) @(posedge clk);
            s_scl_low = 1'b0;
            stretches = stretches + 1;
        end
    end

    // The real measurement: the controller has let go, and the line is still low
    // only because this file is holding it.
    integer stretch_clocks = 0;
    always @(posedge clk)
        if (reset_n && s_scl_low && !m_scl_low) stretch_clocks = stretch_clocks + 1;

    // ---- I4: SDA must be stable across every SCL high phase -----------------
    // Any transition while SCL is high is a START or a STOP by definition, so a
    // data-line change during a high phase inside a byte is a protocol violation.
    always @(sda) if (reset_n && scl && in_frame && bit_count != 0)
        check(1'b0, "I4: SDA changed while SCL was high inside a byte");

    // ---- image upload --------------------------------------------------------
    reg [15:0] vectors [0:2*RECORD-1];
    string p_i2c, p_peer;

    task send_word(input integer id, input [1:0] operation, input integer address,
                   input [15:0] value);
        begin
            cmd_ch   = vectors[id*RECORD + 0][0];
            cmd_bank = vectors[id*RECORD + 1][0];
            tag      = vectors[id*RECORD + 2];
            crc      = vectors[id*RECORD + 3];
            op = operation; idx = address[IW-1:0]; dat = value; cmd = 1'b1;
            #1;
            check(acc && !rej && !ret, "image load command accepted");
            @(posedge clk); #1;
            cmd = 1'b0;
            @(posedge clk); #1;   // the store takes no new word while one is settling
        end
    endtask

    task load_image(input integer id);
        integer i;
        begin
            send_word(id, 2'd0, 0, 16'h0);
            for (i = 0; i < WORDS; i = i + 1)
                send_word(id, 2'd1, i, vectors[id*RECORD + 4 + i]);
            send_word(id, 2'd2, 0, 16'h0);
        end
    endtask

    // host_tx_accept_o is combinational and consumed by the rising edge: settle
    // before testing it, and hold the request across exactly one edge.
    task push_byte(input [7:0] value);
        integer g;
        begin
            @(negedge clk);
            host_tx[7:0] = value;
            push[0] = 1'b1;
            #1;
            g = 0;
            while (!htacc[0] && g < 200000) begin
                @(posedge clk); @(negedge clk); #1;
                g = g + 1;
            end
            check(htacc[0] === 1'b1, "host address byte accepted");
            @(posedge clk);
            @(negedge clk);
            push[0] = 1'b0;
            #1;
        end
    endtask

    integer i, guard;

    // The expected response for probe i: 0 for ACK, 1 for NACK, per the handoff.
    function [7:0] miso_ack_expect(input integer i);
        miso_ack_expect = {7'b0, ack_driven[i]};
    endfunction
    // A negative control has established what it needs as soon as the checks
    // have fired. Continuing through the remaining guard loops added 16 ms of
    // simulated time against 19.5 us for the normal run, which dominated the
    // suite wall clock for no extra information.
    task abort_if_control_satisfied;
        begin
            if ((breakbus || breakscl) && errors > 0) begin
                $display("  control arm satisfied after %0d error(s); stopping early", errors);
                if (breakscl)
                    $display("PASS claude-i2c-probe-sclctl: hiding only the SCL hold IS detected (%0d errors), so the stretch is load-bearing", errors);
                else
                    $display("PASS claude-i2c-probe-negctl: breaking the resolved bus IS detected (%0d errors), so the bus loop is load-bearing", errors);
                $finish;
            end
        end
    endtask
    initial begin
        breakbus = $test$plusargs("breakbus");
        breakscl = $test$plusargs("breakscl");
        if (!$value$plusargs("i2c=%s",  p_i2c))  $fatal(1, "missing +i2c=");
        if (!$value$plusargs("peer=%s", p_peer)) $fatal(1, "missing +peer=");
        $readmemh(p_i2c,  vectors, 0,      RECORD-1);
        $readmemh(p_peer, vectors, RECORD, 2*RECORD-1);

        repeat (4) @(posedge clk); #1;
        reset_n = 1'b1;
        @(posedge clk); #1;

        // Bank discipline: bank 0 is active at reset and the loader refuses writes
        // to the active bank, so images stage in bank 1 and are promoted by commit.
        load_image(0);
        load_image(1);
        commit = 2'b11; #1;
        check(ca == 2'b11, "both channels commit");
        @(posedge clk); #1;
        commit = 2'b00;
        for (i = 0; i < 600 && valid != 2'b11; i = i + 1) @(posedge clk);
        check(valid == 2'b11, "both images active");

        // Probe a set of ordinary 7-bit addresses, alternating ACK and NACK so both
        // response paths are exercised. The host supplies (address << 1).
        for (i = 0; i < PROBES; i = i + 1) begin
            this_ack = i[0];                       // 0 = ACK, 1 = NACK, alternating
            push_byte(8'h10 + (i << 1));           // even write address
            guard = 0;
            while (wire_n <= i && guard < 400000) begin @(posedge clk); guard = guard + 1; end
            check(wire_n > i, "a bus transaction appeared for each supplied address");
            // Let the frame finish, including STOP.
            guard = 0;
            while (stops <= i && guard < 400000) begin @(posedge clk); guard = guard + 1; end
            check(stops > i, "each transaction reached a STOP");
            // Compare this probe's response here rather than only in the summary.
            // It localises a failure to the probe that caused it, and it lets a
            // negative control stop at the first disagreement instead of running
            // every probe first: under +breakbus the transaction still COMPLETES
            // and only the acknowledgement reads wrong, so a per-transaction abort
            // that looked at framing alone never fired.
            if (read_n > i && i < wire_n)
                if (read_bytes[i] !== miso_ack_expect(i)) begin
                    $display("FAIL: probe %0d: host read %02x, this file drove %0s",
                             i, read_bytes[i], ack_driven[i] ? "NACK" : "ACK");
                    errors = errors + 1;
                end
            abort_if_control_satisfied;
        end

        // Drain remaining responses.
        guard = 0;
        while (read_n < wire_n && guard < 200000) begin @(posedge clk); guard = guard + 1; end

        // ---- results ---------------------------------------------------------
        check(fault == 2'b00, "no sequencer trapped");
        check(err[0] == 1'b0, "the I2C channel never entered ERROR");
        check(starts >= PROBES, "a START was seen for every probe");
        check(stops  >= PROBES, "a STOP was seen for every probe");
        check(wire_n >= PROBES, "an address byte was decoded for every probe");

        // I6: the address on the wire is the byte the host supplied, in order.
        for (i = 0; i < wire_n; i = i + 1)
            if (i < sent_n && wire_bytes[i] !== sent_bytes[i]) begin
                $display("FAIL: I6 probe %0d: SDA carried %02x, host supplied %02x",
                         i, wire_bytes[i], sent_bytes[i]);
                errors = errors + 1;
            end

        // I7: the response reports this file's acknowledge, 0 for ACK and 1 for
        // NACK, per the handoff.
        check(read_n >= wire_n, "one response was delivered per transaction");
        for (i = 0; i < read_n && i < wire_n; i = i + 1)
            if (read_bytes[i] !== {7'b0, ack_driven[i]}) begin
                $display("FAIL: I7 probe %0d: host read %02x, this file drove %0s",
                         i, read_bytes[i], ack_driven[i] ? "NACK" : "ACK");
                errors = errors + 1;
            end

        $display({"  evidence: %0d starts, %0d stops, %0d address bytes, %0d responses, ",
                  "%0d stretch holds of which %0d clocks held past the controller release, ",
                  "%0d checks"},
                 starts, stops, wire_n, read_n, stretches, stretch_clocks, checks);

        if (STRETCH > 0 && !breakscl && !breakbus)
            check(stretch_clocks > 0,
                  "clock stretching actually extended SCL past the controller release");

        if (breakscl) begin
            if (errors > 0)
                $display("PASS claude-i2c-probe-sclctl: hiding only the SCL hold IS detected (%0d errors), so the stretch is load-bearing", errors);
            else
                $display("FAIL claude-i2c-probe-sclctl: hiding the SCL hold went UNDETECTED, so no stretching claim is supported");
            $finish;
        end

        if (breakbus) begin
            // Under the control the ONLY acceptable outcome is that the checks
            // noticed the bus was no longer resolved.
            if (errors > 0)
                $display("PASS claude-i2c-probe-negctl: breaking the resolved bus IS detected (%0d errors), so the bus loop is load-bearing", errors);
            else
                $display("FAIL claude-i2c-probe-negctl: breaking the resolved bus went UNDETECTED, so this test proves nothing about the bus");
            $finish;
        end

        if (errors == 0)
            $display("PASS claude-i2c-probe: DEPTH=%0d USE_LATCHES=%0d H=%0d STRETCH=%0d, %0d probes on a resolved open-drain bus",
                     DEPTH, USE_LATCHES, HALF, STRETCH, wire_n);
        else
            $display("FAIL claude-i2c-probe: %0d error(s) in %0d checks", errors, checks);
        $finish;
    end

    initial begin
        #200000000;
        $display("FAIL claude-i2c-probe: timeout (starts=%0d stops=%0d bytes=%0d reads=%0d)",
                 starts, stops, wire_n, read_n);
        $finish;
    end
endmodule
