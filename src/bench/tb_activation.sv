`timescale 1ns/1ps
// Developer integration regression: actual four-bank store, two independent
// controllers/guards, queues and pin registers. Metadata is a per-bank fixture;
// no loader/CRC or programmable execution is claimed by this test.
module tb_activation;
    parameter integer DEPTH=32;
    parameter integer USE_LATCHES=1;
    reg clk=0, reset_n=0;
    reg [1:0] channel_reset_n=3;
    wire [1:0] channel_live = {2{reset_n}} & channel_reset_n;
    reg [1:0] ce=3, quiet=3, safe_req=0, effect_req=0, auto_req=0;
    reg [1:0] commit=0, image_ready=3, fault=0, deny_promote=0, wrong_selection=0;
    reg [7:0] deadline[0:1];
    reg [15:0] offered_tag[0:1];
    reg [15:0] tags[0:3];
    reg [3:0] metadata_valid=0;
    reg [1:0] flush_policy[0:1];
    reg [1:0] host_push=0, host_pop=0, prog_pop=0, prog_push=0;
    reg [7:0] host_data[0:1], prog_data[0:1];
    reg [3:0] pin_data[0:1], pin_oe[0:1];
    reg write_valid=0, write_channel=0;
    reg [4:0] write_addr=0;
    reg [15:0] write_data=0;
    wire write_accept, write_reject, write_pending, pending_channel;
    wire [1:0] bank, locked, promote, store_promote_accept;
    wire [15:0] fetch[0:1];
    wire [1:0] ca, cr, capture, expired, init, success, abort_update;
    wire [1:0] ins_accept, auto_accept, safe_accept, execution_allowed;
    wire [1:0] valid, held, error, safe_flag, drain, pin_hold, target;
    wire [15:0] captured_tag[0:1];
    wire [1:0] host_accept, host_retry, host_block, rx_accept, rx_retry;
    wire [1:0] tx_ready, tx_accept, rx_ready, program_rx_accept, pending;
    wire [7:0] tx_byte[0:1], rx_byte[0:1];
    wire [1:0] applied_flush[0:1];
    wire [2:0] tx_count[0:1], rx_count[0:1];
    wire [3:0] pad_data[0:1], pad_oe[0:1];
    integer checks=0, promotions[0:1], initializations[0:1], releases[0:1];
    integer c, n, mask, baseline;
    reg [3:0] held_data[0:1], held_oe[0:1];

    pe_program_store_local #(.DEPTH(DEPTH), .USE_LATCHES(USE_LATCHES)) store (.fetch_second_i(2'b0), 
        .clk_i(clk), .reset_n_i(reset_n), .channel_reset_n_i(channel_reset_n), .write_valid_i(write_valid),
        .write_channel_i(write_channel), .write_addr_i(write_addr), .write_data_i(write_data),
        .write_accept_o(write_accept), .write_reject_o(write_reject),
        .write_pending_o(write_pending), .pending_channel_o(pending_channel),
        .staging_locked_i(locked), .promote_i(promote & ~deny_promote),
        .promote_accept_o(store_promote_accept), .active_bank_o(bank),
        .fetch_addr_0_i(5'd0), .fetch_addr_0_bank_1_i(5'd0), .fetch_addr_1_i(5'd0), .fetch_addr_1_bank_1_i(5'd0),
        .away_addr_0_i(5'd0), .away_addr_1_i(5'd0), .away_far_i(2'b0), .away_data_0_o(), .away_data_1_o(),
        .fetch_data_0_o(fetch[0]), .fetch_data_1_o(fetch[1])
    );
    genvar g;
    generate for (g=0; g<2; g=g+1) begin : channels
        wire requested_effect = effect_req[g] || (prog_pop[g] && tx_ready[g]) ||
                                 (prog_push[g] && rx_ready[g]);
        pe_activation #(.WATCHDOG_WIDTH(8), .TAG_WIDTH(16)) dut (.keep_i(1'b0), .cancel_o(), .revoke_i(1'b0), 
            .clk_i(clk), .reset_n_i(channel_live[g]), .execution_enable_i(ce[g]),
            .quiescent_i(quiet[g]), .safe_request_i(safe_req[g]),
            .instruction_effect_i(requested_effect), .autonomous_effect_i(auto_req[g]),
            .instruction_effect_accept_o(ins_accept[g]),
            .autonomous_effect_accept_o(auto_accept[g]), .safe_accept_o(safe_accept[g]),
            .execution_allowed_o(execution_allowed[g]),
            .commit_i(commit[g]), .image_ready_i(image_ready[g]), .timeout_i(deadline[g]),
            .expected_tag_i(offered_tag[g]), .commit_accept_o(ca[g]), .commit_reject_o(cr[g]),
            .active_bank_i(bank[g] ^ wrong_selection[g]), .promote_o(promote[g]),
            .promote_accept_i(store_promote_accept[g]), .staging_locked_o(locked[g]),
            .resident_valid_i(metadata_valid[2*g+bank[g]]),
            .resident_tag_i(tags[2*g+bank[g]]), .activation_fault_i(fault[g]),
            .initialize_o(init[g]), .activation_success_o(success[g]),
            .activation_abort_o(abort_update[g]), .boundary_capture_o(capture[g]),
            .timeout_o(expired[g]), .pin_hold_o(pin_hold[g]), .active_valid_o(valid[g]),
            .safe_o(safe_flag[g]), .drain_o(drain[g]), .held_o(held[g]), .error_o(error[g]),
            .target_bank_o(target[g]), .expected_tag_o(captured_tag[g])
        );
        pe_channel_queues #(.DEPTH(4)) queues (.cancel_i(1'b0), 
            .clk_i(clk), .reset_n_i(channel_live[g]), .commit_accept_i(ca[g]),
            .commit_flush_i(flush_policy[g]), .activation_success_i(success[g]),
            .activation_abort_i(abort_update[g]), .update_pending_o(pending[g]),
            .frozen_flush_o(), .activation_consumed_o(), .flush_applied_o(applied_flush[g]),
            .host_tx_push_i(host_push[g]), .host_tx_data_i(host_data[g]),
            .host_tx_accept_o(host_accept[g]), .host_tx_retry_flush_o(host_retry[g]),
            .host_tx_would_block_o(host_block[g]), .host_rx_pop_i(host_pop[g]),
            .host_rx_data_o(rx_byte[g]), .host_rx_accept_o(rx_accept[g]),
            .host_rx_retry_flush_o(rx_retry[g]), .host_rx_would_block_o(),
            .program_allow_i(ins_accept[g]), .program_tx_pop_i(prog_pop[g]),
            .program_tx_ready_o(tx_ready[g]), .program_tx_accept_o(tx_accept[g]),
            .program_tx_data_o(tx_byte[g]), .program_rx_push_i(prog_push[g]),
            .program_rx_data_i(prog_data[g]), .program_rx_ready_o(rx_ready[g]),
            .program_rx_accept_o(program_rx_accept[g]), .tx_empty_o(), .tx_full_o(),
            .rx_empty_o(), .rx_full_o(), .tx_count_o(tx_count[g]), .rx_count_o(rx_count[g])
        );
        pe_pin_bank #(.PINS(4)) pins (
            .clk_i(clk), .reset_n_i(channel_live[g]), .hold_i(pin_hold[g]),
            .write_i(effect_req[g] && ins_accept[g]), .mask_i(4'hf),
            .data_i(pin_data[g]), .oe_i(pin_oe[g]), .open_drain_i(4'b0),
            .write_accept_o(), .data_o(pad_data[g]), .oe_o(pad_oe[g])
        );
    end endgenerate

    task check(input bit condition, input string message);
        begin
            checks=checks+1;
            if (!condition) $fatal(1, "activation D=%0d L=%0d: %s at %0t", DEPTH, USE_LATCHES, message, $time);
        end
    endtask
    task tick;
        begin #4; clk=1; #2; clk=0; #2; end
    endtask
    // Contracts monitored on every edge, including tests of rejected operations.
    always @(posedge clk) if (reset_n) begin
        for (integer j=0; j<2; j=j+1) begin
            if (store_promote_accept[j]) promotions[j]=promotions[j]+1;
            if (init[j]) initializations[j]=initializations[j]+1;
            if (success[j]) releases[j]=releases[j]+1;
            check(!(capture[j] || held[j] || expired[j]) ||
                  !(ins_accept[j] || auto_accept[j] || execution_allowed[j]), "no old effects while held/capturing/expiring");
            check(!(capture[j] || held[j] || expired[j]) || pin_hold[j], "pin hold asserted throughout activation/error");
            check(!success[j] || (held[j] && valid[j]==0 && bank[j]==target[j]), "release only after selected bank matches");
            check(!error[j] || (locked[j] && !valid[j] && !success[j] && !promote[j]), "ERROR locked and invalid");
            if (pin_hold[j]) begin held_data[j]=pad_data[j]; held_oe[j]=pad_oe[j]; end
        end
        // Post-edge observation is correct for register stability, not handshakes.
        begin : held_monitor
            reg [1:0] was_held;
            was_held=pin_hold;
            #1;
            for (integer k=0; k<2; k=k+1)
                if (was_held[k]) check(pad_data[k]===held_data[k] && pad_oe[k]===held_oe[k], "held data AND OE unchanged");
        end
    end
    task reset_all;
        begin
            reset_n=0; channel_reset_n=3; commit=0; safe_req=0; effect_req=0; auto_req=0;
            host_push=0; host_pop=0; prog_pop=0; prog_push=0;
            fault=0; deny_promote=0; wrong_selection=0; write_valid=0; ce=3; quiet=3; image_ready=3;
            metadata_valid=15;
            for (integer j=0; j<2; j=j+1) begin
                deadline[j]=8; offered_tag[j]=16'h100+j;
                tags[2*j]=16'h200+j; tags[2*j+1]=16'h100+j;
                flush_policy[j]=0; pin_data[j]=j+5; pin_oe[j]=j+9;
                host_data[j]=8'ha0+j; prog_data[j]=8'hb0+j;
                promotions[j]=0; initializations[j]=0; releases[j]=0;
            end
            tick; reset_n=1; #1;
            check(valid==0 && bank==0 && execution_allowed==0 && pad_oe[0]==0 && pad_oe[1]==0, "reset bootstrap held and invalid");
        end
    endtask
    task load_word(input integer channel, input [15:0] word_value);
        begin
            write_channel=channel; write_data=word_value; write_valid=1; #1;
            check(write_accept, "staging write accepted"); tick; write_valid=0; tick;
        end
    endtask
    task finish_activation(input integer channel);
        begin
            #1; check(promote[channel] && locked[channel], "promotion phase");
            tick; check(init[channel] && !valid[channel], "initialize selected image while invalid");
            tick; check(success[channel] && held[channel], "resident checks pass before release");
            tick; check(valid[channel] && !held[channel] && !locked[channel], "released once, old bank reusable");
        end
    endtask
    task bootstrap(input integer channel);
        begin
            commit[channel]=1; #1;
            check(ca[channel] && capture[channel] && !ins_accept[channel], "reset-only bootstrap capture");
            tick; commit[channel]=0; finish_activation(channel);
        end
    endtask
    task boot_pair;
        begin
            reset_all; load_word(0,16'h1234); load_word(1,16'h5678);
            bootstrap(0); bootstrap(1);
            check(fetch[0]==16'h1234 && fetch[1]==16'h5678, "actual program banks selected");
            effect_req=3; tick; effect_req=0;
            check(pad_data[0]==5 && pad_oe[0]==9 && pad_data[1]==6 && pad_oe[1]==10, "execution resumes with explicit pin writes");
        end
    endtask
    task request_safe_update(input integer channel);
        begin
            offered_tag[channel]=tags[2*channel+!bank[channel]];
            safe_req[channel]=1; tick; safe_req[channel]=0;
            commit[channel]=1; #1; check(ca[channel] && capture[channel], "live persistent SAFE capture");
            tick; commit[channel]=0;
        end
    endtask

    initial begin
        reset_all;
        // Neither invalid images nor zero deadlines get bootstrap privileges.
        commit=1; image_ready=2; #1; check(cr[0] && !ca[0], "incomplete image rejected"); tick;
        image_ready=3; deadline[0]=0; #1; check(cr[0] && !capture[0], "zero deadline rejected"); tick;
        commit=0; deadline[0]=8;
        // Stale activation fault and arbitrary old effects cannot launch from reset.
        effect_req=3; auto_req=3; quiet=0; ce=0; fault=3;
        tick; check(ins_accept==0 && auto_accept==0, "no unbootstrapped execution");
        fault=0; auto_req=0; effect_req=0; quiet=3;
        load_word(0,16'habcd); bootstrap(0);
        check(fetch[0]==16'habcd && !valid[1], "bootstrap affects only target channel with CE disabled");

        // Both channels may capture and promote together, including final queued
        // writes. A same-edge new write is fenced by the accepted commit lock.
        reset_all; load_word(0,16'h1111); load_word(1,16'h2222);
        commit=3; write_valid=1; #1;
        check(ca==3 && capture==3 && write_reject && !write_accept, "commit fences same-edge store write");
        tick; commit=0; write_valid=0; #1; check(promote==3, "parallel independent promotion");
        tick; check(bank==3 && init==3, "both real pointers changed");
        tick; check(success==3, "parallel resident checks"); tick;
        check(valid==3 && releases[0]==1 && releases[1]==1, "parallel activation completes once");

        // All four flush policies. Freeze both target tag and flush mask, block
        // old effects and issue explicit host retry only for selected queues.
        for (mask=0; mask<4; mask=mask+1) begin
            boot_pair;
            load_word(0,16'h9abc);
            host_push=3; prog_push=3; tick; host_push=0; prog_push=0;
            flush_policy[0]=mask;
            request_safe_update(0);
            offered_tag[0]=16'hdead; flush_policy[0]=~mask; commit[0]=1;
            effect_req=3; pin_data[0]=15; pin_oe[0]=0;
            // Peer still executes and loads its own inactive bank during hold.
            write_valid=1; write_channel=1; write_data=16'hbeef; #1;
            check(write_accept && ins_accept[1] && !ins_accept[0] && cr[0] && !ca[0], "peer progress and repeat commit rejected during promotion");
            tick; write_valid=0; commit=0;
            check(fetch[0]==16'h9abc && fetch[1]==16'h5678 && init[0], "selection changed only target");
            check(captured_tag[0]==16'h200, "expected tag frozen across host changes");
            tick;
            host_push=1; host_pop=1; #1;
            check(success[0] && applied_flush[0]==mask, "frozen flush applied after resident check");
            check(host_retry[0]==((mask&1)!=0) && rx_retry[0]==((mask&2)!=0), "explicit affected-queue retry");
            check(host_accept[0]==((mask&1)==0) && rx_accept[0]==((mask&2)==0), "unaffected host accesses proceed");
            if ((mask&2)==0) check(rx_byte[0]==8'hb0, "preserved RX payload");
            tick; host_push=0; host_pop=0; effect_req=0;
            check(tx_count[0]==((mask&1)?0:2) && rx_count[0]==0, "flush or accepted host operation count");
            check(tx_count[1]==1 && rx_count[1]==1 && pad_data[0]==5 && pad_oe[0]==9, "peer queues and held pad preserved");
            check(promotions[0]==2 && initializations[0]==2 && releases[0]==2, "one promotion/init/release per activation");
            repeat (3) tick;
            check(releases[0]==2 && !pending[0], "no repeated success/flush");
            // Validate preserved TX order, not just count.
            if ((mask&1)==0) begin
                prog_pop[0]=1; #1; check(tx_accept[0] && tx_byte[0]==8'ha0, "first preserved TX byte"); tick;
                #1; check(tx_accept[0] && tx_byte[0]==8'ha0, "second accepted TX byte"); tick; prog_pop=0;
            end
        end

        // Unsafe drain can consume queued bytes, including at CE stalls for the
        // watchdog. Fresh SAFE on edge T wins; actual pointer stays old until hold.
        boot_pair; host_push=1; tick; host_push=0;
        offered_tag[0]=16'h200; deadline[0]=3; flush_policy[0]=1; commit=1;
        #1; check(ca[0] && !capture[0], "unsafe commit starts drain"); tick; commit=0;
        prog_pop=1; #1; check(tx_accept[0] && applied_flush[0]==0, "drain consumes bytes before flush"); tick; prog_pop=0;
        ce[0]=0; tick; ce[0]=1; safe_req[0]=1; #1;
        check(capture[0] && !expired[0], "fresh SAFE wins final watchdog edge"); tick; safe_req=0;
        finish_activation(0);

        // Deadline is in system clocks, with no retirements or autonomous work.
        boot_pair; host_push=1; tick; host_push=0;
        ce[0]=0; deadline[0]=3; commit=1; flush_policy[0]=3;
        tick; commit=0; repeat (2) begin check(!error[0], "not expired early"); tick; end
        #1; check(expired[0] && !capture[0], "expires exactly edge T"); tick;
        check(error[0] && bank[0]==1 && pending[0] && tx_count[0]==1, "timeout retains old bank, pending clears next edge");
        tick; check(!pending[0] && tx_count[0]==1 && applied_flush[0]==0, "registered abort without flush");
        // Peer completes a real update while channel 0 remains in sticky ERROR.
        load_word(1,16'hcafe); request_safe_update(1); finish_activation(1);
        check(fetch[1]==16'hcafe && error[0] && bank[0]==1, "peer activation independent of ERROR");
        commit=1; safe_req=1; ce=3; repeat (4) tick;
        check(error[0] && !ca[0] && cr[0] && locked[0], "ERROR reset-only and write-locked");

        // Failure at each activation phase: pre-promotion keeps old pointer;
        // post-promotion keeps new pointer invalid. No failure flushes queues.
        for (n=0; n<7; n=n+1) begin
            boot_pair; host_push=1; tick; host_push=0; flush_policy[0]=3;
            request_safe_update(0);
            if (n==0) fault[0]=1;
            if (n==1) deny_promote[0]=1;
            if (n>=2) tick;
            if (n==2) fault[0]=1;
            if (n>=3) tick;
            if (n==3) tags[0]=16'hbad;
            if (n==4) metadata_valid[0]=0;
            if (n==5) fault[0]=1;
            if (n==6) wrong_selection[0]=1;
            #1; check(!success[0] && abort_update[0], "failure suppresses release and flush"); tick;
            check(error[0] && !valid[0] && bank[0]==(n<2) && tx_count[0]==1 && !pending[0], "failure pointer exposure and queue preservation");
            fault=0; deny_promote=0; wrong_selection=0; tags[0]=16'h200; metadata_valid=15;
            repeat (3) tick; check(error[0] && locked[0], "repairing inputs cannot escape ERROR");
        end

        // A final accepted store write settles before the promotion phase.
        reset_all; write_valid=1; write_channel=0; write_data=16'hf00d;
        tick; write_valid=0; commit=1; tick; commit=0;
        // The pipeline has drained by promotion, so this legal last write works.
        finish_activation(0); check(fetch[0]==16'hf00d, "last accepted write settles before promotion");

        // Reset at every boundary aborts without exposing a valid image. Memory
        // content is deliberately not asserted across reset (latch/DFF differ).
        for (n=0; n<4; n=n+1) begin
            boot_pair; request_safe_update(0); repeat (n) tick;
            reset_n=0; #1; check(!valid[0] && pad_oe[0]==0 && bank==0, "reset aborts activation and releases driver");
            tick; reset_n=1; #1; check(execution_allowed==0 && !error[0], "reset returns to bootstrap only");
        end
        // Local reset at RUN, DRAIN, PROMOTE, INIT, CHECK and either side of a
        // failed promotion. Both directions exercise real peer reactivation.
        for (c=0;c<2;c=c+1) for (n=0;n<7;n=n+1) begin
            boot_pair;
            host_push=3; prog_push=3; tick; host_push=0; prog_push=0;
            flush_policy[c]=3;
            if (n==1) begin
                ce[c]=0; quiet[c]=0; commit[c]=1; tick; commit=0;
                check(drain[c],"local reset test entered drain");
            end
            if (n>=2) begin
                request_safe_update(c);
                if (n==3 || n==4 || n==6) tick;
                if (n==4 || n==6) tick;
                if (n==5 || n==6) begin
                    fault[c]=1; tick; fault=0; check(error[c],"local reset test entered ERROR");
                end
            end
            baseline=releases[c];
            // Loader stub invalidates BOTH local images on reset. Future loader
            // must implement this; persistent word contents cannot make ready.
            channel_reset_n[c]=0; metadata_valid[2*c +: 2]=0; image_ready[c]=0; #1;
            check(!valid[c] && !error[c] && !pending[c] && bank[c]==0 &&
                  tx_count[c]==0 && rx_count[c]==0 && pad_oe[c]==0, "local reset clears only its channel state");
            check(valid[1-c] && bank[1-c]==1 && tx_count[1-c]==1 && rx_count[1-c]==1 &&
                  pad_data[1-c]==6-c && pad_oe[1-c]==10-c, "peer state unchanged across local reset assertion");
            check(fetch[1-c]==(c==0?16'h5678:16'h1234),"peer program fetch unchanged");
            tick;
            check(releases[c]==baseline,"reset cancels pending release/flush");
            // Consume the peer's bytes while reset is held: payloads survive,
            // and neither execution nor host response is blocked by peer reset.
            prog_pop[1-c]=1; host_pop[1-c]=1; #1;
            check(tx_accept[1-c] && tx_byte[1-c]==8'ha0+1-c &&
                  rx_accept[1-c] && rx_byte[1-c]==8'hb0+1-c,"peer FIFO traffic during local reset");
            tick; prog_pop=0; host_pop=0;
            load_word(1-c,16'hd000+n); request_safe_update(1-c); finish_activation(1-c);
            check(fetch[1-c]==16'hd000+n && valid[1-c],"peer image update during held local reset");
            channel_reset_n[c]=1; ce[c]=1; quiet[c]=1; commit[c]=1; #1;
            check(cr[c] && !ca[c] && !execution_allowed[c],"reset invalidation requires fresh image transfer");
            tick; commit=0;
            load_word(c,16'he000+n); metadata_valid[2*c+1]=1; image_ready[c]=1;
            offered_tag[c]=tags[2*c+1]; bootstrap(c);
            check(fetch[c]==16'he000+n && valid[c] && fetch[1-c]==16'hd000+n,
                  "local recovery bootstraps fresh image without disturbing peer");
        end
        $display("PASS activation DEPTH=%0d USE_LATCHES=%0d checks=%0d: bank selection, two channels, pins, flush, failures and local reset", DEPTH, USE_LATCHES, checks);
        $finish;
    end
endmodule
