`timescale 1ns/1ps
module tb_uart_rx_demo;
    parameter integer FIFO_DEPTH=4;
    localparam integer AW=(FIFO_DEPTH<=1)?1:$clog2(FIFO_DEPTH);
    reg clk=0,reset_n=0,peer_reset_n=0,enable=1,raw=1,pop=0;
    reg [15:0] baud=8,deadline=1000;
    reg commit=0,flush=0,complete=0,failed=0;
    wire [7:0] host_data;
    wire host_accept,retry,blocked,ca,cr,capture,held,error,safe,expired,ready,armed,active;
    wire started,done,received,false_start,bad_stop,overrun,invalid;
    wire [AW:0] count;
    integer checks=0,good_frames=0,dropped=0,bad_frames=0,false_starts=0,starts=0;
    integer qhead=0,qtail=0,qcount=0,cycle=0,expected_outcome=0;
    reg [7:0] sent_byte=0,expected_queue[0:4095];
    reg peer_run=0,peer_push=0;
    reg [7:0] peer_data=0;
    wire peer_tx_accept,peer_pin,peer_oe,peer_armed,peer_pop;
    wire [2:0] peer_tx_count;
    wire [7:0] peer_received_data;
    reg [7:0] peer_queue[0:8191];
    integer peer_head=0,peer_tail=0,peer_frames=0,peer_before;
    integer base_good,base_bad,base_drop,base_start,limit,offset;
    integer drain_expected;
    reg [31:0] random_state=32'h659db217;
    always #5 clk=~clk;
    pe_uart_rx_demo #(.FIFO_DEPTH(FIFO_DEPTH)) dut (
        .clk_i(clk),.reset_n_i(reset_n),.execution_enable_i(enable),.asynchronous_rx_i(raw),.bit_clocks_i(baud),
        .host_pop_i(pop),.host_data_o(host_data),.host_accept_o(host_accept),.host_retry_flush_o(retry),.host_would_block_o(blocked),.rx_count_o(count),
        .commit_i(commit),.image_ready_i(1'b1),.timeout_i(deadline),.flush_rx_i(flush),.activation_complete_i(complete),.activation_failed_i(failed),
        .commit_accept_o(ca),.commit_reject_o(cr),.boundary_capture_o(capture),.held_o(held),.error_o(error),.safe_o(safe),.timeout_o(expired),
        .input_ready_o(ready),.armed_o(armed),.frame_active_o(active),.frame_start_o(started),.frame_done_o(done),.byte_accept_o(received),
        .false_start_o(false_start),.framing_error_o(bad_stop),.overrun_o(overrun),.invalid_baud_o(invalid)
    );
    // A separate real TX demo supplies the peer's wire. Its accepted host bytes
    // form the peer oracle, independent of either RX shift implementation.
    pe_uart_tx_demo peer_tx (
        .clk_i(clk),.reset_n_i(peer_reset_n),.execution_enable_i(1'b1),.bit_clocks_i(16'd11),
        .host_push_i(peer_push),.host_data_i(peer_data),.host_accept_o(peer_tx_accept),.host_retry_flush_o(),.host_would_block_o(),.tx_count_o(peer_tx_count),
        .commit_i(1'b0),.image_ready_i(1'b0),.timeout_i(16'd1),.flush_tx_i(1'b0),.activation_complete_i(1'b0),.activation_failed_i(1'b0),
        .commit_accept_o(),.commit_reject_o(),.boundary_capture_o(),.held_o(),.error_o(),.safe_o(),
        .frame_start_o(),.frame_done_o(),.invalid_baud_o(),.tx_data_o(peer_pin),.tx_oe_o(peer_oe)
    );
    pe_uart_rx_demo peer_rx (
        .clk_i(clk),.reset_n_i(peer_reset_n),.execution_enable_i(1'b1),.asynchronous_rx_i(peer_oe?peer_pin:1'b1),.bit_clocks_i(16'd11),
        .host_pop_i(1'b1),.host_data_o(peer_received_data),.host_accept_o(peer_pop),.host_retry_flush_o(),.host_would_block_o(),.rx_count_o(),
        .commit_i(1'b0),.image_ready_i(1'b0),.timeout_i(16'd1),.flush_rx_i(1'b0),.activation_complete_i(1'b0),.activation_failed_i(1'b0),
        .commit_accept_o(),.commit_reject_o(),.boundary_capture_o(),.held_o(),.error_o(),.safe_o(),.timeout_o(),
        .input_ready_o(),.armed_o(peer_armed),.frame_active_o(),.frame_start_o(),.frame_done_o(),.byte_accept_o(),
        .false_start_o(),.framing_error_o(),.overrun_o(),.invalid_baud_o()
    );
    task check(input bit ok,input string message);
        begin checks++; if(!ok) $fatal(1,"uart_rx_demo D=%0d: %s at cycle %0d",FIFO_DEPTH,message,cycle); end
    endtask
    always @(negedge clk) begin
        if(peer_run) begin peer_push=(peer_tx_count<4); peer_data=peer_tail*8'h39+8'h73; end
        else peer_push=0;
    end
    always @(posedge clk) begin
        cycle++;
        if(!peer_reset_n) begin peer_head=0; peer_tail=0; peer_frames=0; end
        else begin
            if(peer_tx_accept) begin peer_queue[peer_tail%8192]=peer_data; peer_tail++; end
            if(peer_pop) begin
                check(peer_head<peer_tail && peer_received_data===peer_queue[peer_head%8192],"peer receives exact TX-host byte order through its independent wire");
                peer_head++; peer_frames++;
            end
        end
        if(!reset_n) begin qhead=0; qtail=0; qcount=0; end
        else begin
            check(!(host_accept && (retry || blocked)) && !(retry && blocked),"host outcomes exclusive");
            check(!(received && (bad_stop || false_start || overrun)),"receive outcomes exclusive");
            if(held || capture || expired) check(!received && !started,"held/capture/timeout forbids receive effects");
            if(started) starts++;
            if(host_accept) begin
                check(qcount>0 && host_data===expected_queue[qhead%4096],"host FIFO returns transmitted bytes in order");
                qhead++; qcount--;
            end else check(host_data==0,"rejected host read has zero payload");
            if(received || overrun) begin
                check(expected_outcome==1,"only a complete expected frame produces a byte or overrun");
                expected_outcome=0;
                if(received) begin
                    check(qcount<FIFO_DEPTH,"received byte requires FIFO capacity");
                    expected_queue[qtail%4096]=sent_byte; qtail++; qcount++; good_frames++;
                end else begin check(qcount==FIFO_DEPTH,"overrun only with full FIFO"); dropped++; end
            end
            if(bad_stop) begin check(expected_outcome==2,"bad stop detected once"); expected_outcome=0; bad_frames++; end
            if(false_start) begin check(expected_outcome==3,"false start detected once"); expected_outcome=0; false_starts++; end
            // The test drives flush policy frozen at commit, independently of
            // the later mutable flush input. A retry marks the applied flush.
            if(retry) begin qhead=qtail; qcount=0; end
        end
        #1;
        if(reset_n) check(count===qcount,"RX FIFO count agrees with complete-frame scoreboard");
    end
    task cycles(input integer n); repeat(n) @(negedge clk); endtask
    task await_armed;
        begin
            #1;
            limit=0;
            while(!armed) begin cycles(1); limit++; if(limit>12*baud+30) $fatal(1,"RX failed to acquire idle"); end
            check(safe && !active,"idle receiver is quiescent and persistently SAFE");
        end
    endtask
    task bits(input [7:0] data,input integer wire_baud,input bit stop_ok);
        begin
            sent_byte=data; expected_outcome=stop_ok?1:2;
            raw=0; #(wire_baud*10);
            for(integer bit_index=0;bit_index<8;bit_index++) begin raw=data[bit_index]; #(wire_baud*10); end
            raw=stop_ok; #(wire_baud*10);
        end
    endtask
    task send_frame(input [7:0] data,input integer wire_baud,input bit stop_ok,input integer phase);
        begin @(negedge clk); #(phase); bits(data,wire_baud,stop_ok); end
    endtask
    task reset_main;
        begin
            @(negedge clk); reset_n=0; commit=0; complete=0; failed=0; flush=0; enable=1; raw=1; expected_outcome=0;
            cycles(2); reset_n=1; cycles(1); await_armed;
        end
    endtask
    task idle_swap(input bit do_flush);
        begin
            @(negedge clk); commit=1; flush=do_flush; #1; check(ca && capture,"idle commit captures immediately");
            cycles(1); commit=0; flush=!do_flush; check(held,"captured receive image held");
            cycles(3); complete=1;
            // Assert a host read on the successful flush edge to verify retry.
            if(do_flush) pop=1;
            #1; if(do_flush) check(retry && !host_accept,"successful frozen RX flush gives explicit host retry");
            cycles(1); complete=0; if(do_flush) pop=0;
            raw=1; await_armed;
        end
    endtask
    initial begin
        cycles(2); reset_n=1; peer_reset_n=1;
        await_armed; wait(peer_armed); @(negedge clk); peer_run=1; pop=1;
        // Every payload, three bit periods (including odd), no inter-frame gap.
        for(integer rate=0;rate<3;rate++) begin
            @(negedge clk); baud=(rate==0)?8:(rate==1)?9:16; raw=1; await_armed;
            base_good=good_frames;
            @(negedge clk); #1;
            for(integer value=0;value<256;value++) bits(value,baud,1);
            cycles(4); check(expected_outcome==0,"all back-to-back bytes complete");
            check(good_frames==base_good+256,"every payload delivered in contiguous stream");
        end
        // Independent phases and a larger divider. Alter live configuration
        // during one transfer: that frame must keep its originally captured rate.
        @(negedge clk); baud=31; raw=1; await_armed;
        for(integer phase=1;phase<10;phase++) if(phase!=5) send_frame(8'h96^phase,31,1,phase);
        for(integer wire_period=30;wire_period<=32;wire_period+=2) begin
            send_frame(8'h00,wire_period,1,1); send_frame(8'hff,wire_period,1,9);
            send_frame(8'h55,wire_period,1,2); send_frame(8'ha6,wire_period,1,8);
        end
        fork
            send_frame(8'hc3,31,1,2);
            begin wait(active); cycles(15); baud=13; end
        join
        raw=1; await_armed; send_frame(8'h5a,13,1,7);
        // Short start glitch, bad stop and a sustained break must not yield data.
        cycles(3); base_bad=false_starts; expected_outcome=3;
        @(negedge clk); #2; raw=0; #10; raw=1;
        cycles(20); check(false_starts==base_bad+1,"mid-start validation rejects short low pulse"); await_armed;
        base_bad=bad_frames; send_frame(8'h35,13,0,1); cycles(180);
        check(bad_frames==base_bad+1 && !armed && !active,"bad stop and sustained low cannot create further frames");
        raw=1; await_armed; send_frame(8'hd2,13,1,6);
        // Execution can pause during a frame; autonomous sampling still finishes.
        fork
            send_frame(8'h4b,13,1,1);
            begin wait(active); cycles(2); enable=0; cycles(140); enable=1; end
        join
        // A missed start while execution is disabled requires reacquisition.
        cycles(3); base_good=good_frames; enable=0;
        send_frame(8'h55,13,1,3); expected_outcome=0; enable=1;
        check(good_frames==base_good && !armed,"missed start cannot become a later data-edge start");
        raw=1; await_armed;
        // Invalid divisors remain passive and do not arm the receiver.
        for(integer bad_rate=0;bad_rate<8;bad_rate++) begin
            @(negedge clk); baud=bad_rate; cycles(90); check(invalid && !armed && !active,"invalid receive divisor rejected");
        end
        baud=8; raw=1; await_armed;
        // FIFO full: drop a complete new frame, then allow a same-edge host pop
        // and stop-sample push to exchange the oldest and newest bytes.
        @(negedge clk); pop=0;
        for(integer a=0;a<FIFO_DEPTH;a++) send_frame(8'h80+a,8,1,1);
        base_drop=dropped; send_frame(8'hee,8,1,1); cycles(2);
        check(dropped==base_drop+1 && count==FIFO_DEPTH,"full FIFO reports overrun without overwriting queued bytes");
        fork
            send_frame(8'hb7,8,1,1);
            begin wait(done); @(negedge clk); pop=1; cycles(1); pop=0; end
        join
        check(count==FIFO_DEPTH && dropped==base_drop+1,"full pop/push accepts the replacement byte");
        idle_swap(0); check(count==FIFO_DEPTH,"activation preserves unread RX bytes by default");
        idle_swap(1); check(count==0,"explicit successful activation flush clears RX queue exactly once");
        send_frame(8'h92,8,1,1); cycles(2); check(count==1,"failure exercise has a queued byte");
        @(negedge clk); commit=1; flush=1; cycles(1); commit=0;
        check(held,"failed activation first captures idle boundary");
        complete=1; failed=1; cycles(1); complete=0; failed=0;
        check(error && held && count==1 && !retry,"activation failure wins completion and preserves pending-flush payload");
        pop=1; cycles(1); pop=0; reset_main;
        @(negedge clk); pop=1;
        // After a replacement, a stream without a long idle gap is intentionally
        // discarded. Even eight all-high data bits plus a stop bit are too short
        // to establish the recovery boundary.
        @(negedge clk); commit=1; flush=0; cycles(1); commit=0;
        check(held,"recovery exercise captured idle receiver");
        raw=0; cycles(3); complete=1; cycles(1); complete=0; cycles(6);
        base_good=good_frames; base_start=starts;
        for(integer a=0;a<4;a++) send_frame(8'hff,8,1,1);
        expected_outcome=0;
        check(good_frames==base_good && starts==base_start && !armed,"unqualified stream is discarded without mistaking data for start");
        // An exact digital boundary: first high reaches stage two after clock 2,
        // is first counted on clock 3, then needs 10*B complete high intervals.
        @(negedge clk); raw=0; cycles(4); #1; raw=1;
        for(integer n=0;n<10*baud+2;n++) begin cycles(1); check(!armed,"recovery cannot arm before ten complete synchronized idle bits"); end
        cycles(1); check(armed,"recovery arms at exact qualified-idle boundary");
        send_frame(8'h3e,8,1,1);
        // Sweep commit through every system-clock offset across an 8-clock frame.
        // Early capture discards that frame; an already accepted frame drains.
        peer_before=peer_frames;
        for(offset=0;offset<85;offset++) begin
            raw=1; await_armed; base_good=good_frames; drain_expected=0;
            fork
                send_frame(8'h55^(offset*7),8,1,1);
                begin
                    cycles(offset+1);
                    drain_expected=active || good_frames>base_good;
                    commit=1; deadline=1000; flush=0; #1; check(ca,"offset commit accepted");
                    cycles(1); commit=0;
                    for(integer w=0;!held && w<100;w++) cycles(1);
                    check(held && !error,"in-flight receive drains before deadline");
                    cycles(1); complete=1; cycles(1); complete=0;
                end
            join
            expected_outcome=0; raw=1;
            check(good_frames==base_good+drain_expected,"commit admits exactly the pre-capture accepted frame");
            await_armed; send_frame(8'ha6,8,1,2);
        end
        check(peer_frames>peer_before+50,"peer keeps receiving throughout commit-offset sweep");
        // System-clock timeout with CE low aborts without enqueuing a partial byte.
        base_good=good_frames;
        fork
            send_frame(8'h69,8,1,1);
            begin
                wait(active); @(negedge clk); enable=0; deadline=3; commit=1;
                cycles(1); commit=0;
                cycles(2); #1; check(expired && !received,"timeout offered at system edge T with execution disabled");
                cycles(1); check(error && held,"timeout enters sticky ERROR at T");
            end
        join
        expected_outcome=0; check(good_frames==base_good,"timeout never emits a partial receive byte");
        complete=1; commit=1; cycles(20); check(error && !received,"ERROR survives completion and new commit requests");
        peer_before=peer_frames; reset_main; pop=1; send_frame(8'hf1,8,1,1);
        // Local reset while a frame is being sampled also discards it and leaves
        // the independent receiver running.
        fork
            send_frame(8'h29,8,1,1);
            begin wait(active); cycles(20); reset_n=0; cycles(2); reset_n=1; end
        join
        expected_outcome=0; raw=1; await_armed; send_frame(8'h72,8,1,1);
        check(peer_frames>peer_before,"peer survives local receive reset and recovery");
        @(negedge clk); baud=257; raw=1; await_armed; send_frame(8'h81,257,1,4);
        if(FIFO_DEPTH==1) begin
            // Exercise qualification longer than a 16-bit counter can represent.
            @(negedge clk); baud=8193; raw=1; await_armed; send_frame(8'hc6,8193,1,7);
        end
        cycles(5); peer_run=0;
        check(good_frames>850 && bad_frames==1 && false_starts==1,"nonvacuous frame and error coverage");
        $display("PASS uart_rx_demo DEPTH=%0d checks=%0d bytes=%0d overruns=%0d bad_stop=%0d false_start=%0d peer_bytes=%0d",FIFO_DEPTH,checks,good_frames,dropped,bad_frames,false_starts,peer_frames);
        $finish;
    end
    initial begin #30000000; $fatal(1,"UART RX test timeout"); end
endmodule
