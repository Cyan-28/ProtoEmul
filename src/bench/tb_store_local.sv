`timescale 1ns/1ps
module tb_store_local;
    parameter integer DEPTH=32, USE_LATCHES=1, SEED=1;
    reg clk=0, reset_n=0;
    reg [1:0] local_n=3, locked=0, promote=0;
    reg wr=0, channel=0;
    reg [4:0] addr=0, fetch_addr_0=0, fetch_addr_1=0;
    reg [15:0] data=0;
    wire accept, reject, pending, owner;
    wire [1:0] bank, promoted;
    wire [15:0] fetch[0:1];
    wire ref_accept, ref_reject, ref_pending, ref_owner;
    wire [1:0] ref_bank, ref_promoted;
    wire [15:0] ref_fetch[0:1];
    integer checks=0, i, c, reset_target, phase;
    reg compare_enabled=0;
    reg [31:0] rng=SEED;

    pe_program_store_local #(.DEPTH(DEPTH), .USE_LATCHES(USE_LATCHES)) dut (.fetch_second_i(2'b0), 
        .clk_i(clk), .reset_n_i(reset_n), .channel_reset_n_i(local_n),
        .write_valid_i(wr), .write_channel_i(channel), .write_addr_i(addr), .write_data_i(data),
        .write_accept_o(accept), .write_reject_o(reject), .write_pending_o(pending), .pending_channel_o(owner),
        .staging_locked_i(locked), .promote_i(promote), .promote_accept_o(promoted), .active_bank_o(bank),
        .fetch_addr_0_i(fetch_addr_0), .fetch_addr_0_bank_1_i(fetch_addr_0), .fetch_addr_1_i(fetch_addr_1), .fetch_addr_1_bank_1_i(fetch_addr_1),
        .away_addr_0_i(fetch_addr_0), .away_addr_1_i(fetch_addr_1), .away_far_i(2'b0), .away_data_0_o(), .away_data_1_o(),
        .fetch_data_0_o(fetch[0]), .fetch_data_1_o(fetch[1])
    );
    pe_program_store #(.DEPTH(DEPTH), .USE_LATCHES(USE_LATCHES)) reference_store (
        .clk_i(clk), .reset_n_i(reset_n),
        .write_valid_i(wr), .write_channel_i(channel), .write_addr_i(addr), .write_data_i(data),
        .write_accept_o(ref_accept), .write_reject_o(ref_reject), .write_pending_o(ref_pending), .pending_channel_o(ref_owner),
        .staging_locked_i(locked), .promote_i(promote), .promote_accept_o(ref_promoted), .active_bank_o(ref_bank),
        .fetch_addr_0_i(fetch_addr_0), .fetch_addr_1_i(fetch_addr_1),
        .fetch_data_0_o(ref_fetch[0]), .fetch_data_1_o(ref_fetch[1])
    );
    task check(input bit ok, input string message);
        begin checks=checks+1; if (!ok) $fatal(1,"store_local D=%0d L=%0d: %s at %0t",DEPTH,USE_LATCHES,message,$time); end
    endtask
    task compare;
        begin
            if (compare_enabled) begin
                check({pending,promoted,bank} === {ref_pending,ref_promoted,ref_bank}, "baseline control equivalence");
                // Unlike the baseline, a word is refused while the last one is pending.
                if (pending && wr) check(!accept && reject===reset_n, "pending store refuses another word");
                else check({accept,reject} === {ref_accept,ref_reject}, "baseline admission");
                if (pending) check(owner===ref_owner,"baseline pending ownership");
                check(fetch[0]===ref_fetch[0] && fetch[1]===ref_fetch[1],"baseline data equivalence");
            end
        end
    endtask
    task tick;
        begin #2; compare; clk=1; #2; compare; clk=0; #2; compare; end
    endtask
    task write_word(input integer ch, input [15:0] value);
        begin channel=ch; data=value; wr=1; #1; check(accept,"write admitted"); tick; wr=0; tick; end
    endtask
    task swap(input integer ch);
        begin locked[ch]=1; promote[ch]=1; #1; check(promoted[ch],"promotion admitted"); tick; promote=0; locked=0; end
    endtask
    task prepare;
        begin
            reset_n=0; local_n=3; wr=0; locked=0; promote=0;
            addr=0; fetch_addr_0=0; fetch_addr_1=0; tick; reset_n=1;
            for (integer j=0;j<2;j=j+1) begin
                write_word(j,16'h1000+j); swap(j); write_word(j,16'h2000+j);
            end
            check(bank==3,"both baseline banks selected");
        end
    endtask
    initial begin
        // Fully initialize both banks before comparison: no unknown-equals-unknown
        // result can stand in for checking stored data.
        tick; reset_n=1;
        for (c=0;c<2;c=c+1) begin
            for (i=0;i<DEPTH;i=i+1) begin addr=i; write_word(c,16'h1000+c*256+i); end
            swap(c);
            for (i=0;i<DEPTH;i=i+1) begin addr=i; write_word(c,16'h2000+c*256+i); end
        end
        compare_enabled=1;
        // Deterministic random traffic, including invalid 16-word addresses,
        // locks, write/promotion races, and global reset with initialized memory.
        for (i=0;i<10000;i=i+1) begin
            rng = rng ^ (rng << 13); rng = rng ^ (rng >> 17); rng = rng ^ (rng << 5);
            wr=rng[0] && !pending; channel=rng[1]; addr=rng[6:2]; data=rng[31:16];
            locked=rng[8:7]; promote=rng[10:9];
            fetch_addr_0=rng[15:11]; fetch_addr_1=rng[20:16];
            reset_n=(i%997!=996);
            tick;
        end
        compare_enabled=0;

        // Reset each channel, in each clock phase, while either channel owns the
        // write in flight. In high phase reset is a short pulse with NO posedge:
        // cancellation must latch and cannot revive when reset is deasserted.
        for (c=0;c<2;c=c+1)
        for (reset_target=0;reset_target<2;reset_target=reset_target+1)
        for (phase=0;phase<2;phase=phase+1) begin
            prepare;
            channel=c; data=16'hbeef; wr=1; #2; clk=1; #2; wr=0;
            check(pending && owner==c,"owned pending write before reset");
            if (phase==1) begin clk=0; #2; end
            local_n[reset_target]=0; #1;
            check(bank[reset_target]==0 && fetch[reset_target]==0,"reset pointer and masked fetch");
            check(bank[1-reset_target]==1 && fetch[1-reset_target]==16'h1000+1-reset_target,"peer pointer/read survives reset");
            check(pending==(c!=reset_target),"only matching pending write cancelled");
            local_n[reset_target]=1; #1;
            check(pending==(c!=reset_target),"deassertion cannot revive cancelled write");
            if (phase==0) begin clk=0; #2; end
            tick;
            if (c==reset_target) begin
                // Latch may already have committed during low phase. Reset
                // invalidates images, but storage contents remain technology-specific.
                check(fetch[c]==((phase==1 && USE_LATCHES) ? 16'hbeef : 16'h2000+c),"reset abort window exactly documented");
            end else begin
                swap(c); check(fetch[c]==16'hbeef,"peer pending write completed");
            end
        end

        // Reset-held target rejects writes/promotions while its peer loads and
        // promotes repeatedly. New peer acceptance may replace cancelled payload.
        for (c=0;c<2;c=c+1) begin
            prepare; local_n[c]=0; #1;
            channel=c; wr=1; locked[c]=1; promote[c]=1; #1;
            check(reject && !accept && !promoted[c],"reset target rejects write and promotion"); tick;
            wr=0; promote=0; locked=0;
            for (i=0;i<20;i=i+1) begin
                write_word(1-c,16'h3000+i); swap(1-c);
                check(fetch[1-c]==16'h3000+i && fetch[c]==0 && bank[c]==0,"peer live during prolonged reset");
            end
            local_n[c]=1; #1; check(!pending,"no stale pending on reset release");
            // Cancel own write during its high phase, then accept peer next edge.
            channel=c; wr=1; data=16'haaaa; #2; clk=1; #2; wr=0;
            local_n[c]=0; #1; clk=0; #1;
            write_word(1-c,16'hcafe); swap(1-c);
            check(fetch[1-c]==16'hcafe,"new peer capture after own cancellation");
            local_n[c]=1;
        end
        prepare; local_n=0; #1;
        check(bank==0 && !pending && fetch[0]==0 && fetch[1]==0,"simultaneous local reset");
        $display("PASS store_local DEPTH=%0d USE_LATCHES=%0d SEED=%0d checks=%0d: 10000 baseline cycles and reset/pending races",DEPTH,USE_LATCHES,SEED,checks);
        $finish;
    end
endmodule
