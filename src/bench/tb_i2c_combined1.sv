`timescale 1ns/1ps
module tb_i2c_combined1;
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
    integer started=0,stopped=0,acknowledged=0,received=0,decoded=0;
    reg [7:0] expected_peer[0:32767],expected_rx[0:32767];
    reg [15:0] vectors[0:3*RECORD-1];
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

    integer prefix_length=1, nack_at=-1, bus_byte=0, repeats=0;
    integer expected_starts=0, transfers=0;
    reg [7:0] prefix_seed=0, read_value=0, address_value=0;
    reg read_phase=0, read_complete=0, rejected_wire=0;
    reg [7:0] expected_byte=0;
    task check(input bit ok,input string message);
        begin checks++;if(!ok)$fatal(1,"i2c_combined1 L=%0d cycle=%0d: %s",USE_LATCHES,cycle,message);end
    endtask
    task tick;
        reg [1:0] pushed;
        reg popped;
        reg [15:0] pushed_data;
        reg [7:0] popped_data;
        begin
            #2;cycle++;check(cycle<5000000,"test watchdog");
            pushed=host_accept;pushed_data=host_data;popped=rx_accept[0];popped_data=rx_data[7:0];
            if(reset_n)begin
                check(!seq_fault,"programs never trap");
                check((pads[1:0]&oes[1:0])==0,"open-drain pins never drive high");
                check(oes[3:2]==0,"unused pins released");
                if(capture[0])begin
                    check(!retire[0],"capture vetoes retirement");
                    if(valid[0])check(!transaction && scl && sda && oes[1:0]==0,"capture requires STOP");
                    captured=1;
                end
            end
            if(target_scl && !oes[1])stretch_cycles++;
            clk=1;#2;
            for(integer g=0;g<2;g++)if(pushed[g])begin
                check(sent[g]<32768,"host oracle capacity");
                if(g==1)expected_peer[sent[g]]=pushed_data[15:8];
                sent[g]++;
            end
            if(popped)begin
                check(received<acknowledged,"host response follows ACK clock");
                check(popped_data===expected_rx[received],"host response pair matches wire");received++;
            end
            clk=0;#1;
            if(!stuck && stretch_left>0)begin stretch_left--;if(stretch_left==0)target_scl=0;end
        end
    endtask
    // Oracle follows physical bus edges and the requested transaction, never PC.
    always @(negedge sda)if(reset_n && local_n[0] && scl)begin
        check(cycle-last_rise>=minimum,"START setup waits for actual SCL high");
        if(transaction)begin
            check(!rejected_wire && !read_phase && bus_byte==prefix_length+1 && rises==1,
                  "repeated START follows complete write prefix");
            check(sda===1'b0,"repeated START pulls SDA low");repeats++;
        end else begin
            check(cycle-last_stop>=minimum,"bus free before initial START");
            check(expected_starts>started,"START requires host transaction");
            transaction=1;bus_byte=0;read_phase=0;read_complete=0;rejected_wire=0;
        end
        started++;rises=0;observed=0;start_cycle=cycle;
    end
    always @(posedge scl)if(reset_n && local_n[0])begin
        check(cycle-last_fall>=minimum,"SCL low includes data setup");last_rise=cycle;
        if(transaction)begin
            rises++;
            if(rises<=8)begin
                observed={observed[6:0],sda};
                if(read_phase && !read_complete)check(!oes[0],"controller releases SDA during read");
                if(rises==8)begin
                    if(read_phase)expected_byte=read_value;
                    else if(bus_byte==0)expected_byte=address_value<<1;
                    else if(bus_byte<=prefix_length)expected_byte=prefix_seed+bus_byte-1;
                    else expected_byte=(address_value<<1)|1;
                    check(observed===expected_byte,"wire byte order and value");
                end
            end else begin
                check(rises==9,"exactly nine clocks per byte");
                check(!oes[0],"ninth clock releases SDA for ACK or final NACK");
                if(read_phase)begin
                    check(!target_sda && sda,"final read is NACKed");read_complete=1;read_bytes++;
                end else begin
                    check(sda===(bus_byte==nack_at),"target ACK/NACK observed");
                    if(bus_byte==nack_at)rejected_wire=1;
                end
                expected_rx[acknowledged]={observed[6:0],sda};
                expected_rx[acknowledged+1]=observed;acknowledged+=2;transfers++;
            end
        end
    end
    always @(negedge scl)if(reset_n && local_n[0])begin
        if(transaction)begin
            if(rises==0)check(cycle-start_cycle>=minimum,"START hold interval");
            else check(cycle-last_rise>=minimum,"SCL high interval");
            if(rises==9)begin
                if(!read_phase)begin
                    bus_byte++;
                    if(bus_byte==prefix_length+2 && !rejected_wire)read_phase=1;
                end
                rises=0;observed=0;
            end
            if(read_phase && !read_complete)begin
                if(rises<8)target_sda=!read_value[7-rises];else target_sda=0;
            end else if(!read_phase && rises==8)target_sda=(bus_byte!=nack_at);
            else target_sda=0;
        end
        last_fall=cycle;
        target_scl=1;stretch_left=minimum+25+((started+bus_byte+rises)%5);
    end
    always @(posedge sda)if(reset_n && local_n[0] && scl && transaction)begin
        check((rejected_wire || read_complete) && rises==1,"STOP only after NACK or completed read");
        check(cycle-last_rise>=minimum,"STOP setup waits for actual SCL high");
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

    task token(input [7:0] value);
        integer before_sent;
        begin before_sent=sent[0];host_byte=value;stream[0]=1;
            while(sent[0]==before_sent)tick;stream[0]=0;end
    endtask
    task byte_transfer(input [7:0] value);
        integer before_rx;
        begin before_rx=received;token(0);token(value);while(received<before_rx+2)tick;end
    endtask
    task idle;
        integer limit;
        begin limit=cycle+4000;
            while(tx_count[2:0]!=0 || pc[5:0]!=4 || transaction)begin
                check(cycle<limit,"explicit STOP reaches idle");tick;end
            check(scl && sda && received==acknowledged,"idle released and responses accounted");
        end
    endtask
    task begin_transaction(input integer address,input integer length,input [7:0] seed,
                           input [7:0] value,input integer fail_at);
        begin
            address_value=address;prefix_length=length;prefix_seed=seed;read_value=value;nack_at=fail_at;
            expected_starts=started+1;token(3);
        end
    endtask
    task prefix_and_read;
        begin
            byte_transfer(address_value<<1);
            for(integer i=0;i<prefix_length && !rejected_wire;i++)byte_transfer(prefix_seed+i);
            if(!rejected_wire)begin
                expected_starts=started+1;token(3);byte_transfer((address_value<<1)|1);
                if(!rejected_wire)byte_transfer(255);
            end
        end
    endtask
    task transaction_case(input integer address,input integer length,input [7:0] seed,
                          input [7:0] value,input integer fail_at);
        integer old_start,old_stop,old_rx,old_read;
        begin
            old_start=started;old_stop=stopped;old_rx=received;old_read=read_bytes;
            begin_transaction(address,length,seed,value,fail_at);prefix_and_read;
            check(transaction && stopped==old_stop,"responses precede explicit STOP");
            token(2);idle;
            check(stopped==old_stop+1,"exactly one STOP per combined transaction");
            check(started==old_start+((fail_at<0 || fail_at==length+1)?2:1),"exact START and repeated START count");
            check(received==old_rx+2*((fail_at<0)?length+3:fail_at+1),"exact response framing");
            check(read_bytes==old_read+((fail_at<0)?1:0),"exact received payload count");
        end
    endtask
    task reload;
        begin local_n[0]=0;tick;stuck=0;ce[0]=1;local_n[0]=1;
            check(oes[3:0]==0,"reset releases local pins");load_image(0);commit=1;tick;commit=0;
            minimum=24;timeout_value[15:0]=60000;repeat(12)tick;idle;end
    endtask
    initial begin
        sent[0]=0;sent[1]=0;
        if(!$value$plusargs("vectors=%s",vector_path))$fatal(1,"missing vectors");$readmemh(vector_path,vectors);
        tick;reset_n=1;load_image(0);load_image(1);commit=3;tick;commit=0;
        repeat(12)tick;stream[1]=1;idle;
        // Stage an update before the FIRST transfer, catching premature SAFE mutants.
        load_image(2);begin_transaction(80,2,8'h96,8'ha5,-1);
        deadline=cycle+3000;
        while(!transaction)begin check(cycle<deadline,"START command produces START");tick;end
        captured=0;commit=1;#1;check(ca[0] && !capture[0],"START prevents update capture");tick;commit=0;
        prefix_and_read;peer_before=decoded;repeat(200)tick;
        check(transaction && !captured && decoded>peer_before,"completed read without STOP remains unsafe");
        token(2);while(!captured)tick;minimum=39;while(!valid[0])tick;idle;
        check(bank[0]==0,"capture follows explicit STOP");
        for(integer value=0;value<256;value++)transaction_case(80,1,value,value,-1);
        for(integer address=8;address<=119;address++)transaction_case(address,2,8'hfe,address[7:0],-1);
        for(integer fail=0;fail<=4;fail++)transaction_case(81,3,8'h7e,8'h55,fail);
        transaction_case(82,256,0,8'hff,-1);
        // Return to H=8, then cover every read byte again.
        load_image(0);captured=0;commit=1;tick;commit=0;while(!captured)tick;
        minimum=24;while(!valid[0])tick;idle;
        for(integer value=0;value<256;value++)transaction_case(83,1,255-value,value,-1);
        // RX full: two transfers fill the queue; third is blocked after its ACK.
        begin_transaction(84,2,8'h33,8'h66,-1);host_pop=0;
        token(0);token(168);token(0);token(8'h33);token(0);token(8'h34);
        while(pc[5:0]!=19 || acknowledged-received!=6)tick;
        load_image(2);captured=0;commit=1;tick;commit=0;peer_before=decoded;repeat(200)tick;
        check(!captured && transaction && decoded>peer_before,"RX full preserves unsafe transaction and peer");
        host_pop=1;while(received<acknowledged)tick;
        expected_starts=started+1;token(3);byte_transfer(169);byte_transfer(255);token(2);
        while(!captured)tick;minimum=39;while(!valid[0])tick;idle;
        // NACK does not autonomously STOP. Bound a missing host STOP using the
        // existing pending-update watchdog with CE held low for all T cycles.
        load_image(0);begin_transaction(85,1,0,0,0);byte_transfer(170);
        while(pc[5:0]!=4)tick;held_pads=pads;held_oes=oes;ce[0]=0;timeout_value[15:0]=32;
        captured=0;commit=1;#1;check(ca[0] && !capture[0],"NACK without STOP is unsafe");tick;commit=0;
        for(deadline=1;deadline<=32;deadline++)begin
            #1;check(!retire[0] && expired[0]==(deadline==32),"watchdog counts system clocks with CE low");tick;end
        check(error[0] && !captured && transaction && pads[3:0]==held_pads[3:0] && oes[3:0]==held_oes[3:0],"timeout preserves unfinished bus");
        peer_before=decoded;repeat(200)tick;check(decoded>peer_before,"peer survives timeout");reload;
        transaction_case(86,2,8'hff,0,-1);
        // STOP can stretch after all responses have been delivered.
        load_image(2);begin_transaction(87,1,8'h12,8'h34,-1);prefix_and_read;
        stuck=1;token(2);while(pc[5:0]!=27 || oes[1])tick;
        check(transaction && !scl && received==acknowledged,"responses do not establish STOP completion");
        timeout_value[15:0]=32;commit=1;tick;commit=0;
        for(deadline=1;deadline<=32;deadline++)begin
            #1;check(expired[0]==(deadline==32),"stretched STOP watchdog deadline");tick;end
        check(error[0] && transaction,"stretched STOP times out unsafe");reload;
        transaction_case(88,1,8'h96,8'hff,-1);
        stream[1]=0;while(decoded<sent[1] || peer_decoding)tick;
        check(stretch_cycles>1000,"actual SCL stretching exercised");
        check(started==stopped+repeats+2,"two reset-abandoned transactions accounted");
        $display("PASS i2c_combined1 USE_LATCHES=%0d checks=%0d transactions=%0d repeated_starts=%0d reads=%0d transfers=%0d responses=%0d peer_uart=%0d stretch_cycles=%0d",USE_LATCHES,checks,stopped,repeats,read_bytes,transfers,received,decoded,stretch_cycles);
        $finish;
    end
endmodule
