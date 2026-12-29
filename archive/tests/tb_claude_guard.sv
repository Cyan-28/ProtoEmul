`timescale 1ns/1ps
// Independent guard acceptance tests for pe_safe_drain, written from the contract
// in docs/development-notes/gpt-guard-handoff.md. The lead testbench is not reused.
//
// Sampling rule: every handshake is combinational and is consumed by the register
// update at the same rising edge. Inputs are therefore driven after a negedge and
// the combinational outputs are read in that low phase, before the edge they govern.
module tb_claude_guard;
    parameter integer WATCHDOG_WIDTH = 8;

    reg clk = 1'b0;
    reg reset_n = 1'b0;
    reg exec_en = 1'b1, quiescent = 1'b1, safe_req = 1'b0;
    reg instr_eff = 1'b0, auto_eff = 1'b0;
    reg commit = 1'b0, image_ready = 1'b1;
    reg [WATCHDOG_WIDTH-1:0] timeout = 8'd4;
    reg act_complete = 1'b0, act_failed = 1'b0;

    wire instr_acc, auto_acc, safe_acc, exec_allowed;
    wire commit_acc, commit_rej, capture, timed_out, rel;
    wire safe_s, drain_s, held_s, error_s;
    wire [WATCHDOG_WIDTH-1:0] remaining;

    // Second instance for local-reset isolation.
    reg reset_n_b = 1'b0, commit_b = 1'b0;
    wire capture_b, timed_out_b, drain_b, error_b;
    wire [WATCHDOG_WIDTH-1:0] remaining_b;

    integer errors = 0;
    integer k;
    reg [WATCHDOG_WIDTH-1:0] seen_remaining;

    pe_safe_drain #(.WATCHDOG_WIDTH(WATCHDOG_WIDTH)) dut (.keep_i(1'b0), .cancel_o(), .revoke_i(1'b0), 
        .clk_i(clk), .reset_n_i(reset_n),
        .execution_enable_i(exec_en), .quiescent_i(quiescent),
        .safe_request_i(safe_req),
        .instruction_effect_i(instr_eff), .autonomous_effect_i(auto_eff),
        .instruction_effect_accept_o(instr_acc), .autonomous_effect_accept_o(auto_acc),
        .safe_accept_o(safe_acc), .execution_allowed_o(exec_allowed),
        .commit_i(commit), .image_ready_i(image_ready), .timeout_i(timeout),
        .commit_accept_o(commit_acc), .commit_reject_o(commit_rej),
        .boundary_capture_o(capture), .timeout_o(timed_out),
        .activation_complete_i(act_complete), .activation_failed_i(act_failed),
        .release_o(rel), .safe_o(safe_s), .drain_o(drain_s),
        .held_o(held_s), .error_o(error_s), .remaining_o(remaining)
    );

    pe_safe_drain #(.WATCHDOG_WIDTH(WATCHDOG_WIDTH)) peer (.keep_i(1'b0), .cancel_o(), .revoke_i(1'b0), 
        .clk_i(clk), .reset_n_i(reset_n_b),
        .execution_enable_i(1'b0), .quiescent_i(1'b1), .safe_request_i(1'b0),
        .instruction_effect_i(1'b0), .autonomous_effect_i(1'b0),
        .instruction_effect_accept_o(), .autonomous_effect_accept_o(),
        .safe_accept_o(), .execution_allowed_o(),
        .commit_i(commit_b), .image_ready_i(1'b1), .timeout_i(8'd200),
        .commit_accept_o(), .commit_reject_o(),
        .boundary_capture_o(capture_b), .timeout_o(timed_out_b),
        .activation_complete_i(1'b0), .activation_failed_i(1'b0),
        .release_o(), .safe_o(), .drain_o(drain_b),
        .held_o(), .error_o(error_b), .remaining_o(remaining_b)
    );

    always #5 clk = ~clk;

    task check(input cond, input [511:0] name);
        begin
            if (!cond) begin
                errors = errors + 1;
                $display("FAIL: %0s (t=%0t)", name, $time);
            end
        end
    endtask

    task edge_step;
        begin
            @(posedge clk); #1;
        end
    endtask

    // Drive a clean SAFE declaration and leave it set.
    task declare_safe;
        begin
            @(negedge clk);
            exec_en = 1'b1; quiescent = 1'b1; safe_req = 1'b1;
            instr_eff = 1'b0; auto_eff = 1'b0;
            #1;
            check(safe_acc === 1'b1, "G1: fresh effect-free SAFE is accepted");
            edge_step;
            @(negedge clk);
            safe_req = 1'b0;
            #1;
            check(safe_s === 1'b1, "G1: SAFE flag is set after retirement");
        end
    endtask

    task local_reset;
        begin
            @(negedge clk);
            reset_n = 1'b0;
            commit = 1'b0; safe_req = 1'b0; instr_eff = 1'b0; auto_eff = 1'b0;
            act_complete = 1'b0; act_failed = 1'b0; exec_en = 1'b1; quiescent = 1'b1;
            edge_step;
            @(negedge clk);
            reset_n = 1'b1;
            edge_step;
        end
    endtask

    initial begin
        repeat (2) @(negedge clk);
        reset_n = 1'b1; reset_n_b = 1'b1;
        @(negedge clk);

        // ---- G1: persistent SAFE survives stalls and pure delays ----
        declare_safe;
        for (k = 0; k < 6; k = k + 1) begin
            @(negedge clk);
            safe_req = 1'b0; instr_eff = 1'b0; auto_eff = 1'b0;
            edge_step;
        end
        check(safe_s === 1'b1, "G1: SAFE persists across stalled and idle cycles");

        // Execution disabled must not clear a preserved declaration.
        @(negedge clk); exec_en = 1'b0; edge_step;
        check(safe_s === 1'b1, "G1: disabling execution does not clear SAFE");
        @(negedge clk); exec_en = 1'b1;

        // ---- G2: an accepted effect clears SAFE ----
        @(negedge clk);
        instr_eff = 1'b1;
        #1;
        check(instr_acc === 1'b1, "G2: instruction effect accepted when no swap pending");
        edge_step;
        @(negedge clk);
        instr_eff = 1'b0;
        #1;
        check(safe_s === 1'b0, "G2: accepted instruction effect clears SAFE");

        // An autonomous effect also clears it, independently of execution enable.
        declare_safe;
        @(negedge clk);
        exec_en = 1'b0; auto_eff = 1'b1;
        #1;
        check(auto_acc === 1'b1, "G2: autonomous effect accepted with execution disabled");
        edge_step;
        @(negedge clk);
        auto_eff = 1'b0; exec_en = 1'b1;
        #1;
        check(safe_s === 1'b0, "G2: accepted autonomous effect clears SAFE");

        // Pending autonomous work blocks a usable declaration.
        @(negedge clk);
        quiescent = 1'b0; safe_req = 1'b1;
        #1;
        check(safe_acc === 1'b0, "G2: SAFE refused while autonomous work is pending");
        edge_step;
        @(negedge clk);
        safe_req = 1'b0; quiescent = 1'b1;

        // ---- G3: a valid boundary wins over a competing effect at commit ----
        declare_safe;
        @(negedge clk);
        commit = 1'b1; image_ready = 1'b1; timeout = 8'd4;
        instr_eff = 1'b1; auto_eff = 1'b1;
        #1;
        check(commit_acc === 1'b1, "G3: commit accepted in RUN with ready image");
        check(capture === 1'b1, "G3: boundary captured on the commit edge");
        check(exec_allowed === 1'b0, "G3: capture vetoes old-program execution");
        check(instr_acc === 1'b0 && auto_acc === 1'b0,
              "G3: competing effects refused on the capture edge");
        edge_step;
        @(negedge clk);
        commit = 1'b0; instr_eff = 1'b0; auto_eff = 1'b0;
        #1;
        check(held_s === 1'b1 && error_s === 1'b0, "G3: capture moves to HELD");
        check(safe_s === 1'b0, "G3: capture consumes the declaration");

        // Release back to RUN.
        @(negedge clk);
        act_complete = 1'b1;
        #1;
        check(rel === 1'b1, "G3: release asserted on successful activation");
        edge_step;
        @(negedge clk);
        act_complete = 1'b0;
        #1;
        check(held_s === 1'b0 && safe_s === 1'b0, "G3: release returns to RUN without SAFE");

        // ---- G4: execution disabled for the whole interval still expires ----
        local_reset;
        @(negedge clk);
        exec_en = 1'b0; quiescent = 1'b1; safe_req = 1'b0;
        commit = 1'b1; timeout = 8'd5;
        #1;
        check(commit_acc === 1'b1, "G4: commit accepted with execution disabled");
        check(capture === 1'b0, "G4: no boundary available, drain must start");
        edge_step;
        @(negedge clk);
        commit = 1'b0;
        #1;
        check(drain_s === 1'b1 && remaining === 8'd5, "G4: drain loaded with T");
        // Edges 1..T-1 must not raise ERROR; edge T must.
        for (k = 1; k < 5; k = k + 1) begin
            edge_step;
            check(error_s === 1'b0, "G4: no early ERROR before edge T");
            @(negedge clk);
        end
        edge_step;
        check(error_s === 1'b1, "G4: ERROR raised exactly at edge T with execution disabled");

        // ---- G8: ERROR is sticky against every stimulus except reset ----
        @(negedge clk);
        exec_en = 1'b1; quiescent = 1'b1; safe_req = 1'b1;
        commit = 1'b1; instr_eff = 1'b1; auto_eff = 1'b1; act_complete = 1'b1;
        #1;
        check(exec_allowed === 1'b0, "G8: ERROR forbids execution");
        check(instr_acc === 1'b0 && auto_acc === 1'b0, "G8: ERROR refuses effects");
        check(safe_acc === 1'b0, "G8: ERROR refuses a new SAFE declaration");
        check(commit_acc === 1'b0 && commit_rej === 1'b1, "G8: ERROR rejects commit");
        repeat (4) edge_step;
        check(error_s === 1'b1, "G8: ERROR remains sticky");
        @(negedge clk);
        safe_req = 1'b0; commit = 1'b0; instr_eff = 1'b0; auto_eff = 1'b0;
        act_complete = 1'b0;

        local_reset;
        check(error_s === 1'b0 && safe_s === 1'b0, "G8: local reset exits ERROR without SAFE");

        // ---- G5: T = 1 expires on the very next edge ----
        @(negedge clk);
        exec_en = 1'b0; safe_req = 1'b0; commit = 1'b1; timeout = 8'd1;
        #1;
        check(commit_acc === 1'b1, "G5: commit accepted with T=1");
        edge_step;
        @(negedge clk);
        commit = 1'b0;
        #1;
        check(drain_s === 1'b1 && remaining === 8'd1, "G5: T=1 loads a one-cycle deadline");
        edge_step;
        check(error_s === 1'b1, "G5: T=1 reaches ERROR at edge 1");

        // ---- G6: a boundary available at expiry beats the deadline ----
        local_reset;
        @(negedge clk);
        exec_en = 1'b0; commit = 1'b1; timeout = 8'd3;
        #1;
        edge_step;
        @(negedge clk);
        commit = 1'b0;
        edge_step;              // edge 1
        @(negedge clk);
        edge_step;              // edge 2
        @(negedge clk);
        #1;
        check(remaining === 8'd1, "G6: counter reaches the expiry edge");
        // Supply a fresh effect-free SAFE exactly on the expiry edge.
        exec_en = 1'b1; quiescent = 1'b1; safe_req = 1'b1;
        #1;
        check(capture === 1'b1, "G6: boundary capture asserted at expiry");
        check(timed_out === 1'b0, "G6: expiry suppressed by the boundary");
        edge_step;
        check(held_s === 1'b1 && error_s === 1'b0, "G6: boundary at expiry wins over ERROR");
        @(negedge clk);
        safe_req = 1'b0;

        // ---- G7: repeated commits are rejected and cannot extend the deadline ----
        local_reset;
        @(negedge clk);
        exec_en = 1'b0; commit = 1'b1; timeout = 8'd6;
        #1;
        edge_step;
        @(negedge clk);
        #1;
        seen_remaining = remaining;
        // Re-assert commit with a much larger timeout during DRAIN.
        commit = 1'b1; timeout = 8'd200;
        #1;
        check(commit_acc === 1'b0 && commit_rej === 1'b1,
              "G7: commit during DRAIN is rejected");
        edge_step;
        @(negedge clk);
        commit = 1'b0; timeout = 8'd6;
        #1;
        check(remaining === (seen_remaining - 1'b1),
              "G7: rejected commit does not extend the deadline");

        // ---- G9: local reset isolation between two guard instances ----
        // Leave this instance draining, reset the peer, confirm no interaction.
        @(negedge clk);
        commit_b = 1'b1;
        edge_step;
        @(negedge clk);
        commit_b = 1'b0;
        #1;
        check(drain_b === 1'b1, "G9: peer instance is draining");
        #1;
        seen_remaining = remaining;
        reset_n_b = 1'b0;
        edge_step;
        @(negedge clk);
        reset_n_b = 1'b1;
        #1;
        check(drain_b === 1'b0 && error_b === 1'b0, "G9: peer reset returns peer to RUN");
        check(drain_s === 1'b1, "G9: this instance keeps draining across peer reset");
        check(remaining === (seen_remaining - 1'b1),
              "G9: peer reset does not disturb this deadline");

        if (errors == 0)
            $display("PASS claude-guard W=%0d: persistent SAFE, effect priority, watchdog, T=1, expiry, repeat commit, sticky ERROR, isolation", WATCHDOG_WIDTH);
        else
            $display("FAIL claude-guard W=%0d: %0d error(s)", WATCHDOG_WIDTH, errors);
        $finish;
    end
endmodule
