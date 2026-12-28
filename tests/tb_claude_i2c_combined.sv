`timescale 1ns/1ps
// Independent acceptance test for the uploaded combined I2C transfer:
// write prefix, repeated START, read address, one received byte, explicit STOP.
//
// WHY: the combined handoff asks Claude to "decode this program from resolved
// SDA/SCL and independently verify: one initial START, one repeated START, no
// intervening STOP, exact write prefix, read address, one target byte, controller
// NACK and one final STOP" plus "two ordered response bytes per transfer; no
// response for control commands" and "initial SCL activity before START is not
// decoded as a transaction data bit".
//
// HOST CONTRACT, from the handoff table. It is token driven:
//   3        START, or repeated START inside a transaction. NO response.
//   0, byte  eight MSB-first data clocks, then release SDA for a ninth clock.
//            TWO responses: status = ((sampled_byte << 1) & 0xfe) | nack, then
//            the sampled byte itself.
//   2        STOP. NO response.
// To read, the host transfers 0xff: the controller releases all eight data bits so
// the target drives them, and the controller NACKs the ninth clock. So nack=1 on a
// read is expected, not a fault.
//
// WHAT MAKES THE DIRECTION INTERESTING
// ------------------------------------
// One code path in the program serves both directions, so the same nine clocks mean
// different things depending on the byte the host supplied. This file therefore
// switches role per transfer: for a write it samples the controller's byte and
// drives the acknowledge; for the 0xff read it drives the data byte and observes
// the controller's NACK. A decoder that assumed one direction would pass the write
// transfers and silently mis-read the one that matters.
//
// The bus is the same resolved open-drain model as the other I2C tests. The drive is
// level sensitive while SCL is low, because the controller holds SCL low while
// waiting for a host token and an edge-triggered target would miss the first bit.
module tb_claude_i2c_combined;
    parameter integer DEPTH = 48;
    parameter integer USE_LATCHES = 0;
    parameter integer HALF = 8;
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

    // ---- resolved bus --------------------------------------------------------
    wire m_sda_low = oes[0] && !pads[0];
    wire m_scl_low = oes[1] && !pads[1];
    reg  s_sda_low = 1'b0;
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

    // ---- K1: the controller never drives either line high -------------------
    always @(posedge clk) if (reset_n) begin
        if (oes[0]) check(pads[0] === 1'b0, "K1: SDA is only ever pulled low, never driven high");
        if (oes[1]) check(pads[1] === 1'b0, "K1: SCL is only ever pulled low, never driven high");
    end

    // ---- host response capture ----------------------------------------------
    integer read_n = 0;
    reg [7:0] read_bytes [0:63];
    always @(posedge clk) if (reset_n && hracc[0] && pop[0]) begin
        read_bytes[read_n] = rxd[7:0];
        read_n = read_n + 1;
    end

    // ---- bus decoder ---------------------------------------------------------
    integer starts = 0, stops = 0, repeated_starts = 0;
    reg in_frame = 1'b0;
    integer bit_count = 0;
    reg [7:0] shift_in = 8'h00;
    reg       ninth = 1'b0;                  // the ninth (acknowledge) clock
    integer   transfers = 0;
    reg [7:0] wire_bytes [0:63];             // the eight data bits per transfer
    reg       ninth_bit  [0:63];             // what appeared on the ninth clock

    // Per-transfer role, set by the host side before each transfer.
    reg       drive_data = 1'b0;             // this file drives the eight bits
    reg [7:0] tx_byte    = 8'h00;
    reg       my_ack     = 1'b0;             // this file's acknowledge for a write
    reg       active     = 1'b0;             // a transfer is in flight

    // K2: a START is SDA falling while SCL is high; a repeated START is one that
    // arrives while a frame is already open, with no STOP in between.
    always @(negedge sda) if (reset_n && scl) begin
        if (in_frame) repeated_starts = repeated_starts + 1;
        starts    = starts + 1;
        in_frame  = 1'b1;
        bit_count = 0;
        shift_in  = 8'h00;
        ninth     = 1'b0;
    end

    always @(posedge sda) if (reset_n && scl && in_frame) begin
        stops    = stops + 1;
        in_frame = 1'b0;
        check(bit_count <= 1, "K5: STOP does not truncate a byte");
    end

    // K3: nine clocks per transfer. The eight data bits then the acknowledge.
    // bit_count rests at 8 so the next rising edge is recognised as the ninth.
    always @(posedge scl) if (reset_n && in_frame) begin
        if (bit_count < 8) begin
            // Only treat clocks as data while a transfer is actually in flight.
            // The program clocks SCL during its control sequences too, and the
            // handoff asks specifically that initial SCL activity before a START is
            // not decoded as a transaction data bit.
            if (active) begin
                if (drive_data)
                    check(sda === tx_byte[7 - bit_count],
                          "K4: the data bit on the wire is the bit this file drove");
                else
                    shift_in[7 - bit_count] = sda;
                bit_count = bit_count + 1;
                if (bit_count == 8) begin
                    wire_bytes[transfers] = drive_data ? tx_byte : shift_in;
                    ninth = 1'b1;
                end
            end
        end else begin
            // The ninth clock. For a write this file drove the acknowledge; for a
            // read the CONTROLLER drives it and must NACK, releasing the line.
            ninth_bit[transfers] = sda;
            if (drive_data)
                check(sda === 1'b1,
                      "K6: the controller NACKs the ninth clock of a read");
            else
                check(sda === ~my_ack,
                      "K6: the ninth clock of a write carries this file's acknowledgement");
            transfers = transfers + 1;
            ninth     = 1'b0;
            bit_count = 0;
            active    = 1'b0;
        end
    end

    // Level sensitive while SCL is low, per the I2C data-validity rule.
    always @(*) if (!scl) begin
        if (active && drive_data && bit_count < 8)
            s_sda_low = ~tx_byte[7 - bit_count];   // this file sends the read byte
        else if (active && !drive_data && ninth)
            s_sda_low = my_ack;                    // this file acknowledges a write
        else
            s_sda_low = 1'b0;                      // released
    end

    // ---- K7: SDA stable across every SCL high phase inside a byte ------------
    always @(sda) if (reset_n && scl && in_frame && active && bit_count != 0 && !ninth)
        check(1'b0, "K7: SDA changed while SCL was high inside a byte");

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

    task await_n_responses(input integer want);
        integer g, target;
        begin
            target = read_n + want;
            g = 0;
            while (read_n < target && g < 60000) begin @(posedge clk); g = g + 1; end
            check(read_n >= target, "the expected responses arrived");
        end
    endtask

    integer i, g2, resp_at_control;
    reg [7:0] status, databyte;

    task abort_if_control_satisfied;
        begin
            if (breakbus && errors > 0) begin
                $display("  control arm satisfied after %0d error(s); stopping early", errors);
                $display("PASS claude-i2c-combined-negctl: breaking the resolved bus IS detected (%0d errors), so the bus loop is load-bearing", errors);
                $finish;
            end
        end
    endtask

    // A control token: exactly one push, and the contract says NO response.
    task control_token(input [7:0] tok, input [511:0] label);
        begin
            resp_at_control = read_n;
            push_token(tok);
            repeat (HALF * 12) @(posedge clk);       // allow a response to appear
            check(read_n == resp_at_control, label); // K8: none may
        end
    endtask

    // One transfer. is_read chooses the direction: a read transfers 0xff and this
    // file supplies the eight bits.
    task transfer(input [7:0] byte_out, input is_read, input ack);
        begin
            drive_data = is_read;
            tx_byte    = is_read ? byte_out : byte_out;  // the byte on the wire
            my_ack     = ack;                            // used only for a write
            active     = 1'b1;
            push_token(8'h00);
            push_token(is_read ? 8'hff : byte_out);
            await_n_responses(2);
            status   = read_bytes[read_n - 2];
            databyte = read_bytes[read_n - 1];
            // K9: the documented response pair.
            check(databyte === byte_out,
                  "K9: the second response is the sampled data byte");
            check(status === (((byte_out << 1) & 8'hfe) | (ninth_bit[transfers-1] ? 8'h01 : 8'h00)),
                  "K9: the first response is ((sampled_byte << 1) & 0xfe) | nack");
            abort_if_control_satisfied;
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

        // The handoff's own example: address 0x50, register 0x10, then read one byte.
        control_token(8'h03, "K8: the initial START produced no response");
        transfer(8'ha0, 1'b0, 1'b1);            // write address, this file ACKs
        transfer(8'h10, 1'b0, 1'b1);            // write register, this file ACKs
        control_token(8'h03, "K8: the repeated START produced no response");
        transfer(8'ha1, 1'b0, 1'b1);            // read address, this file ACKs
        transfer(8'h5c, 1'b1, 1'b0);            // read: this file supplies the byte
        control_token(8'h02, "K8: the STOP produced no response");

        g2 = 0;
        while (stops < 1 && g2 < 60000) begin @(posedge clk); g2 = g2 + 1; end

        // ---- results ---------------------------------------------------------
        check(fault == 2'b00, "no sequencer trapped");
        check(err[0] == 1'b0, "the I2C channel never entered ERROR");
        check(starts == 2, "K2: exactly two STARTs, one initial and one repeated");
        check(repeated_starts == 1, "K2: exactly one REPEATED START");
        check(stops == 1, "K2: exactly one final STOP");
        // The decisive structural claim: the repeated START happened with no STOP
        // before it, which is what makes this a combined transfer rather than two
        // separate transactions.
        check(stops == 1 && repeated_starts == 1,
              "K2: no STOP intervened between the two STARTs");
        check(transfers == 4, "K3: four nine-clock transfers occurred");
        check(read_n == 8, "K8: exactly two responses per transfer and none for control tokens");

        // The write prefix and the read address, exactly as supplied.
        check(wire_bytes[0] === 8'ha0, "K10: the write address appeared on the wire");
        check(wire_bytes[1] === 8'h10, "K10: the register byte appeared on the wire");
        check(wire_bytes[2] === 8'ha1, "K10: the read address appeared on the wire");
        check(wire_bytes[3] === 8'h5c, "K10: the byte this file supplied was received");
        check(ninth_bit[3] === 1'b1,  "K6: the controller NACKed the single read byte");

        $display({"  evidence: %0d starts (%0d repeated), %0d stops, %0d transfers, ",
                  "%0d responses, %0d checks"},
                 starts, repeated_starts, stops, transfers, read_n, checks);

        if (breakbus) begin
            if (errors > 0)
                $display("PASS claude-i2c-combined-negctl: breaking the resolved bus IS detected (%0d errors), so the bus loop is load-bearing", errors);
            else
                $display("FAIL claude-i2c-combined-negctl: breaking the resolved bus went UNDETECTED, so this test proves nothing about the bus");
            $finish;
        end

        if (errors == 0)
            $display("PASS claude-i2c-combined: DEPTH=%0d USE_LATCHES=%0d H=%0d, write prefix + repeated START + one-byte read on a resolved bus",
                     DEPTH, USE_LATCHES, HALF);
        else
            $display("FAIL claude-i2c-combined: %0d error(s) in %0d checks", errors, checks);
        $finish;
    end

    initial begin
        #80000000;
        $display("FAIL claude-i2c-combined: timeout (starts=%0d rep=%0d stops=%0d transfers=%0d reads=%0d)",
                 starts, repeated_starts, stops, transfers, read_n);
        $finish;
    end
endmodule
