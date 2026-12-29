`timescale 1ns/1ps
// Independent acceptance test for the uploaded host-paced multi-byte I2C READ.
//
// WHY: the multiread handoff asks for "independent multi-byte acceptance ... every
// intermediate ACK, final NACK, no premature STOP, data order, host/RX stalls and
// pending replacement".
//
// WHAT IS DIFFERENT FROM THE WRITE TEST
// -------------------------------------
// The roles invert. For the address byte the controller transmits and this file
// acknowledges, exactly as in the write test. For every DATA byte this file is the
// transmitter: it drives the eight bits on SDA and the CONTROLLER drives the
// acknowledge. So the acknowledge checks run the other way round, and they are the
// heart of the multi-byte contract:
//   every intermediate data byte must be ACKed by the controller (SDA pulled low)
//   the final data byte must be NACKed (SDA released) and followed by a STOP
// A controller that ACKed the last byte, or NACKed an intermediate one, would be
// terminating the transaction in the wrong place.
//
// HOST PROTOCOL, from the handoff contract:
//   push (address << 1) | 1
//   read the address-status response, format ((request << 1) & 0xfe) | nack
//   address NACK ends the transaction, consuming no data token
//   otherwise, before EACH data byte push one token:
//     0 = receive this byte and ACK it, then wait for another token
//     1 = receive this byte, NACK it and generate STOP
//   each token returns one unmodified data byte
//
// The bus is the same resolved open-drain model as the probe and write tests: both
// lines are the AND of all drivers with a pull-up, and the resolved value is fed
// back into the design's own input pins.
//
// INDEPENDENCE: the target data is chosen here from a seed, not read from anything
// the design produces, so the host readback is checked against a value this file
// decided. No GPT model is called.
module tb_claude_i2c_read;
    parameter integer DEPTH = 48;
    parameter integer USE_LATCHES = 0;
    parameter integer HALF = 8;
    // The 112-address sweep is on by default, because closing the breadth gap is the
    // point of it. It is a parameter so a slow host can drop it without editing the
    // stimulus, and the report says plainly when it was last run with it on.
    parameter integer ADDR_SWEEP = 1;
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
    reg [1:0] pop  = 2'b11;
    reg [15:0] host_tx = 16'h0;

    wire acc, rej, ret;
    wire [1:0] htacc, hracc, bank, ready, valid, err, fault;
    wire [1:0] ca, cr, cap, expired, init, retire, ev, act;
    wire [7:0] pads, oes;
    wire [11:0] pc;
    wire [5:0] txc;
    wire [15:0] rxd;

    // ---- the resolved bus ----------------------------------------------------
    wire m_sda_low = oes[0] && !pads[0];
    wire m_scl_low = oes[1] && !pads[1];
    reg  s_sda_low = 1'b0;                   // this file pulling SDA low
    wire sda = !(m_sda_low || s_sda_low);
    wire scl = !m_scl_low;

    reg breakbus = 1'b0;
    wire ctl_sda = oes[0] ? pads[0] : 1'b1;
    wire ctl_scl = oes[1] ? pads[1] : 1'b1;
    wire [7:0] pins_in = breakbus ? {4'b1111, 2'b11, ctl_scl, ctl_sda}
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

    // ---- R1: the controller never drives either line high -------------------
    always @(posedge clk) if (reset_n) begin
        if (oes[0]) check(pads[0] === 1'b0, "R1: SDA is only ever pulled low, never driven high");
        if (oes[1]) check(pads[1] === 1'b0, "R1: SCL is only ever pulled low, never driven high");
    end

    // ---- host-side oracles ---------------------------------------------------
    integer read_n = 0;
    // One entry per host response. The breadth sweeps produce 271; overflowing this
    // buffer reads back as x and looks like a design fault, so the bound is checked.
    localparam integer MAX_READS = 1024;
    reg [7:0] read_bytes [0:MAX_READS-1];
    always @(posedge clk) if (reset_n && hracc[0] && pop[0]) begin
        read_bytes[read_n] = rxd[7:0];
        read_n = read_n + 1;
    end

    // ---- bus decoder ---------------------------------------------------------
    // Phase 0 = address byte (controller transmits, this file acknowledges).
    // Phase 1 = data byte    (this file transmits, controller acknowledges).
    localparam integer PH_ADDR = 0, PH_DATA = 1;
    integer phase = PH_ADDR;
    integer starts = 0, stops = 0;
    reg in_frame = 1'b0;
    integer bit_count = 0;
    reg in_ack = 1'b0;
    reg [7:0] shift_in = 8'h00;

    reg       addr_ack = 1'b0;               // this file's address acknowledgement
    reg [7:0] tx_byte  = 8'h00;              // the data byte this file is sending
    integer   data_sent = 0;                 // data bytes placed on the wire
    integer   acks_seen = 0, nacks_seen = 0; // controller acknowledgements observed
    reg [7:0] addr_on_wire = 8'h00;
    integer   addr_bytes = 0;
    reg       last_expected = 1'b0;          // is the byte in flight the final one
    // True only while a data byte is actually being transmitted by this file.
    // Without it, the falling edge after a byte's acknowledge slot starts driving
    // the NEXT byte's bit 7 even when no further token has been sent. For a byte
    // whose bit 7 is zero that means holding SDA low forever, which blocks the
    // STOP entirely: the controller releases SDA but the line never rises. That
    // is what stalled the first version of this test after one successful byte.
    reg       sending = 1'b0;
    integer   premature_stops = 0;
    reg [7:0] sent_data [0:MAX_READS-1];

    always @(negedge sda) if (reset_n && scl) begin
        starts    = starts + 1;
        in_frame  = 1'b1;
        phase     = PH_ADDR;
        bit_count = 0;
        shift_in  = 8'h00;
        in_ack    = 1'b0;
    end

    always @(posedge sda) if (reset_n && scl && in_frame) begin
        stops    = stops + 1;
        in_frame = 1'b0;
        check(bit_count <= 1, "R5: STOP does not truncate a byte");
        // R6: a STOP must only follow the FINAL byte, i.e. one this file was told
        // would be NACKed, or an address NACK. Anything else is premature.
        if (phase == PH_DATA && !last_expected) begin
            premature_stops = premature_stops + 1;
            check(1'b0, "R6: STOP arrived before the final data byte");
        end
    end

    always @(posedge scl) if (reset_n && in_frame) begin
        if (bit_count < 8) begin
            if (phase == PH_ADDR) shift_in[7 - bit_count] = sda;   // controller sends
            else if (sending) begin
                if (sda !== tx_byte[7 - bit_count])
                    $display("  diag: bit %0d on wire=%0b expected=%0b (tx=%02b..) t=%0t",
                             bit_count, sda, tx_byte[7 - bit_count], tx_byte, $time);
                check(sda === tx_byte[7 - bit_count],
                      "R3: the data bit on the wire is the bit this file drove");
            end
            bit_count = bit_count + 1;
            if (bit_count == 8) begin
                if (phase == PH_ADDR) begin
                    addr_on_wire = shift_in;
                    addr_bytes   = addr_bytes + 1;
                end
                in_ack = 1'b1;
            end
        end else begin
            // The acknowledge clock.
            if (phase == PH_DATA && sending) begin
                // R4: the CONTROLLER acknowledges a data byte. Low is ACK.
                if (!sda) acks_seen  = acks_seen + 1;
                else      nacks_seen = nacks_seen + 1;
                check(sda === last_expected,
                      "R4: intermediate data bytes are ACKed and only the final one is NACKed");
                sending = 1'b0;              // this byte is finished
            end
            in_ack    = 1'b0;
            bit_count = 0;
            phase     = PH_DATA;             // everything after the address is data
        end
    end

    // ---- this file's drive ---------------------------------------------------
    // Address phase: acknowledge in the ACK slot. Data phase: drive the byte during
    // the eight data bits and release during the acknowledge so the controller can
    // drive it. All transitions happen on the falling edge, so SDA is stable while
    // SCL is high.
    // Level sensitive WHILE SCL IS LOW, which is exactly the I2C data-validity rule:
    // a target may change SDA only while the clock is low, and must hold it steady
    // while the clock is high.
    //
    // This cannot be edge-triggered. The controller holds SCL LOW while it waits for
    // the host's next data token, so when the token finally arrives there is no
    // falling edge left to present the first bit on. An earlier revision updated the
    // drive on negedge only, and every data byte came back with bit 7 set: the
    // controller sampled a released line for the first bit and the correct value for
    // the other seven. A real target presents data as soon as it has it.
    always @(*) if (!scl) begin
        if (phase == PH_ADDR)
            s_sda_low = in_ack ? addr_ack : 1'b0;
        else if (sending && bit_count < 8)
            s_sda_low = ~tx_byte[7 - bit_count];    // pull low to send a zero
        else
            s_sda_low = 1'b0;                       // release: ACK slot, or idle
    end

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

    task push_token(input [7:0] value);
        integer g;
        begin
            @(negedge clk);
            host_tx[7:0] = value;
            push[0] = 1'b1;
            #1;
            g = 0;
            while (!htacc[0] && g < 60000) begin
                @(posedge clk); @(negedge clk); #1;
                g = g + 1;
            end
            check(htacc[0] === 1'b1, "host token accepted");
            @(posedge clk);
            @(negedge clk);
            push[0] = 1'b0;
            #1;
        end
    endtask

    task await_response(output [7:0] value);
        integer g, seen;
        begin
            seen = read_n;
            g = 0;
            while (read_n == seen && g < 60000) begin @(posedge clk); g = g + 1; end
            check(read_n > seen, "a response arrived");
            value = (read_n > seen) ? read_bytes[seen] : 8'hxx;
        end
    endtask

    integer i, g2, expect_stops = 0, total_data = 0;
    // Derived accounting for the breadth sweeps; see run_read.
    integer completed_reads = 0, nack_reads = 0, requested_data = 0;
    integer a, L;
    reg [7:0] resp, request;

    // One read transaction of LEN data bytes. ACK_ADDR chooses whether this file
    // acknowledges the address at all.
    task run_read(input [6:0] addr7, input integer len, input ack_addr);
        integer d;
        begin
            // Accounting is accumulated here rather than hardcoded at the end, so a
            // breadth sweep cannot silently invalidate the totals. requested_data counts
            // per TRANSACTION and total_data counts per BYTE actually driven, so
            // comparing them checks that every requested byte went out; it is not a
            // tautology, because the byte loop could end early.
            if (ack_addr) begin
                completed_reads = completed_reads + 1;
                requested_data  = requested_data + len;
            end else begin
                nack_reads = nack_reads + 1;
            end
            $display("  trace: read addr=%02x len=%0d ack_addr=%0b at t=%0t",
                     addr7, len, ack_addr, $time);
            request  = {addr7, 1'b1};            // (address << 1) | 1
            addr_ack = ack_addr;                 // s_sda_low is active-high pull
            push_token(request);
            $display("  trace:   address token accepted, waiting for status");
            await_response(resp);
            $display("  trace:   address status = %02x (starts=%0d addr_bytes=%0d)",
                     resp, starts, addr_bytes);
            // R7: the documented address-status format.
            check(resp === (((request << 1) & 8'hfe) | (ack_addr ? 8'h00 : 8'h01)),
                  "R7: the address-status response matches ((request << 1) & 0xfe) | nack");
            if (!ack_addr) begin
                expect_stops = expect_stops + 1;
                return;                           // no data token is consumed
            end
            for (d = 0; d < len; d = d + 1) begin
                // Choose this byte independently of anything the design produced.
                tx_byte       = 8'h5a ^ {addr7[3:0], d[3:0]};
                last_expected = (d == len - 1);
                sent_data[total_data] = tx_byte;
                total_data = total_data + 1;
                sending = 1'b1;              // drive only while a byte is in flight
                push_token(last_expected ? 8'h01 : 8'h00);
                $display("  trace:   data token %0d sent, expecting %02x", d, tx_byte);
                await_response(resp);
                $display("  trace:   data %0d readback = %02x", d, resp);
                // R8: the host reads back the byte this file put on the wire.
                if (resp !== tx_byte)
                    $display("  diag: drove %02x (%08b), host read %02x (%08b)",
                             tx_byte, tx_byte, resp, resp);
                check(resp === tx_byte, "R8: the host reads back the byte this file drove");
            end
            expect_stops = expect_stops + 1;
            abort_if_control_satisfied;
        end
    endtask

    // A negative control has established what it needs as soon as the checks
    // have fired. Continuing through the remaining guard loops added 16 ms of
    // simulated time against 19.5 us for the normal run, which dominated the
    // suite wall clock for no extra information.
    task abort_if_control_satisfied;
        begin
            if ((breakbus) && errors > 0) begin
                $display("  control arm satisfied after %0d error(s); stopping early", errors);
                $display("PASS claude-i2c-read-negctl: breaking the resolved bus IS detected (%0d errors), so the bus loop is load-bearing", errors);
                $finish;
            end
        end
    endtask
    initial begin
        breakbus = $test$plusargs("breakbus");
        if (!$value$plusargs("i2c=%s",  p_i2c))  $fatal(1, "missing +i2c=");
        if (!$value$plusargs("peer=%s", p_peer)) $fatal(1, "missing +peer=");
        $readmemh(p_i2c,  vectors, 0,      RECORD-1);
        $readmemh(p_peer, vectors, RECORD, 2*RECORD-1);

        repeat (4) @(posedge clk); #1;
        reset_n = 1'b1;
        @(posedge clk); #1;

        load_image(0);
        load_image(1);
        commit = 2'b11; #1;
        check(ca == 2'b11, "both channels commit");
        @(posedge clk); #1;
        commit = 2'b00;
        for (i = 0; i < 600 && valid != 2'b11; i = i + 1) @(posedge clk);
        check(valid == 2'b11, "both images active");

        // Lengths 1, 2 and 4, plus an address NACK. The multi-byte cases are the
        // point: they are the only ones with intermediate acknowledgements.
        run_read(7'h21, 1, 1'b1);
        g2 = 0; while (stops < expect_stops && g2 < 60000) begin @(posedge clk); g2 = g2 + 1; end
        check(stops >= expect_stops, "a STOP followed the one-byte read");

        run_read(7'h22, 2, 1'b1);
        g2 = 0; while (stops < expect_stops && g2 < 60000) begin @(posedge clk); g2 = g2 + 1; end
        check(stops >= expect_stops, "a STOP followed the two-byte read");

        run_read(7'h23, 4, 1'b1);
        g2 = 0; while (stops < expect_stops && g2 < 60000) begin @(posedge clk); g2 = g2 + 1; end
        check(stops >= expect_stops, "a STOP followed the four-byte read");

        run_read(7'h24, 0, 1'b0);
        g2 = 0; while (stops < expect_stops && g2 < 60000) begin @(posedge clk); g2 = g2 + 1; end
        check(stops >= expect_stops, "R9: an address NACK stops without consuming a data token");

        // ---- LENGTH BREADTH -------------------------------------------------
        // Section 11 item 12 recorded my read coverage as lengths 1, 2 and 4 only,
        // against the lead's own sweep to 256. Lengths 3 and 5 straddle the four-deep
        // receive queue, which is where host pacing starts to matter: at 4 the queue is
        // exactly full, so 5 is the first length that cannot be served without the host
        // draining mid-transaction. 8 and 16 push well past it.
        for (i = 0; i < 4; i = i + 1) begin
            case (i)
                0: L = 3;
                1: L = 5;
                2: L = 8;
                default: L = 16;
            endcase
            run_read(7'h30 + i[6:0], L, 1'b1);
            g2 = 0; while (stops < expect_stops && g2 < 120000) begin @(posedge clk); g2 = g2 + 1; end
            check(stops >= expect_stops, "a STOP followed the length sweep transaction");
        end

        // ---- ADDRESS BREADTH ------------------------------------------------
        // Every ordinary 7-bit address, 0x08 to 0x77. The 16 reserved addresses, 0x00 to
        // 0x07 and 0x78 to 0x7f, are excluded because they are not ours to drive: that
        // is what makes the count 112 rather than 128.
        if (ADDR_SWEEP) begin
            for (a = 8; a <= 119; a = a + 1) begin
                run_read(a[6:0], 1, 1'b1);
                g2 = 0; while (stops < expect_stops && g2 < 120000) begin @(posedge clk); g2 = g2 + 1; end
                if (stops < expect_stops)
                    $display("  diag: no STOP after address %02x", a);
            end
            check(stops >= expect_stops,
                  "R10: every one of the 112 ordinary addresses completed with a STOP");
            check(completed_reads == 112 + 7,
                  "R10: 112 sweep reads plus 7 earlier completed reads were issued");
        end

        // ---- results ---------------------------------------------------------
        check(fault == 2'b00, "no sequencer trapped");
        check(err[0] == 1'b0, "the I2C channel never entered ERROR");
        check(starts >= completed_reads + nack_reads,
              "a START was seen for every transaction");
        check(stops  >= completed_reads + nack_reads,
              "a STOP was seen for every transaction");
        check(addr_bytes >= completed_reads + nack_reads,
              "an address byte was decoded for every transaction");
        check(premature_stops == 0, "R6: no STOP arrived before a final data byte");

        // Intermediate ACK and final NACK accounting, stated as arithmetic and DERIVED
        // rather than hardcoded, so the breadth sweeps above cannot silently invalidate
        // it. requested_data is summed per transaction and total_data is counted per
        // byte actually driven on the wire, so their equality is a real check that no
        // transaction ended early; and there is exactly one final NACK per completed
        // read, whatever its length, because only the last byte of a read is NACKed.
        check(total_data == requested_data,
              "every requested data byte was actually driven on the wire");
        check(nacks_seen == completed_reads,
              "R4: exactly one final NACK per completed read");
        $display("  breadth: %0d completed reads, %0d address NACKs, %0d data bytes",
                 completed_reads, nack_reads, total_data);
        check(acks_seen == total_data - completed_reads,
              "R4: every intermediate data byte was ACKed");
        check(read_n <= MAX_READS, "the testbench response buffer was large enough");

        $display({"  evidence: %0d starts, %0d stops, %0d address bytes, %0d data bytes, ",
                  "%0d intermediate ACKs, %0d final NACKs, %0d responses, %0d checks"},
                 starts, stops, addr_bytes, total_data, acks_seen, nacks_seen,
                 read_n, checks);

        if (breakbus) begin
            if (errors > 0)
                $display("PASS claude-i2c-read-negctl: breaking the resolved bus IS detected (%0d errors), so the bus loop is load-bearing", errors);
            else
                $display("FAIL claude-i2c-read-negctl: breaking the resolved bus went UNDETECTED, so this test proves nothing about the bus");
            $finish;
        end

        if (errors == 0)
            $display("PASS claude-i2c-read: DEPTH=%0d USE_LATCHES=%0d H=%0d, %0d data bytes across 4 read transactions on a resolved bus",
                     DEPTH, USE_LATCHES, HALF, total_data);
        else
            $display("FAIL claude-i2c-read: %0d error(s) in %0d checks", errors, checks);
        $finish;
    end

    initial begin
        #80000000;
        $display("FAIL claude-i2c-read: timeout (starts=%0d stops=%0d addr=%0d data=%0d reads=%0d)",
                 starts, stops, addr_bytes, total_data, read_n);
        $finish;
    end
endmodule
