`timescale 1ns/1ps
module tb_i2c_bus_clear;
    parameter integer USE_LATCHES=1;
    localparam integer WORDS=52,RECORD=56;
    reg clk=0,reset_n=0,command=0,channel=0,target=1;
    reg [1:0] local_n=3,ce=3,op=0,commit=0,stream=0;
    reg host_pop=1;
    reg [7:0] host_byte=0;
    reg [5:0] index=0;
    reg [15:0] data=0,tag=0,crc=0;
    reg [31:0] timeout_value={16'd60000,16'd60000};
    wire accept,reject,retry;
    wire [1:0] host_accept,rx_accept,bank,ready,valid,error,seq_fault,ca,capture,expired,retire,active;
    wire [7:0] pads,oes;
    wire [11:0] pc;
    wire [5:0] tx_count;
    wire [15:0] rx_data;
    tri1 sda,scl;
    reg target_sda=0,target_scl=0;
    reg hold_sda=0,force_scl=0;
    integer stretch_left=0,stretch_cycles=0;
    assign sda=oes[0]?pads[0]:1'bz;
    assign sda=(target_sda || hold_sda)?1'b0:1'bz;
    assign scl=oes[1]?pads[1]:1'bz;
    assign scl=(target_scl || force_scl)?1'b0:1'bz;
    wire [7:0] inputs={6'b111111,scl,sda};
    wire peer_tx=oes[4]?pads[4]:1'b1;
    integer sent[0:1];
    integer started=0,stopped=0,acknowledged=0,received=0,decoded=0;
    reg [7:0] expected_peer[0:4095],expected_rx[0:4095];
    reg [15:0] vectors[0:8*RECORD-1];
    wire [15:0] host_data={8'h96 ^ sent[1][7:0],host_byte};
    // Shortest SCL phase, set-up and bus-free time in clocks: three of the program's periods, 8 or 13 clocks.
    integer checks=0,cycle=0,minimum=24,peer_before,deadline;
    integer last_rise=0,last_fall=0,start_cycle=0,last_stop=0;
    integer read_bytes=0,rises=0;
    reg transaction=0,captured=0,peer_decoding=0;
    reg [7:0] observed,held_pads,held_oes;
    string vector_path;
    pe_programmable_proto #(.DEPTH(48),.USE_LATCHES(USE_LATCHES)) dut (.commit_keep_i(1'b0), 
        .clk_i(clk),.reset_n_i(reset_n),.channel_reset_n_i(local_n),.execution_enable_i(ce),
        .command_i(command),.command_channel_i(channel),.command_bank_i(target),.operation_i(op),
        .index_i(index),.data_i(data),.tag_i(tag),.crc_i(crc),.load_accept_o(accept),.load_reject_o(reject),.load_retry_o(retry),
        .commit_i(commit),.timeout_i(timeout_value),.flush_i(4'b0),.host_tx_push_i(stream),.host_rx_pop_i({1'b0,host_pop}),
        .host_tx_data_i(host_data),.host_tx_accept_o(host_accept),.host_tx_retry_o(),
        .host_rx_accept_o(rx_accept),.host_rx_retry_o(),.host_rx_data_o(rx_data),
        .asynchronous_pins_i(inputs),.pin_data_o(pads),.pin_oe_o(oes),.bank_o(bank),.ready_o(ready),.valid_o(valid),.error_o(error),
        .seq_fault_o(seq_fault),.commit_accept_o(ca),.commit_reject_o(),.capture_o(capture),.timeout_o(expired),
        .initialize_o(),.retire_o(retire),.pc_o(pc),.event_o(),.runtime_active_o(active),.tx_count_o(tx_count),
        .rx_drop_o(),.rx_overflow_o()
    );


    reg attempt=0,read_mode=0,read_inflight=0;
    reg initial_free=0,successor_bank=0;
    integer release_after=9,pulses=0,recovery_stops=0,stretch=0;
    integer last_low=0,last_high=0,request_cycle=0,budget=2048;
    integer attempts=0,successes=0,timeouts=0,reads=0;
    integer read_rises=0,read_phase=0;
    reg [7:0] read_value=8'h96,read_observed=0;
    reg [7:0] last_response=0;
    task check(input bit ok,input string message);
        begin checks++;if(!ok)$fatal(1,"i2c_bus_clear L=%0d cycle=%0d: %s",USE_LATCHES,cycle,message);end
    endtask
    task tick;
        reg [1:0] pushed;
        reg popped;
        reg [15:0] pushed_data;
        reg [7:0] popped_data;
        begin
            #2;cycle++;check(cycle<200000,"test watchdog");
            pushed=host_accept;pushed_data=host_data;popped=rx_accept[0];popped_data=rx_data[7:0];
            if(reset_n)begin
                check(!seq_fault,"programs never trap");
                check((pads[1:0]&oes[1:0])==0,"open-drain pins never drive high");
                check(oes[3:2]==0,"unused pins released");
                if(attempt && expired[0])check(cycle==request_cycle+budget,"watchdog exact system-cycle deadline");
                if(attempt && capture[0])begin
                    check(!retire[0] && !expired[0],"capture vetoes retirement and beats expiry");
                    check(!hold_sda && !force_scl && sda && scl && oes[1:0]==0,
                          "capture requires physically free bus");
                    check((initial_free && pulses==0) || (pulses==9 && recovery_stops==1),
                          "capture requires complete nine-clock recovery and STOP");
                    if(!initial_free)check(cycle-last_stop>=minimum,"capture follows qualified bus-free interval");
                    captured=1;attempt=0;read_mode=1;successes++;
                end
            end
            if((target_scl || force_scl) && !oes[1])stretch_cycles++;
            clk=1;#2;
            for(integer g=0;g<2;g++)if(pushed[g])begin
                check(sent[g]<4096,"host oracle capacity");
                if(g==1)expected_peer[sent[g]]=pushed_data[15:8];sent[g]++;
            end
            if(popped)begin
                check(received<acknowledged,"no unsolicited response");
                check(popped_data===expected_rx[received],"diagnostic or read response matches oracle");
                if(attempt && popped_data!=8'haa)begin
                    if(popped_data==0)check(pulses==9 && hold_sda && !scl,"failure reports nine clocks with SDA stuck");
                    else check(initial_free || (pulses==9 && recovery_stops==1),"candidate-clear diagnostic follows STOP");
                end
                last_response=popped_data;received++;
            end
            clk=0;#1;
            if(stretch_left>0)begin stretch_left--;if(stretch_left==0)target_scl=0;end
        end
    endtask
    // The faulting target has NO reset tied to local_n. Only scenario setup changes
    // hold_sda/force_scl; an attempt may clear SDA via actual completed bus clocks.
    always @(negedge scl)if(reset_n)begin
        if(attempt)begin
            if(pulses>0)check(cycle-last_high>=minimum,"recovery high interval uses physical SCL");
            if(pulses>=release_after && release_after>0 && release_after<=9)hold_sda=0;
            last_low=cycle;
        end
        if(read_mode && read_inflight)begin
            if(read_rises==0)check(cycle-start_cycle>=minimum,"functional START hold");
            else check(cycle-last_rise>=minimum,"functional SCL high interval");
            if(read_phase==0)begin
                if(read_rises==8)target_sda=1;
                if(read_rises==9)begin read_phase=1;read_rises=0;target_sda=!read_value[7];end
            end else if(read_phase==1)begin
                if(read_rises<8)target_sda=!read_value[7-read_rises];
                else if(read_rises==8)target_sda=0;
                else begin read_phase=2;read_rises=0;target_sda=0;end
            end
            last_fall=cycle;
        end
        if((attempt || read_inflight) && stretch>0)begin target_scl=1;stretch_left=stretch;end
    end
    always @(posedge scl)if(reset_n)begin
        if(attempt && !force_scl)begin
            check(cycle-last_low>=minimum,"recovery low interval");last_high=cycle;
            if(oes[0])begin
                check(pulses==9 && !hold_sda && !sda,"STOP setup follows exactly nine recovery clocks");
            end else begin
                pulses++;check(pulses<=9,"at most nine recovery clock rises");
                check(!initial_free,"already-free bus needs no recovery clocks");
            end
        end
        if(read_mode && read_inflight)begin
            check(cycle-last_fall>=minimum,"functional SCL low interval");last_rise=cycle;read_rises++;
            if(read_phase==0)begin
                if(read_rises<=8)begin read_observed={read_observed[6:0],sda};
                    if(read_rises==8)check(read_observed==8'ha1,"successor sends read address");end
                else check(read_rises==9 && !sda && !oes[0],"successor sees target ACK");
            end else if(read_phase==1)begin
                if(read_rises<=8)begin
                    check(!oes[0] && sda===read_value[8-read_rises],"successor receives target data");
                end else check(read_rises==9 && sda && !oes[0],"successor NACKs final byte");
            end else check(read_rises==1 && !sda,"successor STOP setup");
        end
    end
    always @(posedge sda)if(reset_n && scl)begin
        if(attempt)begin
            check(pulses==9 && !hold_sda && cycle-last_high>=minimum,"recovery STOP after nine clocks and setup");
            recovery_stops++;last_stop=cycle;
        end
        if(read_mode && read_inflight)begin
            check(read_phase==2 && read_rises==1,"successor STOP completes read");
            check(cycle-last_rise>=minimum,"successor STOP setup interval");
            read_inflight=0;stopped++;reads++;
        end
    end
    always @(negedge sda)if(reset_n && read_mode && scl)begin
        check(!read_inflight,"successor has no repeated START");
        read_inflight=1;read_phase=0;read_rises=0;read_observed=0;start_cycle=cycle;started++;
    end
    initial forever begin
        @(negedge peer_tx);
        if(reset_n && local_n[1])begin : decode_peer
            reg [7:0] value,oracle;
            peer_decoding=1;check(decoded<sent[1],"peer start has accepted byte");oracle=expected_peer[decoded];
            repeat(5)@(posedge clk);#1;check(!peer_tx,"peer start midpoint");
            for(integer i=0;i<8;i++)begin repeat(11)@(posedge clk);#1;value[i]=peer_tx;end
            repeat(11)@(posedge clk);#1;check(peer_tx,"peer stop midpoint");
            repeat(6)@(posedge clk);#1;check(value===oracle,"peer UART payload");decoded++;peer_decoding=0;
        end
    end
    task send(input integer id,input [1:0] operation,input integer address,input [15:0] value);
        begin
            channel=vectors[id*RECORD][0];target=vectors[id*RECORD+1][0];tag=vectors[id*RECORD+2];crc=vectors[id*RECORD+3];
            op=operation;index=address;data=value;command=1;#1;check(accept && !reject && !retry,"image command accepted");tick;command=0;tick;
        end
    endtask
    task load_image(input integer id);
        begin send(id,0,0,0);for(integer i=0;i<WORDS;i++)send(id,1,i,vectors[id*RECORD+4+i]);send(id,2,0,0);end
    endtask


    task token(input [7:0] value);
        integer before_sent;
        begin before_sent=sent[0];host_byte=value;stream[0]=1;
            while(sent[0]==before_sent)tick;stream[0]=0;end
    endtask
    task expect_byte(input [7:0] value);
        begin expected_rx[acknowledged]=value;acknowledged++;end
    endtask
    task setup(input integer release_on,input integer h,input integer stretch_value,input bit clock_stuck);
        begin
            attempt=0;read_mode=0;ce[0]=0;host_pop=1;
            hold_sda=(release_on!=0);force_scl=clock_stuck;target_sda=0;target_scl=0;stretch_left=0;
            release_after=release_on;minimum=3*h;stretch=stretch_value;initial_free=(release_on==0);
            successor_bank=0;
            pulses=0;recovery_stops=0;captured=0;budget=2048;timeout_value[15:0]=budget;
            local_n[0]=0;repeat(4)tick;
            check(!hold_sda || !sda,"controller reset does not clear target SDA");
            check(!force_scl || !scl,"controller reset does not clear target SCL");
            check(oes[3:0]==0,"controller reset releases only its own outputs");
            local_n[0]=1;
            load_image(h==8?0:3);commit=1;tick;commit=0;repeat(12)tick;
            check(valid[0] && bank[0] && pc[5:0]==0,"recovery bootstraps with execution disabled");
            load_image(h==8?2:4);
        end
    endtask
    task arm(input bit enable_execution,input integer diagnostic);
        begin
            if(diagnostic>=0)expect_byte(diagnostic);
            timeout_value[15:0]=budget;commit=1;#1;check(ca[0] && !capture[0],"successor commit starts unsafe recovery drain");
            tick;commit=0;request_cycle=cycle;attempt=1;attempts++;ce[0]=enable_execution;
        end
    endtask
    task finish_success;
        integer limit;
        begin limit=request_cycle+budget+30;
            while(!captured || !valid[0])begin check(!error[0] && cycle<limit,"recovery reaches successor without timeout");tick;end
            check(received==acknowledged && last_response==1,"candidate-clear diagnostic consumed");
            check(bank[0]==successor_bank && !hold_sda && sda && scl,"expected successor active on released bus");
        end
    endtask
    task functional_read;
        integer before_stop,limit;
        begin
            read_mode=1;read_value=8'h96 ^ release_after;before_stop=stopped;limit=cycle+3000;
            expect_byte(8'h42);expect_byte(read_value);token(8'ha1);
            while(stopped==before_stop || received<acknowledged)begin check(cycle<limit,"successor functional read completes");tick;end
            check(reads==stopped,"every post-clear transfer decoded");
        end
    endtask
    task finish_timeout;
        integer old_peer;
        begin
            while(!error[0])begin check(!captured && cycle<=request_cycle+budget,"failed recovery cannot activate successor");tick;end
            check(cycle==request_cycle+budget && !valid[0],"timeout makes failed recovery invalid");
            held_pads=pads;held_oes=oes;old_peer=decoded;attempt=0;timeouts++;
            repeat(200)begin tick;check(pads[3:0]==held_pads[3:0] && oes[3:0]==held_oes[3:0],"ERROR holds local drivers");end
            check(decoded>old_peer,"UART peer progresses through recovery failure");
        end
    endtask
    initial begin
        sent[0]=0;sent[1]=0;ce[0]=0;
        if(!$value$plusargs("vectors=%s",vector_path))$fatal(1,"missing vectors");$readmemh(vector_path,vectors);
        tick;reset_n=1;load_image(1);commit=2;tick;commit=0;repeat(12)tick;stream[1]=1;
        // First case releases SDA only after the ninth complete clock. This is
        // deliberately the first case so clock-count mutants cannot pass early.
        setup(9,8,47,0);arm(1,1);finish_success;functional_read;
        for(integer hidx=0;hidx<2;hidx++)begin
            for(integer release_on=0;release_on<=9;release_on++)begin
                setup(release_on,hidx?13:8,hidx?75:0,0);arm(1,1);finish_success;functional_read;
            end
        end
        // Permanent SDA: exactly nine pulses, one failure diagnostic, never SAFE.
        setup(99,8,47,0);arm(1,0);finish_timeout;
        check(pulses==9 && recovery_stops==0 && !sda && oes[1],"unreleased SDA stops after nine clocks and holds SCL low");
        // Controller reset did not repair the target; a new recovery may only
        // succeed if the target subsequently releases SDA under bus clocks.
        setup(9,13,75,0);arm(1,1);finish_success;functional_read;
        // SCL held initially low cannot be cleared by clock pulses.
        setup(3,8,0,1);arm(1,-1);finish_timeout;
        check(pulses==0 && hold_sda && force_scl,"stuck initial SCL yields no fake clock or diagnostic");
        // SCL wedges part-way through recovery.
        setup(9,8,47,0);arm(1,-1);
        while(pulses<3 || scl)tick;force_scl=1;finish_timeout;
        check(pulses==3 && recovery_stops==0,"mid-clear stuck SCL preserves partial clock count");
        // SCL wedges in STOP setup after target has released SDA.
        setup(9,8,47,0);arm(1,-1);
        while(!oes[0])tick;force_scl=1;finish_timeout;
        check(pulses==9 && !hold_sda && recovery_stops==0,"failed STOP cannot claim clear");
        // No retirement at all: watchdog remains a system-clock deadline.
        setup(9,8,0,0);budget=32;arm(0,-1);
        while(!error[0])begin check(!retire[0] && pc[5:0]==0,"CE-low recovery retires no instruction");tick;end
        finish_timeout;check(pulses==0 && hold_sda,"CE-low timeout preserves target fault");
        // Real FIFO priming image fills RX before activating recovery, with no
        // force on production registers and no local reset of the target.
        setup(9,8,47,0);local_n[0]=0;tick;local_n[0]=1;host_pop=0;
        for(integer i=0;i<4;i++)expect_byte(8'haa);
        load_image(5);commit=1;tick;commit=0;ce[0]=1;
        while(pc[5:0]!=6)tick;ce[0]=0;
        load_image(6);commit=1;tick;commit=0;repeat(12)tick;
        check(valid[0] && !bank[0],"recovery activated preserving full RX queue");load_image(7);successor_bank=1;
        arm(1,1);while(pc[5:0]!=19)tick;peer_before=decoded;repeat(200)tick;
        check(!captured && !error[0] && pc[5:0]==19 && decoded>peer_before,"RX-full holds diagnostic and unsafe recovery");
        host_pop=1;finish_success;check(bank[0],"expected successor bank promoted after RX drain");functional_read;
        // A diagnostic is provisional: SDA reasserted immediately after STOP
        // must prevent later SAFE, even after the diagnostic reaches the host.
        setup(9,8,47,0);arm(1,1);
        while(recovery_stops==0)tick;hold_sda=1;finish_timeout;
        check(last_response==1 && hold_sda,"candidate diagnostic is not recovery completion");
        setup(1,8,0,0);arm(1,1);finish_success;functional_read;
        stream[1]=0;while(decoded<sent[1] || peer_decoding)tick;
        check(stretch_cycles>1000,"real target clock stretching covered");
        $display("PASS i2c_bus_clear USE_LATCHES=%0d checks=%0d attempts=%0d successes=%0d timeouts=%0d functional_reads=%0d peer_uart=%0d stretch_cycles=%0d",USE_LATCHES,checks,attempts,successes,timeouts,reads,decoded,stretch_cycles);
        $finish;
    end
endmodule
