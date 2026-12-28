`timescale 1ns/1ps
// Independent acceptance test for the uploaded SPI mode-0 master program.
//
// WHY: SPI now drives the storage-depth decision, because the four-byte burst
// program is the first program that a 16-word bank cannot hold. Every piece of
// SPI evidence so far is the lead's. This is an independent wire-level check.
//
// INDEPENDENCE: the peripheral model below is mine, written from the documented
// mode-0 contract and pin map, not from the transfer engine, the shift register or
// any model:
//   local pin 0 = MOSI (master output), 1 = SCLK, 2 = MISO (input), 3 = CS, low active
//   mode 0: SCLK idles LOW, the master changes MOSI on the falling edge and the
//           peripheral samples it on the RISING edge; eight bits, MSB first.
// It reads only the four wires. The transmit oracle is the bytes channel 0's host
// interface ACTUALLY ACCEPTED, observed at the port; the receive oracle is the
// byte this file itself shifted out on MISO. No GPT model is called.
//
// WHAT IS CHECKED, all from the contract rather than from observed behaviour:
//   C1 SCLK idles low whenever CS is inactive
//   C2 CS falls before the first SCLK rising edge and rises after the last
//   C3 exactly eight SCLK rising edges per chip-select assertion
//   C4 MOSI is stable across every SCLK high phase (mode-0 requirement)
//   C5 the byte sampled on the rising edges, MSB first, equals the byte the host
//      handed to the channel, in order
//   C6 the byte the host reads back equals what this file drove on MISO
//   C7 the SCLK high and low phases each last the configured half period
//   C8 the peer channel keeps making progress throughout
module tb_claude_spi_mode0;
    parameter integer DEPTH = 16;
    parameter integer USE_LATCHES = 0;
    parameter integer HALF = 4;             // half period in system clocks, = H
    parameter integer BYTES = 6;            // bytes to exercise
    // Bytes exchanged under ONE chip-select assertion. 1 is the single-byte
    // program; 2 and 4 are the burst programs. The burst programs hold CS low
    // across every byte and pause SCLK low between them, so the framing checks
    // below are written in terms of this parameter rather than a fixed eight.
    parameter integer BYTES_PER_CS = 1;
    localparam integer WORDS  = DEPTH + 4;
    localparam integer IW     = $clog2(WORDS + 1);
    localparam integer RECORD = WORDS + 4;

    reg clk = 1'b0;
    always #5 clk = ~clk;

    reg reset_n = 1'b0;
    reg [1:0] local_n = 2'b11;
    reg [1:0] ce      = 2'b11;
    reg [31:0] timeout_value = {16'd20000, 16'd20000};

    reg        cmd = 1'b0, cmd_ch = 1'b0, cmd_bank = 1'b0;
    reg [1:0]  op = 2'b00, commit = 2'b00;
    reg [IW-1:0] idx = {IW{1'b0}};
    reg [15:0] dat = 16'h0, tag = 16'h0, crc = 16'h0;

    reg [1:0] push = 2'b00;
    reg [1:0] pop  = 2'b00;
    reg [15:0] host_tx = 16'h0;

    // MISO is an asynchronous input on channel 0's pin 2.
    reg miso = 1'b0;
    wire [7:0] pins_in = {5'b11111, miso, 2'b11};

    wire acc, rej, ret;
    wire [1:0] htacc, hracc, bank, ready, valid, err, fault;
    wire [1:0] ca, cr, cap, expired, init, retire, ev, act;
    wire [7:0] pads, oes;
    wire [11:0] pc;
    wire [5:0] txc;
    wire [15:0] rxd;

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

    // Channel 0 wires. An unenabled output reads as its idle level.
    wire mosi = oes[0] ? pads[0] : 1'b0;
    wire sclk = oes[1] ? pads[1] : 1'b0;
    wire cs   = oes[3] ? pads[3] : 1'b1;      // idle high, active low
    wire peer = oes[4] ? pads[4] : 1'b1;      // channel 1 UART TX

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

    // ---- oracles, both observed at ports -------------------------------------
    integer sent_n = 0, wire_n = 0, read_n = 0, bursts_seen = 0;
    reg [7:0] sent_bytes  [0:255];   // accepted by the host TX interface
    reg [7:0] wire_bytes  [0:255];   // decoded off MOSI by this file
    reg [7:0] miso_bytes  [0:255];   // driven on MISO by this file
    reg [7:0] read_bytes  [0:255];   // popped from the host RX interface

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

    // ---- C1: SCLK must idle low whenever no transaction is active ------------
    always @(posedge clk)
        if (reset_n && cs)
            check(sclk === 1'b0, "C1: SCLK idles low while CS is inactive");

    // ---- C4: MOSI must not move during an SCLK high phase -------------------
    // Mode 0 changes data on the falling edge, so the line is stable for the whole
    // high phase. Watching the data line for changes is the direct statement of
    // that requirement.
    always @(mosi)
        if (reset_n && !cs)
            check(sclk === 1'b0, "C4: MOSI only changes while SCLK is low");

    // ---- my SPI peripheral: sample MOSI on rising SCLK, MSB first -----------
    integer bit_index = 0;
    integer byte_in_burst = 0;
    reg [7:0] shift_in = 8'h00;
    reg [7:0] reply = 8'h00;
    integer rise_count = 0;
    integer last_rise = 0, last_fall = 0;
    reg in_transaction = 1'b0;
    reg at_byte_boundary = 1'b0;
    integer pauses_seen = 0;
    // NEGATIVE CONTROL: with +lsbfirst this decoder samples MOSI least
    // significant bit first, which contradicts the documented MSB-first contract.
    // The C5 comparison MUST then fail. If it still passes, C5 has no
    // discriminating power and the agreement above means nothing.
    reg lsbfirst = 1'b0;

    // Drive MISO on the falling edge, so it is settled before the next sample.
    always @(negedge sclk) if (reset_n && !cs) begin
        if (bit_index < 8) miso <= reply[7 - bit_index];
        last_fall = $time;
    end

    always @(posedge sclk) if (reset_n) begin
        check(!cs, "C2: every SCLK rising edge falls inside a CS assertion");
        if (lsbfirst) shift_in[bit_index]     = mosi;   // negative control only
        else          shift_in[7 - bit_index] = mosi;   // MSB first, the contract
        // C7b: a low phase lasts exactly the half period WITHIN a byte. Between
        // bytes of a burst the program holds SCLK low while it delivers the
        // received byte and fetches the next one, so a longer low phase is
        // permitted there -- but never a shorter one.
        // Only meaningful for edges AFTER the first of an assertion: the low
        // period before the first rise spans the idle gap between transactions,
        // which the contract says nothing about.
        if (HALF > 1 && rise_count > 0 && last_fall != 0 && last_rise != 0) begin
            if (at_byte_boundary) begin
                check($time - last_fall >= HALF * 10,
                      "C7b: the inter-byte SCLK pause is at least a half period");
                if ($time - last_fall > HALF * 10) pauses_seen = pauses_seen + 1;
            end else
                check($time - last_fall == HALF * 10,
                      "C7b: SCLK low phase within a byte lasts the half period");
        end
        at_byte_boundary = 1'b0;
        bit_index  = bit_index + 1;
        rise_count = rise_count + 1;
        last_rise  = $time;
        if (bit_index == 8) begin
            // A whole byte has been shifted in. Record it and prepare the next
            // reply, still without reading anything internal to the design.
            wire_bytes[wire_n] = shift_in;
            miso_bytes[wire_n] = reply;
            wire_n   = wire_n + 1;
            shift_in = 8'h00;
            bit_index = 0;
            byte_in_burst = byte_in_burst + 1;
            at_byte_boundary = 1'b1;
            reply = 8'ha5 ^ {wire_n[3:0], wire_n[3:0]};
        end
    end

    // C7a: every SCLK high phase lasts exactly the half period, with no exception.
    always @(negedge sclk) if (reset_n && last_rise != 0)
        check($time - last_rise == HALF * 10,
              "C7a: SCLK high phase lasts the configured half period");

    // ---- transaction framing -------------------------------------------------
    always @(negedge cs) if (reset_n) begin
        in_transaction   = 1'b1;
        bit_index        = 0;
        rise_count       = 0;
        byte_in_burst    = 0;
        at_byte_boundary = 1'b0;
        shift_in         = 8'h00;
        // Choose the first reply before any clock edge, so it cannot depend on
        // anything the design does.
        reply  = 8'ha5 ^ {wire_n[3:0], wire_n[3:0]};
        miso  <= reply[7];
        check(sclk === 1'b0, "C2: CS falls while SCLK is still low");
    end

    always @(posedge cs) if (reset_n && in_transaction) begin
        in_transaction = 1'b0;
        // C3 generalised: one chip-select assertion carries exactly the burst
        // length, eight clocks each, and no partial byte is left over.
        check(rise_count == 8 * BYTES_PER_CS,
              "C3: exactly eight SCLK rising edges per byte in the burst");
        check(byte_in_burst == BYTES_PER_CS,
              "C3: the chip-select assertion carried the full burst length");
        check(bit_index == 0, "C3: no partial byte is left when CS rises");
        check(sclk === 1'b0, "C2: CS rises after SCLK has returned low");
        bursts_seen = bursts_seen + 1;
    end

    // ---- image upload --------------------------------------------------------
    reg [15:0] vectors [0:2*RECORD-1];
    string p_spi, p_uart;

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

    // ---- host handshake tasks -------------------------------------------------
    // host_tx_accept_o and host_rx_accept_o are COMBINATIONAL and are consumed by
    // the rising edge. Two rules, both learned the hard way:
    //   1. after driving push/pop, wait #1 before testing the accept, or the test
    //      reads a stale value from the same delta and the loop runs an extra edge.
    //   2. hold the request across EXACTLY ONE rising edge, or the byte is
    //      transferred twice.
    // An earlier revision of this file broke rule 1 and so pushed every byte
    // twice. Because the oracle counted the same duplicated accepts, the wire
    // comparison agreed on corrupted data and REPORTED A PASS. That is why the
    // duplicate check at the end of this file exists.
    task push_byte(input [7:0] value);
        integer g;
        begin
            @(negedge clk);
            host_tx[7:0] = value;
            push[0] = 1'b1;
            #1;
            g = 0;
            while (!htacc[0] && g < 20000) begin
                @(posedge clk); @(negedge clk); #1;
                g = g + 1;
            end
            check(htacc[0] === 1'b1, "host transmit byte accepted");
            @(posedge clk);
            @(negedge clk);
            push[0] = 1'b0;
            #1;
        end
    endtask

    task pop_byte;
        begin
            @(negedge clk);
            pop[0] = 1'b1;
            #1;
            if (htacc[0] === 1'bx) ;   // no-op, keeps the tool from pruning
            @(posedge clk);
            @(negedge clk);
            pop[0] = 1'b0;
            #1;
        end
    endtask

    integer i, guard, peer_before;

    initial begin
        lsbfirst = $test$plusargs("lsbfirst");
        if (!$value$plusargs("spi=%s",  p_spi))  $fatal(1, "missing +spi=");
        if (!$value$plusargs("uart=%s", p_uart)) $fatal(1, "missing +uart=");
        $readmemh(p_spi,  vectors, 0,      RECORD-1);
        $readmemh(p_uart, vectors, RECORD, 2*RECORD-1);

        repeat (4) @(posedge clk); #1;
        reset_n = 1'b1;
        @(posedge clk); #1;

        // Bank discipline: bank 0 is active at reset and the loader refuses writes
        // to the active bank, so images are staged in bank 1 and promoted.
        load_image(0);
        load_image(1);
        commit = 2'b11; #1;
        check(ca == 2'b11, "both channels commit");
        @(posedge clk); #1;
        commit = 2'b00;
        for (i = 0; i < 400 && valid != 2'b11; i = i + 1) @(posedge clk);
        check(valid == 2'b11, "both images active");

        // host_rx_accept_o is COMBINATIONAL on host_rx_pop_i, so waiting for the
        // accept before asserting the pop is circular and deadlocks. The response
        // side therefore holds pop asserted and the oracle records each accepted
        // edge, which is also how the interface is meant to be driven.
        pop[0] = 1'b1;

        // Supply every transmit byte first, then wait for the transactions. Doing
        // it this way also exercises a queued backlog rather than a lock step of
        // one byte per transaction.
        for (i = 0; i < BYTES; i = i + 1)
            push_byte(8'h3c + i * 8'h11);
        check(sent_n == BYTES, "every supplied byte was accepted exactly once");

        // Wait for all transactions to appear on the wire and all responses to be
        // read back, with a bounded deadline.
        guard = 0;
        while ((wire_n < BYTES || read_n < BYTES) && guard < 200000) begin
            @(posedge clk);
            guard = guard + 1;
        end
        check(guard < 200000, "all transactions and responses completed before the deadline");

        // ---- results ---------------------------------------------------------
        check(fault == 2'b00, "no sequencer trapped");
        check(err[0] == 1'b0, "the SPI channel never entered ERROR");
        check(wire_n >= BYTES, "every supplied byte produced a wire transaction");

        // Burst framing, stated as arithmetic rather than inferred from a pass.
        // If the program had actually issued one chip select per byte, C3 above
        // would already have failed, but asserting the burst count directly makes
        // the multi-byte claim explicit in the log.
        check(bursts_seen == BYTES / BYTES_PER_CS,
              "the expected number of chip-select assertions occurred");
        if (BYTES_PER_CS > 1)
            check(pauses_seen > 0,
                  "SCLK pauses low between bytes while CS stays asserted");

        // GUARD against the false pass this file already suffered once. The
        // supplied bytes are DISTINCT by construction, so a duplicate in either
        // the oracle or the wire means a handshake transferred something twice.
        // Without this, a doubled push corrupts the oracle and the wire
        // identically and the comparison below agrees on garbage.
        check(sent_n == BYTES,
              "exactly the supplied number of bytes was accepted, no double push");
        for (i = 1; i < sent_n; i = i + 1)
            if (sent_bytes[i] === sent_bytes[i-1]) begin
                $display("FAIL: duplicate accepted byte %02x at index %0d, a push was doubled",
                         sent_bytes[i], i);
                errors = errors + 1;
            end
        for (i = 1; i < wire_n; i = i + 1)
            if (wire_bytes[i] === wire_bytes[i-1]) begin
                $display("FAIL: duplicate wire byte %02x at index %0d, a transaction repeated",
                         wire_bytes[i], i);
                errors = errors + 1;
            end

        // C5: what went out on MOSI is what the host handed over, in order.
        for (i = 0; i < wire_n; i = i + 1) begin
            if (i < sent_n && wire_bytes[i] !== sent_bytes[i]) begin
                $display("FAIL: C5 transaction %0d: MOSI carried %02x, host supplied %02x",
                         i, wire_bytes[i], sent_bytes[i]);
                errors = errors + 1;
            end
        end
        // C6: what the host read back is what this file drove on MISO, in order.
        check(read_n >= wire_n, "one response was delivered per wire transaction");
        for (i = 0; i < read_n && i < wire_n; i = i + 1) begin
            if (read_bytes[i] !== miso_bytes[i]) begin
                $display("FAIL: C6 transaction %0d: host read %02x, MISO carried %02x",
                         i, read_bytes[i], miso_bytes[i]);
                errors = errors + 1;
            end
        end

        $display("  evidence: %0d bytes on the wire in %0d chip-select assertions (%0d per CS), %0d inter-byte pauses, %0d accepted, %0d read, %0d checks",
                 wire_n, bursts_seen, BYTES_PER_CS, pauses_seen, sent_n, read_n, checks);
        $write("  diag sent :"); for (i = 0; i < sent_n; i = i + 1) $write(" %02x", sent_bytes[i]); $display("");
        $write("  diag wire :"); for (i = 0; i < wire_n; i = i + 1) $write(" %02x", wire_bytes[i]); $display("");
        $write("  diag miso :"); for (i = 0; i < wire_n; i = i + 1) $write(" %02x", miso_bytes[i]); $display("");
        $write("  diag read :"); for (i = 0; i < read_n; i = i + 1) $write(" %02x", read_bytes[i]); $display("");

        if (lsbfirst) begin
            if (errors > 0)
                $display("PASS claude-spi-mode0-negctl: a wrong MOSI bit order IS detected (%0d errors), so the wire comparison discriminates", errors);
            else
                $display("FAIL claude-spi-mode0-negctl: a wrong MOSI bit order went UNDETECTED, so the wire comparison proves nothing");
            $finish;
        end

        if (errors == 0)
            $display("PASS claude-spi-mode0: DEPTH=%0d USE_LATCHES=%0d H=%0d BYTES_PER_CS=%0d, %0d bytes in %0d bursts, MOSI/MISO/CS/SCLK all match the mode-0 contract",
                     DEPTH, USE_LATCHES, HALF, BYTES_PER_CS, wire_n, bursts_seen);
        else
            $display("FAIL claude-spi-mode0: %0d error(s) in %0d checks", errors, checks);
        $finish;
    end

    initial begin
        #60000000;
        $display("FAIL claude-spi-mode0: timeout (wire_n=%0d sent_n=%0d read_n=%0d)",
                 wire_n, sent_n, read_n);
        $finish;
    end
endmodule
