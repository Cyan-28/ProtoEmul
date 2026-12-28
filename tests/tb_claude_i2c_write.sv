`timescale 1ns/1ps
// Independent acceptance test for the uploaded host-paced I2C WRITE program.
//
// WHY: the I2C write handoff asks Claude to "decode write transactions from
// resolved SDA/SCL, including address/data NACK, host pacing, delayed STOP and
// partial response semantics. Do not use GPT's sequencer model as the wire oracle."
//
// The bus model is the same resolved open-drain bus as the probe test in
// tests/tb_claude_i2c_probe.sv: each line is the AND of the controller's drive,
// this file's drive, and the pull-up, and the RESOLVED value is fed back into the
// design's own input pins. The design reads the bus, not its own output.
//
// HOST PROTOCOL, from the program header. It is a token protocol, and getting it
// wrong stalls the program rather than failing a check, so it is spelled out:
//   push (address << 1)
//   read one response; bit 0 is NACK
//     NACK -> the program issues a STOP by itself; the next token must be a new
//             address
//     ACK  -> push 0 to STOP, or push 1 and then one data byte to continue
//   "Do not queue a continuation before its preceding ACK."
//
// INDEPENDENCE: the decoder is written from that header and from NXP UM10204. The
// transmit oracle is the sequence of bytes the host interface ACTUALLY ACCEPTED,
// filtered to the ones that are bus bytes rather than control tokens; the
// acknowledge oracle is the bit this file itself drove. No GPT model is called.
module tb_claude_i2c_write;
    parameter integer DEPTH = 48;            // the write program is 38 words
    parameter integer USE_LATCHES = 0;
    parameter integer HALF = 8;              // H, the configured half period (>= 8)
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
    reg [1:0] pop  = 2'b11;                  // responses drained continuously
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
    reg  s_sda_low = 1'b0;                   // this file pulling SDA low (ACK)
    wire sda = !(m_sda_low || s_sda_low);
    wire scl = !m_scl_low;
    // NEGATIVE CONTROL. With +breakbus the design is fed its OWN drive instead of
    // the resolved bus, so this file's acknowledge pull-down becomes invisible and
    // every byte must read back as NACK. That run MUST fail; if it passed, the bus
    // feedback would not be load-bearing.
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

    // ---- W1: the controller never drives either line high -------------------
    always @(posedge clk) if (reset_n) begin
        if (oes[0]) check(pads[0] === 1'b0, "W1: SDA is only ever pulled low, never driven high");
        if (oes[1]) check(pads[1] === 1'b0, "W1: SCL is only ever pulled low, never driven high");
    end

    // ---- oracles -------------------------------------------------------------
    integer read_n = 0, wire_n = 0, bus_n = 0;
    reg [7:0] wire_bytes [0:63];   // decoded off SDA by this file
    reg       ack_driven [0:63];   // what this file drove in each ACK slot
    reg [7:0] read_bytes [0:63];   // popped from the host RX interface
    reg [7:0] bus_expect [0:63];   // bytes this file EXPECTS on the bus, in order

    always @(posedge clk) if (reset_n && hracc[0] && pop[0]) begin
        read_bytes[read_n] = rxd[7:0];
        read_n = read_n + 1;
    end

    // ---- START and STOP, per UM10204 ----------------------------------------
    integer starts = 0, stops = 0;
    reg in_frame = 1'b0;
    reg [7:0] shift_in = 8'h00;
    integer bit_count = 0;
    reg in_ack = 1'b0;
    reg this_ack = 1'b0;                     // the bit this file will drive next

    always @(negedge sda) if (reset_n && scl) begin
        starts    = starts + 1;
        in_frame  = 1'b1;
        bit_count = 0;
        shift_in  = 8'h00;
        in_ack    = 1'b0;
    end

    always @(posedge sda) if (reset_n && scl && in_frame) begin
        stops    = stops + 1;
        in_frame = 1'b0;
        // One pending bit is the documented STOP setup: SDA is pulled low while SCL
        // is low, SCL rises, then SDA is released. Two to seven would be a truncated
        // byte. See 4v.5 in the report for why this caught me out once.
        check(bit_count <= 1, "W5: STOP does not truncate a byte");
        if (bit_count == 1)
            check(shift_in[7] === 1'b0,
                  "W5: the single pending bit before STOP is the low SDA setup level");
    end

    // Nine clocks per byte: eight data bits then the acknowledge. bit_count rests
    // at 8 so the following rising edge is recognised as the acknowledge slot.
    always @(posedge scl) if (reset_n && in_frame) begin
        if (bit_count < 8) begin
            shift_in[7 - bit_count] = sda;    // MSB first
            bit_count = bit_count + 1;
            if (bit_count == 8) begin
                wire_bytes[wire_n] = shift_in;
                ack_driven[wire_n] = this_ack;
                wire_n = wire_n + 1;
                in_ack = 1'b1;
            end
        end else begin
            in_ack    = 1'b0;
            bit_count = 0;
        end
    end

    // Acknowledge driven on the falling edge that opens the slot, released on the
    // falling edge that closes it, so SDA is stable through every high phase.
    always @(negedge scl) if (reset_n) begin
        if (in_ack) s_sda_low <= ~this_ack;
        else        s_sda_low <= 1'b0;
    end

    // ---- W4: SDA stable across every SCL high phase inside a byte ------------
    always @(sda) if (reset_n && scl && in_frame && bit_count != 0)
        check(1'b0, "W4: SDA changed while SCL was high inside a byte");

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
    task push_token(input [7:0] value);
        integer g;
        begin
            @(negedge clk);
            host_tx[7:0] = value;
            push[0] = 1'b1;
            #1;
            g = 0;
            while (!htacc[0] && g < 400000) begin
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

    // Wait for one more response than we have already seen.
    task await_response(output [7:0] value);
        // "before" is a SystemVerilog keyword, so the local is named "seen".
        integer g, seen;
        begin
            seen = read_n;
            g = 0;
            while (read_n == seen && g < 400000) begin @(posedge clk); g = g + 1; end
            check(read_n > seen, "a response arrived for the byte just sent");
            value = (read_n > seen) ? read_bytes[seen] : 8'hxx;
        end
    endtask

    integer i, g2, t;
    reg [7:0] resp;
    integer expect_stops = 0;

    // One transaction: an address, then DATA_N data bytes, with ACK_ADDR and
    // ACK_DATA controlling this file's acknowledgements.
    task run_txn(input [7:0] addr, input integer data_n, input ack_addr, input ack_data);
        integer d;
        begin
            this_ack = ~ack_addr;                 // this_ack 0 means ACK
            bus_expect[bus_n] = addr; bus_n = bus_n + 1;
            push_token(addr);
            await_response(resp);
            check(resp[0] === ~ack_addr, "W7: the address response reports this file's acknowledgement");
            if (!ack_addr) begin
                // NACK: the program issues a STOP by itself. Nothing more to send.
                expect_stops = expect_stops + 1;
                return;
            end
            for (d = 0; d < data_n; d = d + 1) begin
                this_ack = ~ack_data;
                push_token(8'h01);                // continue
                bus_expect[bus_n] = 8'h40 + addr + d; bus_n = bus_n + 1;
                push_token(8'h40 + addr + d);     // the data byte, distinct per txn
                await_response(resp);
                check(resp[0] === ~ack_data, "W7: the data response reports this file's acknowledgement");
                if (!ack_data) begin
                    // A data NACK also terminates the transaction by itself.
                    expect_stops = expect_stops + 1;
                    return;
                end
            end
            push_token(8'h00);                    // token 0: STOP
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
                $display("PASS claude-i2c-write-negctl: breaking the resolved bus IS detected (%0d errors), so the bus loop is load-bearing", errors);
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

        // Four transactions covering the documented response paths:
        //   address ACK then one data byte ACK then STOP
        //   address NACK, so the program stops by itself
        //   address ACK then an immediate STOP token
        //   address ACK then a data byte NACK
        run_txn(8'h20, 1, 1'b1, 1'b1);
        g2 = 0; while (stops < expect_stops && g2 < 400000) begin @(posedge clk); g2 = g2 + 1; end
        check(stops >= expect_stops, "a STOP followed the ACK-then-data transaction");

        run_txn(8'h22, 0, 1'b0, 1'b1);
        g2 = 0; while (stops < expect_stops && g2 < 400000) begin @(posedge clk); g2 = g2 + 1; end
        check(stops >= expect_stops, "W6: an address NACK produces a STOP with no host token");

        run_txn(8'h24, 0, 1'b1, 1'b1);
        g2 = 0; while (stops < expect_stops && g2 < 400000) begin @(posedge clk); g2 = g2 + 1; end
        check(stops >= expect_stops, "a STOP token ends the transaction");

        run_txn(8'h26, 1, 1'b1, 1'b0);
        g2 = 0; while (stops < expect_stops && g2 < 400000) begin @(posedge clk); g2 = g2 + 1; end
        check(stops >= expect_stops, "W6: a data NACK produces a STOP with no host token");

        // A MULTI-BYTE write in one START/STOP. The program supports continuing
        // indefinitely, one token and one byte at a time; the lead notes 256 bytes
        // tested. Four data bytes exercise byte ORDER across a transaction, which a
        // single continuation cannot, and confirm that intermediate acknowledgements
        // do not terminate it.
        run_txn(8'h28, 4, 1'b1, 1'b1);
        g2 = 0; while (stops < expect_stops && g2 < 400000) begin @(posedge clk); g2 = g2 + 1; end
        check(stops >= expect_stops, "W8: a four-byte write completes as one transaction");
        check(starts == stops, "W8: no extra START was issued inside the multi-byte write");

        // ---- results ---------------------------------------------------------
        check(fault == 2'b00, "no sequencer trapped");
        check(err[0] == 1'b0, "the I2C channel never entered ERROR");
        check(starts >= 5, "a START was seen for every transaction");
        check(stops  >= 5, "a STOP was seen for every transaction");

        // W2: every byte on the bus is a byte the host supplied, in order, and the
        // count matches: address plus data, with control tokens excluded.
        check(wire_n == bus_n, "W2: the bus carried exactly the expected byte count");
        for (i = 0; i < wire_n && i < bus_n; i = i + 1)
            if (wire_bytes[i] !== bus_expect[i]) begin
                $display("FAIL: W2 byte %0d: SDA carried %02x, expected %02x",
                         i, wire_bytes[i], bus_expect[i]);
                errors = errors + 1;
            end

        // W3: one response per bus byte, each reporting this file's acknowledgement.
        check(read_n == wire_n, "W3: exactly one response per bus byte");
        for (i = 0; i < read_n && i < wire_n; i = i + 1)
            if (read_bytes[i][0] !== ack_driven[i]) begin
                $display("FAIL: W3 byte %0d: response %02x, this file drove %0s",
                         i, read_bytes[i], ack_driven[i] ? "NACK" : "ACK");
                errors = errors + 1;
            end

        $display({"  evidence: %0d starts, %0d stops, %0d bus bytes, %0d responses, ",
                  "%0d checks"}, starts, stops, wire_n, read_n, checks);

        if (breakbus) begin
            if (errors > 0)
                $display("PASS claude-i2c-write-negctl: breaking the resolved bus IS detected (%0d errors), so the bus loop is load-bearing", errors);
            else
                $display("FAIL claude-i2c-write-negctl: breaking the resolved bus went UNDETECTED, so this test proves nothing about the bus");
            $finish;
        end

        if (errors == 0)
            $display("PASS claude-i2c-write: DEPTH=%0d USE_LATCHES=%0d H=%0d, %0d bus bytes across 5 write transactions on a resolved bus",
                     DEPTH, USE_LATCHES, HALF, wire_n);
        else
            $display("FAIL claude-i2c-write: %0d error(s) in %0d checks", errors, checks);
        $finish;
    end

    initial begin
        #400000000;
        $display("FAIL claude-i2c-write: timeout (starts=%0d stops=%0d bytes=%0d reads=%0d expect_stops=%0d)",
                 starts, stops, wire_n, read_n, expect_stops);
        $finish;
    end
endmodule
