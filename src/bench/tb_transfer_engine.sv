`timescale 1ns/1ps
module tb_transfer_engine;
    reg clk=0, reset_n=0, initialize=0, hold=0, timer_enable=1;
    reg launch=0, instruction_allow=1, autonomous_allow=1;
    reg [7:0] delay_value=1, period=1;
    reg [5:0] count=8;
    reg [1:0] width=0;
    reg lsb=1, serial_in=0;
    reg pair_mode=0;
    wire paired,phase;
    reg [31:0] tx_data=0;
    reg [3:0] levels=0;
    wire ready, offered, accepted, invalid, event_offer, event_accept, done, quiet, active, serial_out;
    wire [31:0] tx,rx;
    wire [7:0] remaining_delay;
    wire [5:0] remaining_count;
    wire [3:0] rising,falling;
    integer checks=0,w,d,n,p,bit_index,width_bits,launches=0,events=0;
    reg [31:0] word_value, received, expected_tx, expected_rx, mask;
    reg expected_serial;
    pe_transfer_engine #(.DIV_WIDTH(8),.ALLOW_PAIRED(1)) dut (
        .clk_i(clk), .reset_n_i(reset_n), .initialize_i(initialize), .hold_i(hold), .timer_enable_i(timer_enable),
        .launch_i(launch), .instruction_allow_i(instruction_allow), .first_delay_i(delay_value), .period_i(period),
        .count_i(count), .width_i(width), .lsb_first_i(lsb), .tx_data_i(tx_data), .serial_i(serial_in),
        .launch_ready_o(ready), .launch_effect_o(offered), .launch_accept_o(accepted), .launch_invalid_o(invalid),
        .event_effect_o(event_offer), .autonomous_allow_i(autonomous_allow), .event_accept_o(event_accept), .done_o(done),
        .quiescent_o(quiet), .active_o(active), .serial_o(serial_out), .tx_data_o(tx), .rx_data_o(rx),
        .delay_remaining_o(remaining_delay), .count_remaining_o(remaining_count),
        .levels_i(levels), .rising_o(rising), .falling_o(falling),
        .stop_i(1'b0),.paired_i(pair_mode),.paired_o(paired),.phase_o(phase)
    );
    task check(input bit ok,input string message);
        begin checks++; if(!ok) $fatal(1,"transfer_engine: %s at %0t",message,$time); end
    endtask
    task tick;
        begin #3; if(accepted) launches++; if(event_accept) events++; clk=1; #2; clk=0; #1; end
    endtask
    task clear_runtime;
        begin
            initialize=1; #1; check(!accepted && !event_accept && !done,"initialize suppresses launch and event");
            tick; initialize=0; #1;
            check(quiet && !active && remaining_delay==0 && remaining_count==0 && tx==0 && rx==0,"synchronous initialization clears observable runtime");
        end
    endtask
    initial begin
        tick; reset_n=1; tick;
        // Exhaust all legality combinations without permitting partial launch.
        launch=1;
        for(w=0;w<4;w++) for(n=0;n<8;n++) begin
            width=w; delay_value=n[0]?1:0; period=n[1]?1:0; count=n[2]?8:0;
            #1;
            check(invalid==((w==3)||(n!=7)),"total bundle legality");
            if(invalid) begin tick; check(quiet && tx==0 && rx==0,"invalid launch has no partial effect"); end
            else begin check(accepted,"valid bundle admits all resources"); tick; launch=0; clear_runtime; launch=1; end
        end
        launch=0; width=0; delay_value=1; period=1; count=8;
        // All widths/directions, several periods and word patterns. The oracle
        // uses original word bit indices, independently of internal shift state.
        for(w=0;w<3;w++) for(d=0;d<2;d++) for(p=1;p<=3;p++) for(n=0;n<16;n++) begin
            width_bits=8<<w; mask=(w==2)?32'hffffffff:((32'b1<<width_bits)-1);
            word_value=(32'ha5963c69 ^ (32'h10204081*n)) & mask;
            width=w; lsb=d; delay_value=p; period=p; count=width_bits; tx_data=word_value;
            launch=1; #1; check(accepted && !event_accept,"atomic launch precedes first event"); tick; launch=0;
            check(tx==word_value && rx==0 && active && remaining_count==width_bits,"bundle loaded together");
            // Live configuration changes MUST NOT alter the captured transfer.
            width=3; lsb=!d; tx_data=~word_value; delay_value=0; period=0; count=0;
            received=0;
            for(bit_index=0;bit_index<width_bits;bit_index++) begin
                expected_serial=d?word_value[bit_index]:word_value[width_bits-1-bit_index];
                serial_in=expected_serial;
                for(integer wait_cycle=1;wait_cycle<p;wait_cycle++) begin
                    check(!event_accept,"no early divider event"); tick;
                end
                #1; check(event_accept && serial_out==expected_serial,"captured format gives original wire order");
                check(done==(bit_index==width_bits-1),"done only on final event");
                // Hold a due event and offer a new, legal bundle while busy.
                if(bit_index==2) begin
                    autonomous_allow=0; width=0; delay_value=1; period=1; count=8; launch=1;
                    expected_tx=tx; expected_rx=rx;
                    repeat(3) begin
                        #1; check(event_offer && !event_accept && !accepted && !ready,"busy bundle blocked; due event backpressured");
                        tick; check(tx==expected_tx && rx==expected_rx,"backpressure preserves shift state");
                    end
                    launch=0; autonomous_allow=1;
                end
                if(bit_index==4) begin
                    timer_enable=0; repeat(2) begin #1; check(!event_offer,"timer pause masks offer"); tick; end
                    timer_enable=1;
                end
                if(d) received[bit_index]=serial_out; else received[width_bits-1-bit_index]=serial_out;
                tick;
            end
            check(quiet && !active && tx==0 && rx==word_value && received==word_value,"full transfer completes both engines and data paths");
            clear_runtime;
        end
        // Initialize on each possible due-event position, even with grants and
        // launch asserted. No event, done or stale data survives cancellation.
        for(n=0;n<8;n++) begin
            width=0; lsb=1; delay_value=1; period=1; count=8; tx_data=32'hff; launch=1;
            tick; launch=0; serial_in=1; repeat(n) tick;
            launch=1; clear_runtime; launch=0;
        end
        // Permission and hold veto launch without hiding resource readiness.
        instruction_allow=0; launch=1; #1; check(ready && offered && !accepted,"ready independent of arbiter grant"); tick;
        instruction_allow=1; hold=1; #1; check(ready && offered && !accepted,"hold vetoes launch"); tick;
        launch=0;
        // History is refreshed throughout hold, including the release edge.
        for(n=0;n<16;n++) begin levels=n; #1; check(rising==0 && falling==0,"held input transitions suppressed"); tick; end
        initialize=1; levels=5; tick; initialize=0; levels=10; tick; hold=0; #1;
        check(rising==0 && falling==0,"no held transition leaks on release");
        levels=5; #1; check(rising==5 && falling==10,"fresh post-release transition visible"); tick;
        check(rising==0 && falling==0,"edge consumed once");
        // Paired mode counts half-cycles and samples/shifts once per pair.
        // Exhaust the six-bit count, including illegal zero and odd counts.
        for(n=0;n<64;n++) begin
            clear_runtime;pair_mode=1;width=0;lsb=0;delay_value=1;period=1;count=n;tx_data=8'ha5;launch=1;
            #1;check(invalid==((n==0)||(n%2!=0)),"paired count must be nonzero and even");
            if(invalid) begin tick;check(!active && quiet && tx==0,"bad paired count has no partial effect");launch=0;end
            else begin
                tick;launch=0;pair_mode=0;expected_tx=8'ha5;expected_rx=0;
                check(paired && !phase,"paired mode captured only on accepted launch");
                for(bit_index=0;bit_index<n;bit_index++) begin
                    serial_in=(bit_index/2)%2;
                    #1;check(event_accept && phase==(bit_index%2),"paired phase follows accepted events");
                    if(bit_index==0) begin
                        autonomous_allow=0;repeat(2) tick;
                        check(!phase && tx==expected_tx && rx==0,"vetoed paired event holds phase and shift state");autonomous_allow=1;
                    end
                    if(bit_index%2==0) begin
                        expected_tx=(expected_tx<<1)&255;
                        expected_rx=((expected_rx<<1)|serial_in)&255;
                    end
                    tick;check(tx==expected_tx && rx==expected_rx,"paired SHIFT advances on sample phase only");
                end
                check(quiet && !active && !phase,"paired transfer finishes at idle clock phase");
            end
        end
        pair_mode=0;clear_runtime;check(!paired && !phase,"initialization clears paired state");
        $display("PASS transfer_engine checks=%0d launches=%0d events=%0d: atomic bundles, six formats, stalls, initialization and edge history",checks,launches,events);
        $finish;
    end
endmodule
