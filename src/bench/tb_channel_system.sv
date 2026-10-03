`timescale 1ns/1ps
module tb_channel_system;
    parameter integer DEPTH=32, USE_LATCHES=1;
    localparam integer IW=$clog2(DEPTH+1);
    reg clk=0, reset_n=0, command=0, channel=0, target=1;
    reg [1:0] local_n=3, op=0, commit=0, ce=3, safe=0, launch=0, from_fifo=0;
    reg [1:0] tx_pop=0, rx_push=0, pin_write=0, fault=0, lsb=3, host_push=0, host_pop=0;
    reg [IW-1:0] index=0;
    reg [15:0] data=0,tag=0,crc_value=0,timeouts=16'h6464;
    reg [3:0] flush=0,width=0;
    reg [63:0] launch_data=64'h96a5bcde000000a5;
    reg [11:0] counts={6'd63,6'd8};
    reg [15:0] delays=16'h0401,periods=16'h0401,rx_bytes=16'h6251,host_bytes=16'h3ca5;
    reg [7:0] pin_data_in=8'h5a,pin_oe_in=8'hff,levels=0;
    reg [4:0] fetch_addr_0=0,fetch_addr_1=0;
    wire load_accept,load_reject,load_retry;
    wire [1:0] ready,bank,ca,cr,valid,error,capture,expired,init,success,invalid;
    wire [1:0] started,event_accept,done,active,tx_accept,rx_accept,pin_accept,host_accept,host_retry,host_rx_accept,host_rx_retry;
    wire [3:0] bank_valid;
    wire [15:0] tx_data,host_rx_data,fetch_0,fetch_1;
    wire [5:0] tx_count,rx_count;
    wire [63:0] shift_tx,shift_rx;
    wire [7:0] pads,oes,rising,falling;
    integer checks=0,cycle=0,events[0:1],left[0:1],position[0:1],bits[0:1],due[0:1],period_q[0:1];
    integer c,i,peer_before,mask,old_count;
    reg [31:0] expected_word[0:1],wire_word[0:1];
    reg [1:0] event_snapshot,bit_snapshot,direction;
    reg [7:0] pads_before,oes_before;
    reg [3:0] saved_data,saved_oe;
    pe_system_fixture #(.DEPTH(DEPTH),.USE_LATCHES(USE_LATCHES)) dut (
        .clk_i(clk),.reset_n_i(reset_n),.channel_reset_n_i(local_n),
        .command_i(command),.command_channel_i(channel),.operation_i(op),.command_bank_i(target),.index_i(index),
        .data_i(data),.tag_i(tag),.crc_i(crc_value),.load_accept_o(load_accept),.load_reject_o(load_reject),.load_retry_o(load_retry),
        .commit_i(commit),.timeout_i(timeouts),.flush_i(flush),.execution_enable_i(ce),.safe_i(safe),.launch_i(launch),
        .from_fifo_i(from_fifo),.tx_pop_i(tx_pop),.rx_push_i(rx_push),.pin_write_i(pin_write),.fault_i(fault),
        .launch_data_i(launch_data),.width_i(width),.lsb_first_i(lsb),.count_i(counts),.first_delay_i(delays),.period_i(periods),
        .rx_push_data_i(rx_bytes),.host_tx_push_i(host_push),.host_tx_data_i(host_bytes),.host_rx_pop_i(host_pop),
        .pin_data_i(pin_data_in),.pin_oe_i(pin_oe_in),.serial_i(2'b11),.synchronized_levels_i(levels),
        .asynchronous_levels_i(8'b0),.input_ready_o(),
        .ready_o(ready),.bank_valid_o(bank_valid),.bank_o(bank),.commit_accept_o(ca),.commit_reject_o(cr),
        .valid_o(valid),.error_o(error),.capture_o(capture),.timeout_o(expired),.init_o(init),.success_o(success),
        .instruction_invalid_o(invalid),.launch_accept_o(started),.event_accept_o(event_accept),.done_o(done),.active_o(active),
        .tx_pop_accept_o(tx_accept),.tx_pop_data_o(tx_data),.rx_push_accept_o(rx_accept),.pin_write_accept_o(pin_accept),
        .host_tx_accept_o(host_accept),.host_tx_retry_o(host_retry),.host_rx_accept_o(host_rx_accept),.host_rx_retry_o(host_rx_retry),
        .host_rx_data_o(host_rx_data),.tx_count_o(tx_count),.rx_count_o(rx_count),.shift_tx_o(shift_tx),.shift_rx_o(shift_rx),
        .pin_data_o(pads),.pin_oe_o(oes),.rising_o(rising),.falling_o(falling),
        .fetch_addr_0_i(fetch_addr_0),.fetch_addr_1_i(fetch_addr_1),.fetch_0_o(fetch_0),.fetch_1_o(fetch_1)
    );
    function automatic [15:0] crc_ref(input [15:0] prior,input [15:0] word_value);
        reg [15:0] r; integer a,b;
        begin r=prior; for(a=1;a>=0;a--) begin r=r^(((word_value>>(8*a))&255)<<8);
            for(b=0;b<8;b++) r=r[15]?((r<<1)^16'h1021):(r<<1); end crc_ref=r; end
    endfunction
    function automatic [15:0] payload(input integer address,input [15:0] salt);
        payload=16'ha531 ^ (address*16'h123) ^ salt;
    endfunction
    function automatic [15:0] image_crc(input integer ch,input bit bnk,input [15:0] image_tag,input [15:0] salt);
        reg [15:0] r; integer a;
        begin r=crc_ref(16'hffff,16'ha100|(ch<<1)|bnk); r=crc_ref(r,DEPTH); r=crc_ref(r,image_tag);
            for(a=0;a<DEPTH;a++) r=crc_ref(r,payload(a,salt)); image_crc=r; end
    endfunction
    task check(input bit ok,input string message);
        begin checks++; if(!ok) $fatal(1,"channel_system D=%0d L=%0d: %s at %0t",DEPTH,USE_LATCHES,message,$time); end
    endtask
    task tick;
        begin
            #3; cycle++; event_snapshot=event_accept; pads_before=pads; oes_before=oes;
            for(integer g=0;g<2;g++) begin
                if(!reset_n || !local_n[g]) begin left[g]=0; events[g]=0; end
                else begin
                    check(!(capture[g]||expired[g]||!valid[g]) || !(started[g]||event_accept[g]||tx_accept[g]||rx_accept[g]||pin_accept[g]),"no effects on capture/expiry/invalid");
                    if(valid[g] && left[g]>0 && !expired[g])
                        check(event_accept[g]==(cycle==due[g]),"autonomous event cadence independent of host/peer work");
                    if(event_accept[g]) begin
                        check(left[g]>0 && done[g]==(left[g]==1),"event has matching transfer and final count");
                        bit_snapshot[g]=(position[g]>=bits[g])?0:(direction[g]?wire_word[g][position[g]]:wire_word[g][bits[g]-1-position[g]]);
                        position[g]++; left[g]--; events[g]++; due[g]=cycle+period_q[g];
                    end
                    if(started[g]) begin
                        left[g]=counts[g*6 +: 6]; position[g]=0; bits[g]=8<<width[g*2 +: 2];
                        wire_word[g]=expected_word[g]; direction[g]=lsb[g];
                        period_q[g]=periods[g*8 +: 8]; due[g]=cycle+delays[g*8 +: 8];
                    end
                    if(init[g]) left[g]=0;
                end
            end
            clk=1; #2;
            for(integer g=0;g<2;g++) if(event_snapshot[g]) begin
                check(pads[g*4]===bit_snapshot[g] && oes[g*4]===1'b1,"registered wire bit equals original word oracle");
                check(pads[g*4+1 +: 3]===pads_before[g*4+1 +: 3] && oes[g*4+1 +: 3]===oes_before[g*4+1 +: 3],"autonomous route preserves other local pins");
            end
            clk=0; #1;
        end
    endtask
    task send(input integer ch,input [1:0] operation,input bit bnk,input integer address,input [15:0] value,input integer outcome);
        begin command=1; channel=ch; op=operation; target=bnk; index=address; data=value; #1;
            check(load_accept==(outcome==0) && load_reject==(outcome==1) && load_retry==(outcome==2),"loader outcome");
            tick; command=0;
        end
    endtask
    task load_image(input integer ch,input [15:0] image_tag,input [15:0] salt);
        begin
            tag=image_tag; crc_value=image_crc(ch,!bank[ch],image_tag,salt);
            send(ch,0,!bank[ch],0,0,0);
            for(integer a=0;a<DEPTH;a++) send(ch,1,!bank[ch],a,payload(a,salt),0);
            send(ch,2,!bank[ch],0,0,2); send(ch,2,!bank[ch],0,0,0);
            check(ready[ch],"actual completed image ready");
        end
    endtask
    task activate(input integer ch);
        begin safe[ch]=1; commit[ch]=1; #1; check(ca[ch] && capture[ch],"image and SAFE admitted");
            tick; commit=0; safe=0; tick; check(init[ch],"init follows real promotion");
            tick; check(success[ch],"resident loader metadata checks"); tick;
            check(valid[ch] && !error[ch],"activated channel runnable");
        end
    endtask
    task boot_pair;
        begin
            reset_n=0; local_n=3; command=0; commit=0; ce=3; safe=0; launch=0; from_fifo=0;
            tx_pop=0; rx_push=0; pin_write=0; fault=0; host_push=0; host_pop=0; width=0; flush=0;
            counts={6'd63,6'd8}; delays=16'h0401; periods=16'h0401; timeouts=16'h6464;
            expected_word[0]=32'ha5; expected_word[1]=32'h96a5bcde; levels=0;
            tick; reset_n=1; load_image(0,16'h100,16'h11); load_image(1,16'h101,16'h22);
            activate(0); activate(1); pin_write=3; tick; pin_write=0;
            check(pads==pin_data_in && oes==pin_oe_in,"manual pin effects after boot");
        end
    endtask
    initial begin
        // A full FIFO supports simultaneous host push and transfer launch: SHIFT
        // must load the old head, and the new byte belongs at the queue's tail.
        boot_pair;
        for(i=1;i<=4;i++) begin host_bytes[7:0]=i*16; host_push=1; tick; end
        host_bytes[7:0]=8'h50; from_fifo=1; launch=1; expected_word[0]=8'h10; #1;
        check(started[0] && host_accept[0],"full queue permits atomic pop/push exchange"); tick; host_push=0; launch=0;
        check(shift_tx[31:0]==8'h10 && tx_count[2:0]==4,"launch loads old head during full exchange");
        repeat(8) tick;
        for(i=2;i<=5;i++) begin tx_pop=1; #1; check(tx_accept[0] && tx_data[7:0]==i*16,"FIFO exchange preserves remaining byte order"); tick; end
        tx_pop=0; check(tx_count[2:0]==0,"all exchanged FIFO bytes consumed once");
        host_bytes=16'h3ca5;
        boot_pair;
        // Empty FIFO launch stalls atomically. Same-edge host push has no bypass.
        from_fifo=1; launch=1; #1; check(!started[0],"empty source prevents launch"); tick;
        host_push=1; #1; check(host_accept[0] && !started[0],"empty push does not bypass into launch"); tick; host_push=0; launch=0;
        check(tx_count[2:0]==1 && !active[0],"queued byte waits for complete launch");
        // Invalid settings and disabled execution must not consume that byte.
        width[1:0]=3; launch=1; tick; check(tx_count[2:0]==1 && !active[0],"invalid launch preserves FIFO");
        width[1:0]=0; ce[0]=0; tick; check(tx_count[2:0]==1 && !active[0],"disabled execution preserves FIFO"); ce=3;
        #1; check(started[0],"valid FIFO bundle accepted"); tick;
        check(tx_count[2:0]==0 && shift_tx[31:0]==8'ha5 && active[0],"FIFO and engine launch together");
        // A held request while busy cannot pop the next byte.
        host_bytes[7:0]=8'h5a; host_push=1; tick; host_push=0;
        repeat(2) tick; check(tx_count[2:0]==1,"busy launch leaves next queued byte"); launch=0;
        repeat(5) tick;
        check(!active[0] && shift_rx[31:0]==8'hff,"FIFO-backed transfer finishes at pins");
        // Reject multiple instruction actions without partial effects.
        launch=1; tx_pop=1; rx_push=1; pin_write=1; safe=1;
        #1; check(invalid[0] && !started[0] && !tx_accept[0] && !rx_accept[0] && !pin_accept[0],"ambiguous instruction requests fail closed");
        tick; launch=0; tx_pop=0; rx_push=0; pin_write=0; safe=0;
        check(tx_count[2:0]==1,"invalid multi-action cannot remove data");

        // Peer runs throughout a real image load and hot activation. The wire
        // oracle checks every peer event and its exact cycle, not just totals.
        width[3:2]=2; launch=2; tick; launch=0; peer_before=events[1];
        load_image(0,16'h200,16'h33);
        rx_push=1; tick; rx_push=0; safe=1; tick; safe=0;
        saved_data=pads[3:0]; saved_oe=oes[3:0];
        commit=1; launch=1; #1;
        check(capture[0] && !started[0] && tx_count[2:0]==1,"capture vetoes queued FIFO launch");
        tick; commit=0; launch=0; ce[0]=0; levels[3:0]=15;
        tick; check(init[0] && fetch_0==payload(0,16'h33),"new actual program selected before runtime init");
        tick; check(shift_tx[31:0]==0 && shift_rx[31:0]==0,"runtime zeroed with selected image");
        levels[3:0]=5; tick;
        check(valid[0] && tx_count[2:0]==1 && rx_count[2:0]==1 && pads[3:0]==saved_data && oes[3:0]==saved_oe,"activation preserves queues and drivers");
        check(events[1]>peer_before && active[1] && fetch_1==payload(0,16'h22),"peer remained active on its original image");
        check(rising[3:0]==0 && falling[3:0]==0,"held input transition discarded");
        ce=3; expected_word[0]=8'h5a; launch=1; tick; launch=0; repeat(8) tick;
        host_pop=1; #1; check(host_rx_accept[0] && host_rx_data[7:0]==8'h51,"RX queue payload preserved across swap"); tick; host_pop=0;

        // All explicit flush masks, with real loader validation and runtime
        // clearing. Host collisions get retry only for the affected queue.
        for(mask=0;mask<4;mask++) begin
            boot_pair; host_bytes[7:0]=8'ha5; host_push=1; rx_push=1; tick; host_push=0; rx_push=0;
            load_image(0,16'h300+mask,16'h40+mask); flush[1:0]=mask;
            safe=1; commit=1; tick; safe=0; commit=0; flush[1:0]=~mask;
            tick; tick; host_push=1; host_pop=1; #1;
            check(success[0] && host_retry[0]==((mask&1)!=0) && host_rx_retry[0]==((mask&2)!=0),"frozen flush and explicit retry after resident checks");
            tick; host_push=0; host_pop=0;
            check(tx_count[2:0]==((mask&1)?0:2) && rx_count[2:0]==0,"flush ordering with host traffic");
        end

        // Commit during actual work drains autonomously, then captures fresh SAFE.
        boot_pair; load_image(0,16'h400,16'h55);
        launch=1; tick; launch=0; commit=1; ce[0]=0; tick; commit=0;
        repeat(7) tick; check(!active[0] && !error[0],"real transfer drains with CE disabled");
        ce[0]=1; safe=1; #1; check(capture[0],"post-transfer SAFE captures pending loaded image"); tick; safe=0;
        tick; tick; tick; check(valid[0] && fetch_0==payload(0,16'h55),"drained activation selects validated program");

        // Missing SAFE times out; peer still loads, activates and transfers. Local
        // reset invalidates loader and clears runtime/FIFOs/pins together.
        load_image(0,16'h401,16'h66); counts[5:0]=32; launch=1; tick; launch=0;
        timeouts[7:0]=1; commit=1; tick; commit=0; saved_data=pads[3:0]; saved_oe=oes[3:0];
        tick; check(error[0] && !valid[0] && pads[3:0]==saved_data && oes[3:0]==saved_oe,"timeout holds driver mid-transfer");
        load_image(1,16'h402,16'h77); activate(1); width[3:2]=2; launch=2; tick; launch=0;
        peer_before=events[1]; local_n[0]=0; tick;
        check(bank_valid[1:0]==0 && !active[0] && tx_count[2:0]==0 && rx_count[2:0]==0 && oes[3:0]==0,"local reset clears entire assembled channel");
        local_n[0]=1; load_image(0,16'h403,16'h88); activate(0);
        check(events[1]>peer_before && active[1] && fetch_1==payload(0,16'h77),"peer wire stream survives reset and complete image recovery");

        // A same-edge manual pin write cannot steal an autonomous bit event.
        pin_write=2;
        while(!event_accept[1]) tick;
        #1; check(!pin_accept[1],"manual pin write stalls on autonomous pin event"); tick; pin_write=0;
        $display("PASS channel_system DEPTH=%0d USE_LATCHES=%0d checks=%0d: real load/swap/runtime/FIFO/pins, peer wire cadence, atomic FIFO launch and reset",DEPTH,USE_LATCHES,checks);
        $finish;
    end
endmodule
