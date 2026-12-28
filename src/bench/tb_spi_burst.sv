`timescale 1ns/1ps
module tb_spi_burst;
    parameter integer DEPTH=16,USE_LATCHES=0,BYTES=2,LOOP_PROGRAM=0;
    localparam integer IDLE_PC=LOOP_PROGRAM?3:2,STARVED_PC=LOOP_PROGRAM?3:8,
        PUSH_PC=LOOP_PROGRAM?8:7,SWEEP_BYTES=((256+BYTES-1)/BYTES)*BYTES;
    localparam integer WORDS=DEPTH+4,IW=$clog2(WORDS+1),RECORD=WORDS+4;
    reg clk=0,reset_n=0,command=0,channel=0,target=1;
    reg [1:0] local_n=3,ce=3,op=0,commit=0,stream=0;
    reg host_pop=1;
    reg [IW-1:0] index=0;
    reg [15:0] data=0,tag=0,crc=0;
    reg [31:0] timeout_value={16'd60000,16'd60000};
    wire accept,reject,retry;
    wire [1:0] host_accept,rx_accept,bank,ready,valid,error,seq_fault,ca,cr,capture,expired,init,retire,events,active;
    wire [7:0] pads,oes;
    wire [11:0] pc;
    wire [5:0] tx_count;
    wire [15:0] rx_data;
    reg [7:0] inputs=8'hff;
    wire cs=oes[3]?pads[3]:1'b1,sck=oes[1]?pads[1]:1'b0,mosi=oes[0]?pads[0]:1'b0;
    wire peer_tx=oes[4]?pads[4]:1'b1;
    integer sent[0:1];
    integer spi_consumed=0,frames=0,received=0,decoded=0,wire_bytes=0,supply_target=0;
    reg [7:0] expected_tx[0:1][0:4095],expected_rx[0:4095];
    reg [15:0] vectors[0:3*RECORD-1];
    wire [15:0] host_data={8'h96 ^ sent[1][7:0],8'h5a ^ sent[0][7:0]};
    integer checks=0,cycle=0,half_period=4,peer_before,frames_before,deadline;
    integer rises=0,falls=0,last_edge=0;
    reg transaction=0,captured=0,peer_decoding=0;
    reg [7:0] observed,reply,expected_byte;
    string vector_path;
    pe_programmable_proto #(.DEPTH(DEPTH),.USE_LATCHES(USE_LATCHES)) dut (.commit_keep_i(1'b0), 
        .clk_i(clk),.reset_n_i(reset_n),.channel_reset_n_i(local_n),.execution_enable_i(ce),
        .command_i(command),.command_channel_i(channel),.command_bank_i(target),.operation_i(op),
        .index_i(index),.data_i(data),.tag_i(tag),.crc_i(crc),.load_accept_o(accept),.load_reject_o(reject),.load_retry_o(retry),
        .commit_i(commit),.timeout_i(timeout_value),.flush_i(4'b0),.host_tx_push_i(stream),.host_rx_pop_i({1'b0,host_pop}),
        .host_tx_data_i(host_data),.host_tx_accept_o(host_accept),.host_tx_retry_o(),
        .host_rx_accept_o(rx_accept),.host_rx_retry_o(),.host_rx_data_o(rx_data),
        .asynchronous_pins_i(inputs),.pin_data_o(pads),.pin_oe_o(oes),.bank_o(bank),.ready_o(ready),.valid_o(valid),.error_o(error),
        .seq_fault_o(seq_fault),.commit_accept_o(ca),.commit_reject_o(cr),.capture_o(capture),.timeout_o(expired),
        .initialize_o(init),.retire_o(retire),.pc_o(pc),.event_o(events),.runtime_active_o(active),.tx_count_o(tx_count),
        .rx_drop_o(),.rx_overflow_o()
    );
    task check(input bit ok,input string message);
        begin checks++;if(!ok) $fatal(1,"spi_burst D=%0d L=%0d cycle=%0d: %s",DEPTH,USE_LATCHES,cycle,message);end
    endtask
    task tick;
        reg [1:0] pushed;
        reg popped;
        reg [15:0] pushed_data;
        reg [7:0] popped_data;
        begin
            #2;cycle++;check(cycle<1000000,"test watchdog");
            pushed=host_accept;pushed_data=host_data;popped=rx_accept[0];popped_data=rx_data[7:0];
            if(reset_n) begin
                check(!seq_fault,"programs never trap");check(!oes[2],"MISO remains an input");
                if(capture[0]) begin check(cs && !active[0] && !retire[0],"SAFE capture follows CS release and vetoes retirement");captured=1;end
            end
            clk=1;#2;
            for(integer g=0;g<2;g++) if(pushed[g]) begin
                check(sent[g]<4096,"TX oracle capacity");expected_tx[g][sent[g]]=pushed_data[g*8 +: 8];sent[g]++;
            end
            if(sent[0]==supply_target) stream[0]=0;
            if(popped) begin
                check(received<wire_bytes,"RX only after a completed wire byte");
                check(popped_data===expected_rx[received],$sformatf("MISO byte expected=%h actual=%h",expected_rx[received],popped_data));received++;
            end
            clk=0;#1;
        end
    endtask
    // Independent mode-0 peripheral: source reply solely from wire byte number,
    // sample MOSI on wire rising edges, update MISO on wire falling edges.
    always @(negedge cs) if(reset_n && local_n[0]) begin
        check(!transaction && !sck,"CS asserts with idle-low clock");
        reply=(wire_bytes*37)^8'hc3;observed=0;rises=0;falls=0;last_edge=cycle;transaction=1;
        inputs[2]=reply[7];
    end
    always @(posedge sck) if(reset_n && local_n[0]) begin
        check(transaction && !cs && rises==falls && rises<8*BYTES,"valid SPI sample edge within burst");
        if(rises%8==0) begin
            check(spi_consumed<sent[0],"SPI byte has acknowledged host input");
            expected_byte=expected_tx[0][spi_consumed];spi_consumed++;
            check(cycle-last_edge>=half_period,"first bit setup or inter-byte low pause");
        end else check(cycle-last_edge==half_period,"SPI low half-period within byte");
        observed={observed[6:0],mosi};rises++;last_edge=cycle;
    end
    always @(negedge sck) if(reset_n && local_n[0]) begin
        check(transaction && !cs && rises==falls+1,"valid SPI trailing edge");
        check(cycle-last_edge==half_period,"SPI high half-period");falls++;last_edge=cycle;
        if(falls%8==0) begin
            check(observed===expected_byte,$sformatf("MOSI byte expected=%h actual=%h",expected_byte,observed));
            expected_rx[wire_bytes]=reply;wire_bytes++;
            reply=(wire_bytes*37)^8'hc3;observed=0;inputs[2]=reply[7];
        end else inputs[2]=reply[7-(falls%8)];
    end
    always @(posedge cs) if(transaction) begin
        if(reset_n && local_n[0]) begin
            check(!sck && rises==8*BYTES && falls==8*BYTES,"CS releases only after the complete burst");
            check(cycle>last_edge,"CS holds after final clock edge");
            frames++;
        end
        transaction=0;inputs[2]=1;
    end
    always @(mosi) if(reset_n && local_n[0] && transaction)
        check(!sck,"MOSI remains stable throughout the high clock phase");
    initial forever begin
        @(negedge peer_tx);
        if(reset_n && local_n[1]) begin : decode_peer
            reg [7:0] value,oracle;
            peer_decoding=1;check(decoded<sent[1],"peer start has acknowledged byte");oracle=expected_tx[1][decoded];
            repeat(5) @(posedge clk);#1;check(!peer_tx,"peer start midpoint");
            for(integer i=0;i<8;i++) begin repeat(11) @(posedge clk);#1;value[i]=peer_tx;end
            repeat(11) @(posedge clk);#1;check(peer_tx,"peer stop midpoint");
            repeat(6) @(posedge clk);#1;check(value===oracle,"peer UART payload");decoded++;peer_decoding=0;
        end
    end
    task send(input integer id,input [1:0] operation,input integer address,input [15:0] value);
        begin
            channel=vectors[id*RECORD][0];target=vectors[id*RECORD+1][0];
            tag=vectors[id*RECORD+2];crc=vectors[id*RECORD+3];op=operation;index=address;data=value;command=1;
            #1;check(accept && !reject && !retry,"image command accepted");tick;command=0;tick;
        end
    endtask
    task load_image(input integer id);
        begin send(id,0,0,0);for(integer i=0;i<WORDS;i++) send(id,1,i,vectors[id*RECORD+4+i]);send(id,2,0,0);end
    endtask
    task start_supply(input integer count);
        begin supply_target=sent[0]+count;stream[0]=1;end
    endtask
    task supply(input integer count);
        begin
            start_supply(count);
            while(sent[0]<supply_target) tick;
        end
    endtask
    task drain;
        begin
            while(stream[0] || tx_count[2:0]!=0 || pc[5:0]!=IDLE_PC || !cs || received<wire_bytes) tick;
            check(cs && received==wire_bytes && spi_consumed==sent[0],"all supplied burst bytes and responses accounted");
        end
    endtask
    task finish_test;
        begin
            stream[1]=0;while(decoded<sent[1] || peer_decoding) tick;
            $display("PASS spi_burst DEPTH=%0d USE_LATCHES=%0d BYTES=%0d checks=%0d full_duplex=%0d transactions=%0d peer_uart=%0d LOOP_PROGRAM=%0d",DEPTH,USE_LATCHES,BYTES,checks,received,frames,decoded,LOOP_PROGRAM);
            $finish;
        end
    endtask
    initial begin
        sent[0]=0;sent[1]=0;
        if(!$value$plusargs("vectors=%s",vector_path)) $fatal(1,"missing vectors");$readmemh(vector_path,vectors);
        tick;reset_n=1;load_image(0);load_image(1);commit=3;#1;check(ca==3,"bootstrap SPI and UART");tick;commit=0;
        repeat(12) tick;check(valid==3 && cs && !sck,"SPI idle after initialization");
        stream[1]=1;
        // Count one has no intermediate-byte stall; exercise both timing images
        // and idle replacement. Multi-byte cases below test unsafe draining.
        if(BYTES==1) begin
            supply(256);drain;check(frames==256,"one-count loop executes exactly one byte per CS");
            load_image(2);commit=1;#1;check(ca[0] && capture[0],"idle one-byte loop can be captured");
            tick;commit=0;half_period=7;while(!valid[0]) tick;
            supply(256);drain;check(frames==512,"one-count loop uses replacement timing image");
            finish_test;
        end
        // Host starvation between bytes: runtime is quiescent but CS is low.
        // A pending image must wait for the rest of the transaction.
        load_image(2);supply(1);while(pc[5:0]!=STARVED_PC || wire_bytes!=1) tick;
        check(!cs && !sck && !active[0],"TX-starved burst pauses selected with clock low");
        captured=0;peer_before=decoded;commit=1;#1;
        check(ca[0] && !capture[0],"starved transaction cannot be captured");tick;commit=0;
        repeat(200) tick;
        check(!captured && !error[0] && bank[0]==1 && pc[5:0]==STARVED_PC && decoded>peer_before,"update waits through TX starvation and peer progresses");
        supply(BYTES-1);while(!captured) tick;half_period=7;while(!valid[0]) tick;drain;
        check(bank[0]==0 && frames==1,"replacement follows entire CS transaction");
        frames_before=frames;supply(SWEEP_BYTES);drain;
        check(frames==frames_before+SWEEP_BYTES/BYTES,"all byte values at H=7 in exact-size bursts");
        // Fill the four-byte RX FIFO, then block the first byte of the next
        // group. CS stays asserted until space appears and remaining bytes finish.
        load_image(0);host_pop=0;start_supply((4/BYTES+1)*BYTES);
        while(pc[5:0]!=PUSH_PC || wire_bytes-received<5) tick;
        check(!cs && !sck && !active[0],"RX-full burst pauses selected between bytes");
        captured=0;peer_before=decoded;commit=1;#1;check(ca[0] && !capture[0],"RX backpressure prevents premature capture");tick;commit=0;
        repeat(200) tick;check(!captured && pc[5:0]==PUSH_PC && decoded>peer_before,"blocked PUSH preserves whole transaction boundary");
        host_pop=1;while(!captured) tick;half_period=4;while(!valid[0]) tick;drain;
        check(bank[0]==1,"RX-stalled transaction finishes before replacement");
        frames_before=frames;supply(SWEEP_BYTES);drain;
        check(frames==frames_before+SWEEP_BYTES/BYTES,"all byte values at H=4 in exact-size bursts");
        if(LOOP_PROGRAM && BYTES==4) begin
            // Leave one resident response, then block the fourth (final) PUSH
            // of the next transaction. The loop program releases CS after PUSH.
            frames_before=frames;host_pop=0;supply(4);
            while(frames==frames_before) tick;
            host_pop=1;repeat(3) tick;host_pop=0;
            check(wire_bytes-received==1,"one resident response before final-byte stall");
            frames_before=frames;supply(4);
            while(pc[5:0]!=PUSH_PC || wire_bytes-received<5) tick;
            check(rises==32 && falls==32 && !cs && !sck,"final PUSH holds CS after all wire clocks");
            peer_before=decoded;repeat(200) tick;
            check(frames==frames_before && !cs && decoded>peer_before,"final response backpressure holds selection while peer runs");
            host_pop=1;drain;check(frames==frames_before+1,"final response acceptance permits CS release");
        end
        // Missing host data can exhaust the watchdog even with execution enabled.
        // The completed first byte remains observable before the transaction abort.
        load_image(2);frames_before=wire_bytes;supply(1);while(pc[5:0]!=STARVED_PC || wire_bytes!=frames_before+1) tick;repeat(4) tick;
        check(received==wire_bytes,"completed partial-transaction response already delivered");
        timeout_value[15:0]=32;commit=1;#1;check(ca[0] && !capture[0],"incomplete burst enters unsafe drain");tick;commit=0;
        for(deadline=1;deadline<=32;deadline++) begin
            #1;check(!retire[0] && pc[5:0]==STARVED_PC && expired[0]==(deadline==32),"starved burst watchdog uses exact system clocks");tick;
        end
        check(error[0] && !cs && !sck,"timeout holds CS and clock state");peer_before=decoded;repeat(200) tick;
        check(error[0] && decoded>peer_before,"local timeout leaves UART peer running");
        local_n[0]=0;tick;spi_consumed=sent[0];wire_bytes=received;local_n[0]=1;half_period=4;
        load_image(0);commit=1;#1;check(ca[0],"local reset fresh SPI image");tick;commit=0;repeat(12) tick;
        frames_before=frames;supply(BYTES*8);drain;check(frames==frames_before+8,"burst recovery after local reset");
        finish_test;
    end
endmodule
