`timescale 1ns/1ps
// Formal harness for pe_pin_bank. This is the block that actually drives pads, so
// it carries the P7 obligation: open-drain drivers must never drive high, and the
// registered outputs must never move without an accepted write.
//
// Immediate assertions only; the open-source Yosys frontend has no concurrent SVA.
// Free inputs are (* anyseq *), so hold/write/mask/mode races are all explored.
//
// f_past_valid uses an INITIAL value and is deliberately not reset-driven. Making
// it reset-driven deadlocks against assumption A1 (A1 forces !reset_n while
// f_past_valid is 0; a reset-driven f_past_valid only sets when reset_n is 1), so
// reset never deasserts and every property passes vacuously. See div_fv.sv.
module pinbank_fv #(
    parameter integer PINS = 3,
    parameter [PINS-1:0] RESET_DATA = 3'b101
) (
    input wire clk,
    input wire reset_n
);
    (* anyseq *) wire hold;
    (* anyseq *) wire write;
    (* anyseq *) wire [PINS-1:0] mask;
    (* anyseq *) wire [PINS-1:0] data;
    (* anyseq *) wire [PINS-1:0] oe;
    (* anyseq *) wire [PINS-1:0] open_drain;

    wire write_accept;
    wire [PINS-1:0] data_o, oe_o;

    pe_pin_bank #(.PINS(PINS), .RESET_DATA(RESET_DATA)) dut (
        .clk_i(clk), .reset_n_i(reset_n),
        .hold_i(hold), .write_i(write),
        .mask_i(mask), .data_i(data), .oe_i(oe), .open_drain_i(open_drain),
        .write_accept_o(write_accept), .data_o(data_o), .oe_o(oe_o)
    );

    reg f_past_valid = 1'b0;
    always @(posedge clk) f_past_valid <= 1'b1;

    // ---------------- ASSUMPTIONS (complete list) ----------------
    // A1: start from reset; reset is free afterwards so later resets are explored.
    always @(posedge clk) if (!f_past_valid) assume (!reset_n);
    // No other assumption. hold, write, mask, data, oe and open_drain are all
    // unconstrained every cycle, including mode changes without a write.

    always @(posedge clk) begin
        if (reset_n) begin
            // PB1: acceptance is exactly the documented condition.
            assert (write_accept == (!hold && write));
            // PB2: HOLD VETOES EVERYTHING, including mode changes.
            if (hold) assert (!write_accept);
        end

        if (f_past_valid && reset_n && $past(reset_n)) begin
            // PB3: without an accepted write the registered drivers do not move.
            // Mode inputs alone can never change a pad.
            if (!$past(write_accept)) begin
                assert (data_o == $past(data_o));
                assert (oe_o == $past(oe_o));
            end

            // PB4: unmasked bits are preserved across an accepted write.
            if ($past(write_accept)) begin
                assert ((data_o & ~$past(mask)) == ($past(data_o) & ~$past(mask)));
                assert ((oe_o   & ~$past(mask)) == ($past(oe_o)   & ~$past(mask)));
            end

            // PB5: OPEN DRAIN NEVER DRIVES HIGH. Any bit written while its
            // open-drain mode is selected is forced low; the enable alone decides
            // pull-low versus release. This is the P7 pad obligation.
            if ($past(write_accept))
                assert ((data_o & $past(mask) & $past(open_drain)) == 0);

            // PB6: masked push-pull bits take the offered data exactly.
            if ($past(write_accept))
                assert ((data_o & $past(mask) & ~$past(open_drain))
                        == ($past(data) & $past(mask) & ~$past(open_drain)));

            // PB7: masked enables take the offered value exactly, open drain or not.
            if ($past(write_accept))
                assert ((oe_o & $past(mask)) == ($past(oe) & $past(mask)));
        end

        // PB8: RESET WINS OVER HOLD. Reset drives the parameterised idle data and
        // releases every enable, whatever hold and write are doing.
        if (f_past_valid && !reset_n) begin
            assert (data_o == RESET_DATA);
            assert (oe_o == {PINS{1'b0}});
        end
    end

    // ---------------- COVER ----------------
    always @(posedge clk) begin
        if (f_past_valid && reset_n && $past(reset_n)) begin
            cover (data_o != $past(data_o));                        // a pad changes
            cover (oe_o != $past(oe_o));                            // an enable changes
            cover ($past(write) && $past(hold) && !$past(write_accept)); // held write
            cover ($past(write_accept) && $past(open_drain) != 0);  // open-drain write
            cover (oe_o == {PINS{1'b1}});                           // all pads driven
            cover ($past(write_accept) && $past(mask) == 0);        // write with empty mask
        end
    end
endmodule
