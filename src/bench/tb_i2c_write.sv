`timescale 1ns/1ps
module tb_i2c_write;
    parameter integer USE_LATCHES=1;
    localparam integer WORDS=52,RECORD=56;
    reg clk=0,reset_n=0,command=0,channel=0,target=1;
    reg [1:0] local_n=3,ce=3,op=0,commit=0,stream=0;
    reg host_pop=1,wire_token=0;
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
    reg target_sda=0,target_scl=0,stuck=0;
    integer stretch_left=0,stretch_cycles=0;
    assign sda=oes[0]?pads[0]:1'bz;
    assign sda=target_sda?1'b0:1'bz;
    assign scl=oes[1]?pads[1]:1'bz;
    assign scl=target_scl?1'b0:1'bz;
    wire [7:0] inputs={6'b111111,scl,sda};
    wire peer_tx=oes[4]?pads[4]:1'b1;
    integer sent[0:1];
    integer wire_sent=0,wire_done=0,started=0,stopped=0,acknowledged=0,received=0,decoded=0;
    reg [7:0] expected_wire[0:8191],expected_peer[0:8191],expected_rx[0:8191];
    reg [15:0] vectors[0:3*RECORD-1];
    wire [15:0] host_data={8'h96 ^ sent[1][7:0],host_byte};
    // Shortest SCL phase, set-up and bus-free time in clocks: three of the program's periods, 8 or 13 clocks.
    integer checks=0,cycle=0,minimum=24,peer_before,stop_before,ack_before,deadline;
    integer bits_seen=0,byte_index=0,last_rise=0,last_fall=0,start_cycle=0,last_stop=0;
    integer nack_at=-1,transaction_nack=-1;
    reg transaction=0,captured=0,peer_decoding=0,nack=0;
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
    task check(input bit ok,input string message);
        begin checks++;if(!ok)$fatal(1,"i2c_write L=%0d cycle=%0d: %s",USE_LATCHES,cycle,message);end
    endtask
    task tick;
        reg [1:0] pushed;
        reg popped;
        reg [15:0] pushed_data;
        reg [7:0] popped_data;
        begin
            #2;cycle++;check(cycle<2000000,"test watchdog");
            pushed=host_accept;pushed_data=host_data;popped=rx_accept[0];popped_data=rx_data[7:0];
            if(reset_n) begin
                check(!seq_fault,"programs never trap");
                check((pads[1:0]&oes[1:0])==0,"open-drain pins never drive high");
                check(oes[3:2]==0,"unused local pins remain released");
                if(capture[0]) begin
                    check(!retire[0],"capture vetoes old retirement");
                    if(valid[0])check(!transaction && scl && sda && oes[1:0]==0 && !active[0],"capture requires STOP and released idle bus");
                    captured=1;
                end
            end
            if(target_scl && !oes[1])stretch_cycles++;
            clk=1;#2;
            for(integer g=0;g<2;g++)if(pushed[g])begin
                check(sent[g]<8192,"host oracle capacity");
                if(g==1)expected_peer[sent[g]]=pushed_data[15:8];
                if(g==0 && wire_token)begin expected_wire[wire_sent]=pushed_data[7:0];wire_sent++;end
                sent[g]++;
            end
            if(popped)begin
                check(received<acknowledged,"host response follows ACK clock");
                check(popped_data===expected_rx[received],"host ACK/NACK matches target response");received++;
            end
            clk=0;#1;
            if(!stuck && stretch_left>0)begin stretch_left--;if(stretch_left==0)target_scl=0;end
        end
    endtask
    // Independent resolved-bus target; a ninth clock is ACK. The first rise
    // after it is either the next byte's MSB or STOP setup, decided by the wire.
    always @(negedge sda)if(reset_n && local_n[0] && scl)begin
        check(!transaction,"no repeated START inside write");
        check(cycle-last_stop>=minimum,"bus-free interval before START");
        check(wire_done<wire_sent,"START has accepted host address");
        check(!expected_wire[wire_done][0] && expected_wire[wire_done][7:1]>=8 && expected_wire[wire_done][7:1]<=119,"ordinary write address");
        transaction=1;bits_seen=0;byte_index=0;observed=0;start_cycle=cycle;started++;
        transaction_nack=nack_at;
    end
    always @(posedge scl)if(reset_n && local_n[0] && transaction)begin
        check(cycle-last_fall>=minimum,"SCL low interval includes data setup");last_rise=cycle;
        if(bits_seen<8)begin
            observed={observed[6:0],sda};bits_seen++;
            if(bits_seen==8)begin
                check(wire_done<wire_sent,"no unrequested byte on bus");
                check(observed===expected_wire[wire_done],"wire byte and MSB-first bit order");
                wire_done++;nack=(byte_index==transaction_nack);
            end
        end else begin
            check(bits_seen==8 && !oes[0],"controller releases SDA for ACK clock");
            check(sda===nack,"resolved target ACK/NACK bit");
            expected_rx[acknowledged]={7'b0,nack};acknowledged++;bits_seen++;
        end
    end
    always @(negedge scl)if(reset_n && local_n[0] && transaction)begin
        if(byte_index==0 && bits_seen==0)check(cycle-start_cycle>=minimum,"START hold interval");
        else check(cycle-last_rise>=minimum,"SCL high interval waits for actual bus high");
        last_fall=cycle;
        if(bits_seen==8)target_sda=!nack;
        if(bits_seen==9)begin target_sda=0;bits_seen=0;observed=0;byte_index++;end
        target_scl=1;stretch_left=minimum+23+((started+byte_index+bits_seen)%7);
    end
    always @(posedge sda)if(reset_n && local_n[0] && scl && transaction)begin
        check(bits_seen==1 && observed==0 && byte_index>0,"STOP follows whole bytes and ACK clocks");
        check(cycle-last_rise>=minimum,"STOP setup interval");
        transaction=0;stopped++;last_stop=cycle;
    end
    always @(negedge local_n[0] or negedge reset_n)begin
        transaction=0;target_sda=0;target_scl=0;stretch_left=0;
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
    task token(input [7:0] value,input bit on_wire);
        integer before_sent;
        begin before_sent=sent[0];host_byte=value;wire_token=on_wire;stream[0]=1;while(sent[0]==before_sent)tick;stream[0]=0;wire_token=0;end
    endtask
    task byte_response(input [7:0] value);
        integer before_rx;
        begin before_rx=received;token(value,1);while(received==before_rx)tick;end
    endtask
    task drain;
        integer limit;
        begin
            limit=cycle+2000;
            while(tx_count[2:0]!=0 || pc[5:0]!=4 || transaction || received<acknowledged)begin
                check(cycle<limit,"transaction reaches STOP without another host token");tick;
            end
            check(scl && sda && wire_done==wire_sent && received==acknowledged,"all wire bytes and responses accounted at idle");
        end
    endtask
    task write_transaction(input integer length,input integer nack_index,input integer address);
        begin
            nack_at=nack_index;stop_before=stopped;byte_response(address<<1);
            for(integer i=0;i<length && (nack_index<0 || i<nack_index);i++)begin
                token(1,0);byte_response(i[7:0]);
            end
            if(nack_index<0)token(0,0);
            drain;check(stopped==stop_before+1,"exactly one STOP per requested transaction");
        end
    endtask
    initial begin
        sent[0]=0;sent[1]=0;
        if(!$value$plusargs("vectors=%s",vector_path))$fatal(1,"missing vectors");$readmemh(vector_path,vectors);
        tick;reset_n=1;load_image(0);load_image(1);commit=3;#1;check(ca==3,"bootstrap write and UART");tick;commit=0;
        repeat(12)tick;stream[1]=1;drain;
        // Stretch on the first data clock with update pending: catches unsafe
        // SAFE, ignored clock stretching, and use of internal timing as bus truth.
        load_image(2);stuck=1;nack_at=-1;token(8'hA0,1);
        while(pc[5:0]!=15 || !target_scl || oes[1])tick;
        captured=0;peer_before=decoded;commit=1;#1;check(ca[0] && !capture[0],"stretched write cannot capture update");tick;commit=0;
        repeat(200)tick;
        check(pc[5:0]==15 && !captured && !error[0] && !scl && decoded>peer_before,"stretch waits for actual SCL high");
        stuck=0;while(received==0)tick;
        while(pc[5:0]!=22)tick;
        peer_before=decoded;repeat(200)tick;
        check(transaction && !scl && !captured && decoded>peer_before,"host continuation starvation holds unsafe bus and peer runs");
        token(1,0);while(pc[5:0]!=24)tick;repeat(200)tick;
        check(transaction && !scl && !captured,"payload starvation after continuation stays unsafe");
        byte_response(8'h5A);token(0,0);
        while(!captured)tick;minimum=39;while(!valid[0])tick;drain;
        check(bank[0]==0 && stopped==1,"replacement follows complete STOP");
        for(integer address=8;address<=119;address++)write_transaction(2,-1,address);
        write_transaction(256,-1,80);
        write_transaction(0,-1,81);
        write_transaction(16,0,82);
        write_transaction(16,1,83);
        write_transaction(16,8,84);
        write_transaction(16,16,85);
        // Return to H=8 and repeat every payload value without replacing source.
        load_image(0);captured=0;commit=1;tick;commit=0;while(!captured)tick;minimum=24;while(!valid[0])tick;drain;
        write_transaction(256,-1,86);
        // Fill RX deliberately using wire-observed ACKs (fault/stress host),
        // then prove a blocked response cannot release STOP or accept an update.
        host_pop=0;nack_at=-1;
        for(integer q=0;q<4;q++)begin
            token(8'hA0,1);while(pc[5:0]!=22)tick;token(0,0);
            while(transaction || pc[5:0]!=4)tick;
        end
        nack_at=0;token(8'hA2,1);while(pc[5:0]!=20)tick;
        load_image(2);captured=0;peer_before=decoded;commit=1;#1;check(ca[0] && !capture[0],"RX-full transaction cannot capture");tick;commit=0;
        repeat(200)tick;check(pc[5:0]==20 && transaction && !scl && !captured && decoded>peer_before,"RX backpressure holds unfinished transaction");
        host_pop=1;while(!captured)tick;minimum=39;while(!valid[0])tick;drain;
        // ACK delivery followed by host starvation is not completion.
        load_image(0);nack_at=-1;byte_response(8'hA4);while(pc[5:0]!=22)tick;
        timeout_value[15:0]=32;held_pads=pads;held_oes=oes;commit=1;#1;check(ca[0] && !capture[0],"starved host enters unsafe drain");tick;commit=0;
        for(deadline=1;deadline<=32;deadline++)begin
            #1;check(!retire[0] && expired[0]==(deadline==32),"host starvation timeout counts system clocks");tick;
        end
        check(error[0] && transaction && pads[3:0]==held_pads[3:0] && oes[3:0]==held_oes[3:0],"timeout holds unfinished bus");
        peer_before=decoded;repeat(200)tick;check(decoded>peer_before,"peer survives local timeout");
        local_n[0]=0;tick;local_n[0]=1;check(oes[3:0]==0,"local reset releases outputs");
        load_image(0);commit=1;tick;commit=0;minimum=24;repeat(12)tick;drain;
        write_transaction(4,-1,87);write_transaction(4,2,88);
        check(started==stopped+1,"only timed-out transaction was abandoned");
        stream[1]=0;while(decoded<sent[1] || peer_decoding)tick;
        check(stretch_cycles>1000,"target stretching exercised beyond controller low time");
        $display("PASS i2c_write USE_LATCHES=%0d checks=%0d transactions=%0d bytes=%0d responses=%0d peer_uart=%0d stretch_cycles=%0d",USE_LATCHES,checks,stopped,wire_done,received,decoded,stretch_cycles);
        $finish;
    end
endmodule
