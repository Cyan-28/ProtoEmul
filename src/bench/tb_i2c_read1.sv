`timescale 1ns/1ps
module tb_i2c_read1;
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
    reg [7:0] expected_wire[0:16383],expected_peer[0:16383],expected_rx[0:16383];
    reg [15:0] vectors[0:3*RECORD-1];
    wire [15:0] host_data={8'h96 ^ sent[1][7:0],host_byte};
    // Shortest SCL phase, set-up and bus-free time in clocks: three of the program's periods, 8 or 13 clocks.
    integer checks=0,cycle=0,minimum=24,peer_before,stop_before,ack_before,deadline;
    integer last_rise=0,last_fall=0,start_cycle=0,last_stop=0;
    integer read_bytes=0,rises=0;
    reg [7:0] prepared_read=0,target_byte=0,expected_address=0,read_observed=0;
    reg prepared_nack=0;
    reg [7:0] expected_read[0:16383];
    reg expected_nack[0:16383];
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
        begin checks++;if(!ok)$fatal(1,"i2c_read1 L=%0d cycle=%0d: %s",USE_LATCHES,cycle,message);end
    endtask
    task tick;
        reg [1:0] pushed;
        reg popped;
        reg [15:0] pushed_data;
        reg [7:0] popped_data;
        begin
            #2;cycle++;check(cycle<3000000,"test watchdog");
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
                check(sent[g]<16384,"host oracle capacity");
                if(g==1)expected_peer[sent[g]]=pushed_data[15:8];
                if(g==0)begin
                    expected_wire[wire_sent]=pushed_data[7:0];
                    expected_read[wire_sent]=prepared_read;expected_nack[wire_sent]=prepared_nack;wire_sent++;
                end
                sent[g]++;
            end
            if(popped)begin
                check(received<acknowledged,"host response follows ACK clock");
                check(popped_data===expected_rx[received],"host response matches target address status or data");received++;
            end
            clk=0;#1;
            if(!stuck && stretch_left>0)begin stretch_left--;if(stretch_left==0)target_scl=0;end
        end
    endtask
    // Target receives the read address, then drives exactly one data byte.
    // Expectations use accepted host addresses and independently chosen data.
    always @(negedge sda)if(reset_n && local_n[0] && scl)begin
        check(!transaction,"no repeated START in direct read");
        check(cycle-last_stop>=minimum,"bus-free interval before START");
        check(wire_done<wire_sent,"START has accepted host address");
        expected_address=expected_wire[wire_done];target_byte=expected_read[wire_done];nack=expected_nack[wire_done];
        check(expected_address[0] && expected_address[7:1]>=8 && expected_address[7:1]<=119,"ordinary read address");
        transaction=1;rises=0;observed=0;read_observed=0;start_cycle=cycle;started++;
    end
    always @(posedge scl)if(reset_n && local_n[0] && transaction)begin
        check(cycle-last_fall>=minimum,"SCL low interval includes data setup");last_rise=cycle;
        rises++;
        if(rises<=8)begin
            observed={observed[6:0],sda};
            if(rises==8)begin
                check(observed===expected_address,"wire address and MSB-first bit order");wire_done++;
            end
        end else if(rises==9)begin
            check(!oes[0],"controller releases SDA for address ACK");
            check(sda===nack,"resolved target address ACK/NACK");
            expected_rx[acknowledged]={expected_address[6:0],nack};acknowledged++;
        end else if(nack)begin
            check(rises==10 && !sda,"address NACK is followed only by STOP setup");
        end else if(rises<=17)begin
            check(!oes[0],"controller releases SDA for target data");
            check(sda===target_byte[17-rises],"resolved target data bit");
            read_observed={read_observed[6:0],sda};
            if(rises==17)check(read_observed===target_byte,"wire read data and bit order");
        end else if(rises==18)begin
            check(!oes[0] && !target_sda && sda,"controller NACKs final byte by releasing SDA");
            expected_rx[acknowledged]=target_byte;acknowledged++;read_bytes++;
        end else begin
            check(rises==19 && !sda,"only STOP setup follows final NACK");
        end
    end
    always @(negedge scl)if(reset_n && local_n[0] && transaction)begin
        if(rises==0)check(cycle-start_cycle>=minimum,"START hold interval");
        else check(cycle-last_rise>=minimum,"SCL high interval waits for actual bus high");
        last_fall=cycle;
        if(rises==8)target_sda=!nack;
        if(rises>=9 && rises<=16)target_sda=nack?0:!target_byte[16-rises];
        if(rises>=17)target_sda=0;
        target_scl=1;stretch_left=minimum+23+((started+rises)%7);
    end
    always @(posedge sda)if(reset_n && local_n[0] && scl && transaction)begin
        check(rises==(nack?10:19),"STOP follows address NACK or complete read and final NACK");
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
    task request(input integer address,input [7:0] value,input bit reject_address);
        integer before_sent;
        begin
            before_sent=sent[0];host_byte=(address<<1)|1;prepared_read=value;prepared_nack=reject_address;
            stream[0]=1;while(sent[0]==before_sent)tick;stream[0]=0;
        end
    endtask
    task idle;
        integer limit;
        begin
            limit=cycle+3000;
            while(tx_count[2:0]!=0 || pc[5:0]!=4 || transaction)begin
                check(cycle<limit,"direct read completes without another host token");tick;
            end
            check(scl && sda && wire_done==wire_sent,"all requested addresses accounted at idle");
        end
    endtask
    task drain;
        begin idle;while(received<acknowledged)tick;end
    endtask
    task read_transaction(input integer address,input [7:0] value,input bit reject_address);
        integer before_stop,before_read,before_rx;
        begin
            before_stop=stopped;before_read=read_bytes;before_rx=received;
            request(address,value,reject_address);drain;
            check(stopped==before_stop+1 && read_bytes==before_read+!reject_address,"one STOP and conditional data byte");
            check(received==before_rx+(reject_address?1:2),"exact response framing for address ACK/NACK");
        end
    endtask
    initial begin
        sent[0]=0;sent[1]=0;
        if(!$value$plusargs("vectors=%s",vector_path))$fatal(1,"missing vectors");$readmemh(vector_path,vectors);
        tick;reset_n=1;target_scl=1;stuck=1;
        load_image(0);load_image(1);commit=3;#1;check(ca==3,"bootstrap read and UART");tick;commit=0;
        repeat(12)tick;stream[1]=1;repeat(200)tick;
        check(valid==3 && pc[5:0]==1 && started==0 && decoded>0,"busy SCL prevents START while peer runs");
        target_sda=1;tick;stuck=0;target_scl=0;repeat(100)tick;
        check(pc[5:0]==2 && started==0,"busy SDA prevents START until bus free");target_sda=0;drain;
        load_image(2);stuck=1;request(80,8'h96,0);
        while(pc[5:0]!=15 || !target_scl || oes[1])tick;
        captured=0;peer_before=decoded;commit=1;#1;check(ca[0] && !capture[0],"stretched read cannot capture update");tick;commit=0;
        repeat(200)tick;
        check(pc[5:0]==15 && !captured && !error[0] && !scl && decoded>peer_before,"stretch waits for actual SCL high");
        stuck=0;while(!captured)tick;minimum=39;while(!valid[0])tick;drain;
        check(bank[0]==0 && stopped==1 && read_bytes==1,"replacement follows read NACK and STOP");
        read_transaction(81,8'h5A,1);
        for(integer value=0;value<256;value++)read_transaction(82,value[7:0],0);
        for(integer address=8;address<=119;address++)read_transaction(address,address[7:0]^8'hA5,address[0]);
        load_image(0);captured=0;commit=1;tick;commit=0;while(!captured)tick;minimum=24;while(!valid[0])tick;drain;
        for(integer value=0;value<256;value++)read_transaction(83,value[7:0],0);
        // Three queued responses, then a fourth address response and blocked
        // fifth data response: a delivered prefix is not a complete transfer.
        host_pop=0;request(84,8'h01,1);idle;request(85,8'h02,0);idle;
        request(86,8'h81,0);while(pc[5:0]!=25)tick;
        load_image(2);captured=0;peer_before=decoded;commit=1;#1;check(ca[0] && !capture[0],"blocked data response cannot capture update");tick;commit=0;
        repeat(200)tick;
        check(pc[5:0]==25 && transaction && !scl && !captured && decoded>peer_before,"RX-full holds STOP after final NACK");
        host_pop=1;while(!captured)tick;minimum=39;while(!valid[0])tick;drain;
        // Address response backpressure also pauses before the target data byte.
        host_pop=0;request(87,8'h00,0);idle;request(88,8'hFF,0);idle;
        request(89,8'h55,0);while(pc[5:0]!=20)tick;
        peer_before=decoded;repeat(200)tick;
        check(transaction && !scl && decoded>peer_before,"RX-full address response stalls before target data");
        host_pop=1;drain;
        // Force SCL low during STOP after both host response bytes arrived.
        load_image(0);ack_before=read_bytes;request(90,8'hAA,0);
        while(read_bytes==ack_before)tick;stuck=1;
        while(pc[5:0]!=30 || oes[1])tick;
        check(received==acknowledged && transaction && !scl,"read response can precede a stuck STOP");
        held_pads=pads;held_oes=oes;timeout_value[15:0]=32;commit=1;#1;check(ca[0] && !capture[0],"unfinished STOP enters unsafe drain");tick;commit=0;
        for(deadline=1;deadline<=32;deadline++)begin
            #1;check(!retire[0] && expired[0]==(deadline==32),"STOP timeout counts system clocks");tick;
        end
        check(error[0] && transaction && pads[3:0]==held_pads[3:0] && oes[3:0]==held_oes[3:0],"timeout holds unfinished read bus");
        peer_before=decoded;repeat(200)tick;check(decoded>peer_before,"peer survives local timeout");
        local_n[0]=0;tick;stuck=0;local_n[0]=1;check(oes[3:0]==0,"local reset releases outputs");
        load_image(0);commit=1;tick;commit=0;minimum=24;repeat(12)tick;drain;
        read_transaction(91,8'h00,0);read_transaction(92,8'hFF,0);read_transaction(93,8'hA5,1);
        check(started==stopped+1,"only timed-out STOP was abandoned");
        stream[1]=0;while(decoded<sent[1] || peer_decoding)tick;
        check(stretch_cycles>1000,"target stretching exercised beyond controller low time");
        $display("PASS i2c_read1 USE_LATCHES=%0d checks=%0d transactions=%0d reads=%0d responses=%0d peer_uart=%0d stretch_cycles=%0d",USE_LATCHES,checks,stopped,read_bytes,received,decoded,stretch_cycles);
        $finish;
    end
endmodule
