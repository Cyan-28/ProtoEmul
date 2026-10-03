`timescale 1ns/1ps
module tb_runtime_activation;
    reg clk=0;
    reg [1:0] reset_n=0, ce=3, safe=0, commit=0, fault=0, launch=0;
    reg [1:0] host_push=0, host_pop=0, rx_push=0, tx_pop=0;
    reg [7:0] timeout_value[0:1], first_delay[0:1], period[0:1];
    reg [5:0] count[0:1];
    reg [3:0] levels[0:1];
    reg [1:0] bank=0;
    wire [1:0] promote, locked, capture, expired, init, success, error, valid;
    wire [1:0] ca, cr, started, event_accept, done, active, host_accept, host_retry, rx_accept, tx_accept;
    wire [31:0] shift_tx[0:1], shift_rx[0:1];
    wire [3:0] rising[0:1], falling[0:1], pin_data[0:1], pin_oe[0:1];
    wire [7:0] rx_data[0:1], tx_data[0:1];
    wire [2:0] tx_count[0:1], rx_count[0:1];
    integer checks=0, events[0:1], initializations[0:1], peer_events, i;
    reg [3:0] held_data, held_oe;
    genvar g;
    generate for(g=0;g<2;g=g+1) begin : channels
        // Selection fixture only: real storage/reset already has its own tests.
        always @(posedge clk or negedge reset_n[g])
            if(!reset_n[g]) bank[g]<=0; else if(promote[g] && locked[g]) bank[g]<=!bank[g];
        pe_runtime_fixture dut (
            .clk_i(clk), .reset_n_i(reset_n[g]), .execution_enable_i(ce[g]), .safe_i(safe[g]),
            .commit_i(commit[g]), .image_ready_i(1'b1), .timeout_i(timeout_value[g]),
            .expected_tag_i(16'h1234), .resident_tag_i(16'h1234), .resident_valid_i(1'b1),
            .active_bank_i(bank[g]), .promote_accept_i(promote[g] && locked[g]), .fault_i(fault[g]), .flush_i(2'b0),
            .promote_o(promote[g]), .lock_o(locked[g]), .capture_o(capture[g]), .timeout_o(expired[g]),
            .initialize_o(init[g]), .success_o(success[g]), .error_o(error[g]), .valid_o(valid[g]),
            .commit_accept_o(ca[g]), .commit_reject_o(cr[g]),
            .launch_i(launch[g]), .width_i(2'b0), .lsb_first_i(1'b1), .tx_data_i(32'hff), .count_i(count[g]),
            .first_delay_i(first_delay[g]), .period_i(period[g]), .serial_i(1'b1), .levels_i(levels[g]),
            .launch_accept_o(started[g]), .event_accept_o(event_accept[g]), .done_o(done[g]), .active_o(active[g]),
            .shift_tx_o(shift_tx[g]), .shift_rx_o(shift_rx[g]), .rising_o(rising[g]), .falling_o(falling[g]),
            .host_push_i(host_push[g]), .host_data_i(8'h50+g[7:0]), .host_pop_i(host_pop[g]),
            .program_rx_push_i(rx_push[g]), .program_rx_data_i(8'h60+g[7:0]), .program_tx_pop_i(tx_pop[g]),
            .host_accept_o(host_accept[g]), .host_retry_o(host_retry[g]), .rx_accept_o(rx_accept[g]),
            .rx_data_o(rx_data[g]), .tx_accept_o(tx_accept[g]), .tx_data_o(tx_data[g]),
            .tx_count_o(tx_count[g]), .rx_count_o(rx_count[g]), .pin_data_o(pin_data[g]), .pin_oe_o(pin_oe[g])
        );
    end endgenerate
    task check(input bit ok,input string message);
        begin checks++; if(!ok) $fatal(1,"runtime_activation: %s at %0t",message,$time); end
    endtask
    task tick;
        begin
            #3;
            for(integer j=0;j<2;j++) begin
                if(event_accept[j]) events[j]++;
                if(init[j]) initializations[j]++;
                check(!(capture[j] || expired[j] || !valid[j]) || (!started[j] && !event_accept[j]),"no effect at capture/expiry/invalid");
                check(!init[j] || (!started[j] && !event_accept[j]),"initialization excludes all work");
            end
            clk=1; #2; clk=0; #1;
        end
    endtask
    task reset_boot;
        begin
            reset_n=0; ce=3; safe=0; commit=0; fault=0; launch=0; host_push=0; host_pop=0; rx_push=0; tx_pop=0;
            for(integer j=0;j<2;j++) begin
                timeout_value[j]=100; first_delay[j]=1; period[j]=1; count[j]=3; levels[j]=0;
                events[j]=0; initializations[j]=0;
            end
            tick; reset_n=3; commit=3; tick; commit=0;
            tick; check(init==3,"bootstrap initializes both runtimes"); tick;
            check(success==3,"bootstrap resident checks"); tick;
            check(valid==3 && active==0,"bootstrap release is idle");
        end
    endtask
    initial begin
        reset_boot;
        host_push=3; rx_push=3; tick; host_push=0; rx_push=0;
        count[1]=32; period[1]=2; first_delay[1]=2;
        launch=3; #1; check(started==3,"both bundles accepted"); tick; launch=0;
        repeat(3) tick;
        check(!active[0] && active[1] && shift_tx[0]!=0 && shift_rx[0]!=0,"old completed image leaves dirty shift registers");
        held_data=pin_data[0]; held_oe=pin_oe[0]; peer_events=events[1];
        safe[0]=1; tick; safe=0;
        // A stored SAFE beats a ready competing bundle on the commit edge.
        commit[0]=1; launch[0]=1; #1;
        check(capture[0] && !started[0],"SAFE capture vetoes entire new bundle"); tick; commit=0;
        ce[0]=0; levels[0]=15; tick;
        check(init[0],"initialization phase independent of execution enable");
        check(shift_tx[0]!=0 && shift_rx[0]!=0,"initialization has not applied early");
        levels[0]=5; tick;
        check(shift_tx[0]==0 && shift_rx[0]==0 && !active[0],"actual runtime initialized on INIT edge");
        check(tx_count[0]==1 && rx_count[0]==1 && pin_data[0]==held_data && pin_oe[0]==held_oe,"initialization preserves FIFO and held drivers");
        levels[0]=10; tick; launch[0]=0;
        check(valid[0] && rising[0]==0 && falling[0]==0,"release clears stale held edges");
        check(events[1]>peer_events && active[1],"peer autonomous transfer continued throughout activation");
        repeat(3) tick;
        check(shift_tx[0]==0 && shift_rx[0]==0 && initializations[0]==2,"stale launch did not run with CE disabled; init once");
        ce[0]=1; levels[0]=5; #1; check(rising[0]==5 && falling[0]==10,"only fresh post-release edges observed"); tick;
        host_pop[0]=1; tx_pop[0]=1; #1;
        check(rx_accept[0] && rx_data[0]==8'h60 && tx_accept[0] && tx_data[0]==8'h50,"preserved queue byte order across runtime init"); tick;
        host_pop=0; tx_pop=0;
        // New image's first real transfer starts from zero history/data.
        count[0]=8; launch[0]=1; tick; launch=0; repeat(8) tick;
        check(!active[0] && shift_rx[0]==8'hff && shift_tx[0]==0,"new transfer after initialization completes correctly");

        // Unsafe commit drains real autonomous work with the sequencer stopped.
        reset_boot; count[0]=5; launch=1; tick; launch=0;
        commit=1; timeout_value[0]=20; ce[0]=0; tick; commit=0;
        repeat(4) tick;
        check(!active[0] && events[0]==5 && !error[0],"autonomous work drains with CE disabled");
        ce[0]=1; safe[0]=1; #1; check(capture[0],"SAFE after real completion captures pending update"); tick; safe=0;
        tick; tick; tick;
        check(valid[0] && shift_rx[0]==0 && shift_tx[0]==0,"drained update initializes before release");

        // Expiry cancels a due event on T and holds dirty state until explicit
        // reset; it must not secretly initialize/flush in ERROR.
        reset_boot; host_push=1; rx_push=1; tick; host_push=0; rx_push=0;
        count[0]=16; launch=1; tick; launch=0; timeout_value[0]=1; commit=1; ce[0]=0;
        tick; commit=0; #1; check(expired[0] && !event_accept[0],"watchdog vetoes due transfer event");
        held_data=pin_data[0]; held_oe=pin_oe[0]; tick;
        check(error[0] && events[0]==1 && active[0] && initializations[0]==1,"timeout holds incomplete runtime without initializing");
        repeat(4) tick;
        check(pin_data[0]==held_data && pin_oe[0]==held_oe && tx_count[0]==1 && rx_count[0]==1,"ERROR preserves driver and queues");
        // Local reset also clears actual primitives, without touching the peer.
        count[1]=8; launch[1]=1; tick; launch=0; peer_events=events[1];
        reset_n[0]=0; #1; check(!active[0] && shift_tx[0]==0 && shift_rx[0]==0 && pin_oe[0]==0,"local reset clears runtime and releases its pad");
        repeat(4) tick;
        check(events[1]==peer_events+4 && valid[1],"peer transfer unaffected by local runtime reset");
        reset_n[0]=1;

        // A failure after initialization still cannot release or change pins.
        reset_boot; launch=1; tick; launch=0; repeat(3) tick;
        held_data=pin_data[0]; held_oe=pin_oe[0]; safe=1; tick; safe=0; commit=1; tick; commit=0;
        tick; tick; fault=1; #1; check(!success[0],"failure beats post-init success"); tick;
        check(error[0] && shift_tx[0]==0 && shift_rx[0]==0 && pin_data[0]==held_data && pin_oe[0]==held_oe,"post-init failure stays held and invalid");
        $display("PASS runtime_activation checks=%0d: real primitive initialization, SAFE arbitration, peer progress, queues/pins, expiry and reset",checks);
        $finish;
    end
endmodule
