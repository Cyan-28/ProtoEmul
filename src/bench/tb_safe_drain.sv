`timescale 1ns/1ps
// Developer checks of the event contract, not independent lifecycle proofs.
module tb_safe_drain;
    parameter integer WATCHDOG_WIDTH = 8;
    reg clk = 0;
    always #5 clk = ~clk;
    reg [1:0] reset_n = 0, execution_enable = 0, quiescent = 3;
    reg [1:0] safe_request = 0, instruction_effect = 0, autonomous_effect = 0;
    reg [1:0] commit = 0, image_ready = 3, complete = 0, failed = 0;
    reg [WATCHDOG_WIDTH-1:0] deadline [0:1];
    wire [1:0] instruction_accept, autonomous_accept, safe_accept, execution_allowed;
    wire [1:0] commit_accept, commit_reject, capture, timed_out, release_event;
    wire [1:0] safe_flag, drain, held, error;
    wire [WATCHDOG_WIDTH-1:0] remaining [0:1];
    integer effect_count [0:1];
    // Example consumers let this test observe effects suppressed by the arbiter.
    // They are not the implemented final pad/ownership logic.
    reg [3:0] held_data [0:1];
    reg [3:0] held_oe [0:1];
    integer period, offset, elapsed, previous_count, checks = 0;
    integer max_deadline;
    reg [3:0] snapshot_data, snapshot_oe;

    genvar ch;
    generate for (ch = 0; ch < 2; ch = ch + 1) begin : g_guard
        pe_safe_drain #(.WATCHDOG_WIDTH(WATCHDOG_WIDTH)) dut (.keep_i(1'b0), .cancel_o(), .revoke_i(1'b0), 
            .clk_i(clk), .reset_n_i(reset_n[ch]),
            .execution_enable_i(execution_enable[ch]), .quiescent_i(quiescent[ch]),
            .safe_request_i(safe_request[ch]), .instruction_effect_i(instruction_effect[ch]),
            .autonomous_effect_i(autonomous_effect[ch]),
            .instruction_effect_accept_o(instruction_accept[ch]),
            .autonomous_effect_accept_o(autonomous_accept[ch]), .safe_accept_o(safe_accept[ch]),
            .execution_allowed_o(execution_allowed[ch]), .commit_i(commit[ch]),
            .image_ready_i(image_ready[ch]), .timeout_i(deadline[ch]),
            .commit_accept_o(commit_accept[ch]), .commit_reject_o(commit_reject[ch]),
            .boundary_capture_o(capture[ch]), .timeout_o(timed_out[ch]),
            .activation_complete_i(complete[ch]), .activation_failed_i(failed[ch]),
            .release_o(release_event[ch]), .safe_o(safe_flag[ch]), .drain_o(drain[ch]),
            .held_o(held[ch]), .error_o(error[ch]), .remaining_o(remaining[ch])
        );
        always @(posedge clk or negedge reset_n[ch]) begin
            if (!reset_n[ch]) begin
                effect_count[ch] <= 0;
                held_data[ch] <= 0;
                held_oe[ch] <= 0;
            end else if (instruction_accept[ch] || autonomous_accept[ch]) begin
                effect_count[ch] <= effect_count[ch] + 1;
                held_data[ch] <= held_data[ch] + 1'b1;
                held_oe[ch] <= ~held_oe[ch];
            end
        end
    end endgenerate

    task cycle;
        begin @(posedge clk); #1; @(negedge clk); #1; end
    endtask
    task check(input condition, input string message);
        begin
            checks = checks + 1;
            if (condition !== 1'b1)
                $fatal(1, "%s (T=%0d offset=%0d elapsed=%0d)", message, period, offset, elapsed);
        end
    endtask
    task reset_channel(input integer channel);
        begin
            reset_n[channel] = 0;
            execution_enable[channel] = 0; quiescent[channel] = 1;
            safe_request[channel] = 0; instruction_effect[channel] = 0;
            autonomous_effect[channel] = 0; commit[channel] = 0;
            image_ready[channel] = 1; deadline[channel] = 1;
            complete[channel] = 0; failed[channel] = 0;
            cycle(); reset_n[channel] = 1; #1;
        end
    endtask
    task declare_safe(input integer channel);
        begin
            execution_enable[channel] = 1; safe_request[channel] = 1; #1;
            check(safe_accept[channel], "quiescent SAFE admitted");
            cycle(); safe_request[channel] = 0;
            check(safe_flag[channel], "persistent SAFE set");
        end
    endtask

    initial begin #1000000; $fatal(1, "guard smoke-test timeout"); end
    initial begin
        deadline[0] = 1; deadline[1] = 1;
        reset_channel(0); reset_channel(1);
        check(!safe_flag[0], "reset is not a SAFE declaration");

        // The watchdog runs through every possible deadline for the small test
        // width. Production-width runs sample the same short cases and its MSB.
        max_deadline = (WATCHDOG_WIDTH <= 8) ? ((1 << WATCHDOG_WIDTH)-1) : 16;
        for (period = 1; period <= max_deadline; period = period + 1) begin
            reset_channel(0);
            commit[0] = 1; deadline[0] = period; #1;
            check(commit_accept[0] && !capture[0], "unsafe commit admitted at edge zero");
            cycle();
            check(drain[0] && remaining[0] == period, "latched full system-cycle deadline");
            // Repeated commit and changing live timeout cannot restart the timer.
            deadline[0] = 0;
            for (elapsed = 1; elapsed <= period; elapsed = elapsed + 1) begin
                #1;
                check(commit_reject[0] && !commit_accept[0], "repeated commit rejected");
                check(!execution_enable[0] && !safe_request[0], "no sequencer progress during watchdog");
                check(timed_out[0] === (elapsed == period), "expiry exactly at edge T");
                cycle();
                check(error[0] === (elapsed == period), "ERROR appears at edge T only");
            end
            complete[0] = 1; safe_request[0] = 1; execution_enable[0] = 1;
            instruction_effect[0] = 1; autonomous_effect[0] = 1;
            cycle();
            check(error[0] && held[0] && !release_event[0] && effect_count[0] == 0,
                  "ERROR sticky despite commands and effects");
        end

        // Capture on each legal edge, including edge zero and deadline coincidence.
        for (period = 1; period <= ((max_deadline < 8) ? max_deadline : 8); period = period + 1) begin
            for (offset = 0; offset <= period; offset = offset + 1) begin
                reset_channel(0);
                execution_enable[0] = 1; commit[0] = 1; deadline[0] = period;
                safe_request[0] = (offset == 0); #1;
                check(capture[0] === (offset == 0), "fresh SAFE participates at edge zero");
                cycle(); commit[0] = 0; safe_request[0] = 0;
                for (elapsed = 1; elapsed <= offset; elapsed = elapsed + 1) begin
                    safe_request[0] = (elapsed == offset); #1;
                    check(capture[0] === (elapsed == offset), "capture at selected edge");
                    check(!timed_out[0], "boundary wins simultaneous expiry");
                    cycle(); safe_request[0] = 0;
                end
                check(held[0] && !error[0] && !drain[0] && remaining[0] == 0,
                      "captured boundary stops drain");
            end
        end

        reset_channel(0);
        declare_safe(0);
        // Empty POP/WAITP and pure delays have no ready effect request.
        execution_enable[0] = 0;
        repeat (5) begin cycle(); check(safe_flag[0], "blocked idle preserves SAFE"); end
        execution_enable[0] = 1;
        repeat (5) begin cycle(); check(safe_flag[0], "effect-free running preserves SAFE"); end
        commit[0] = 1; instruction_effect[0] = 1; autonomous_effect[0] = 1; #1;
        check(capture[0] && !instruction_accept[0] && !autonomous_accept[0],
              "persistent boundary wins competing old-program effects");
        cycle(); commit[0] = 0;
        snapshot_data = held_data[0]; snapshot_oe = held_oe[0];
        repeat (3) begin
            cycle();
            check(held_data[0] === snapshot_data && held_oe[0] === snapshot_oe,
                  "held consumer registers do not move");
        end
        complete[0] = 1; #1;
        check(release_event[0] && !instruction_accept[0] && !autonomous_accept[0],
              "release edge itself has no old or new effect");
        cycle(); complete[0] = 0;
        check(!held[0] && !safe_flag[0] && effect_count[0] == 0, "release clears declaration");
        // A new owner's effect may occur on the following edge.
        autonomous_effect[0] = 0; cycle();
        check(effect_count[0] == 1, "execution resumes on edge after release");

        reset_channel(0); declare_safe(0);
        instruction_effect[0] = 1; cycle(); instruction_effect[0] = 0;
        check(!safe_flag[0], "successful prior instruction effect invalidates SAFE");
        commit[0] = 1; deadline[0] = 1; cycle(); commit[0] = 0;
        check(drain[0] && !capture[0], "empty wait inside transaction stays unsafe");
        cycle(); check(error[0], "unsafe stalled transaction times out");

        reset_channel(0); declare_safe(0);
        execution_enable[0] = 0; autonomous_effect[0] = 1; #1;
        check(autonomous_accept[0], "autonomous effects do not depend on sequencer enable");
        cycle(); autonomous_effect[0] = 0;
        check(!safe_flag[0], "autonomous effect invalidates SAFE");
        execution_enable[0] = 1; safe_request[0] = 1; quiescent[0] = 0;
        cycle(); check(!safe_flag[0] && !safe_accept[0], "pending primitive prevents SAFE");
        quiescent[0] = 1; instruction_effect[0] = 1;
        cycle(); check(!safe_flag[0] && !safe_accept[0], "attached effect prevents fresh SAFE");

        // Without a retired SAFE, halting cannot fabricate a boundary.
        reset_channel(0); commit[0] = 1; deadline[0] = 1;
        cycle(); commit[0] = 0; cycle();
        check(error[0], "halt is not a boundary");

        reset_channel(0); deadline[0] = 0; commit[0] = 1; #1;
        check(commit_reject[0] && !commit_accept[0], "zero deadline rejected");
        cycle(); deadline[0] = 1; image_ready[0] = 0; #1;
        check(commit_reject[0] && !commit_accept[0], "unready image rejected");
        cycle(); check(!drain[0] && !held[0], "rejected commits do not alter lifecycle");

        reset_channel(0); declare_safe(0); commit[0] = 1;
        cycle(); commit[0] = 0; failed[0] = 1; complete[0] = 1; #1;
        check(!release_event[0], "activation failure wins completion");
        cycle(); check(error[0] && held[0], "activation failure enters held ERROR");

        // Two independent instances: channel 1 keeps accepting effects throughout
        // channel 0 drain/error/reset, then itself commits while 0 remains in ERROR.
        reset_channel(0); reset_channel(1);
        execution_enable[1] = 1; instruction_effect[1] = 1;
        commit[0] = 1; deadline[0] = 1; cycle(); commit[0] = 0;
        previous_count = effect_count[1]; cycle();
        check(error[0] && effect_count[1] == previous_count + 1, "other channel runs through timeout");
        previous_count = effect_count[1]; cycle();
        check(effect_count[1] == previous_count + 1, "other channel runs through ERROR");
        instruction_effect[1] = 0; declare_safe(1); commit[1] = 1;
        cycle(); commit[1] = 0;
        check(held[1] && !error[1] && error[0], "other channel commits during ERROR");
        reset_channel(0);
        check(held[1] && !error[1] && !error[0], "local reset leaves peer untouched");

        // Reset aborts a live countdown; a fresh request gets a full new deadline.
        commit[0] = 1; deadline[0] = 1; cycle(); commit[0] = 0;
        reset_channel(0);
        check(!drain[0] && !held[0] && remaining[0] == 0 && !safe_flag[0], "reset aborts drain");
        // Exercise the production-width counter's top bit without a long run.
        deadline[0] = {1'b1, {(WATCHDOG_WIDTH-1){1'b0}}}; commit[0] = 1;
        cycle(); commit[0] = 0;
        check(remaining[0] === deadline[0], "counter preserves most significant bit");
        if (WATCHDOG_WIDTH > 1) begin
            cycle(); check(remaining[0] === (deadline[0]-1'b1), "counter decrements across top bit");
        end
        if (WATCHDOG_WIDTH == 16) begin
            reset_channel(0); deadline[0] = 16'hffff; commit[0] = 1;
            cycle(); commit[0] = 0;
            for (elapsed = 1; elapsed <= 65535; elapsed = elapsed + 1) begin
                #1;
                check(timed_out[0] === (elapsed == 65535), "maximum production-width deadline");
                cycle();
            end
            check(error[0] && remaining[0] == 0, "maximum deadline expires without wrapping");
        end
        $display("PASS guard width=%0d checks=%0d: SAFE, arbitration, watchdog, release, isolation", WATCHDOG_WIDTH, checks);
        $finish;
    end
endmodule
