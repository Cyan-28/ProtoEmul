`timescale 1ns/1ps
module tb_i2c_probe;
    parameter integer USE_LATCHES=1;
    localparam integer DEPTH=48,WORDS=52,IW=6,RECORD=56;
    reg clk=0,reset_n=0,command=0,channel=0,target=1;
    reg [1:0] local_n=3,ce=3,op=0,commit=0,stream=0;
    reg host_pop=1;
    reg [IW-1:0] index=0;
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
    integer consumed=0,started=0,stopped=0,acknowledged=0,received=0,decoded=0,supply_target=0;
    reg [7:0] expected_tx[0:1][0:4095],expected_rx[0:4095];
    reg [15:0] vectors[0:3*RECORD-1];
    wire [7:0] probe_address=((sent[0]%112)+8)<<1;
    wire [15:0] host_data={8'h96 ^ sent[1][7:0],probe_address};
    // Shortest SCL phase, set-up and bus-free time in clocks: three of the program's periods, 8 or 13 clocks.
    integer checks=0,cycle=0,minimum=24,peer_before,stop_before,ack_before,deadline;
    integer rises=0,last_rise=0,last_fall=0,start_cycle=0,last_stop=0;
    reg transaction=0,captured=0,peer_decoding=0;
    reg [7:0] observed,expected_byte,held_pads,held_oes;
    reg nack;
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
        begin checks++;if(!ok)$fatal(1,"i2c_probe L=%0d cycle=%0d: %s",USE_LATCHES,cycle,message);end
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
                check(!seq_fault,"programs never trap");
                check((pads[1:0]&oes[1:0])==0,"open-drain pins never drive high");
                check(oes[3:2]==0,"unused local pins remain released");
                if(capture[0]) begin
                    check(!retire[0],"capture vetoes old retirement");
                    if(valid[0])check(!transaction && scl && sda && oes[1:0]==0 && !active[0],"capture requires STOP and released idle bus");
                    captured=1;
                end
            end
            if(target_scl && !oes[1]) stretch_cycles++;
            clk=1;#2;
            for(integer g=0;g<2;g++) if(pushed[g]) begin
                check(sent[g]<4096,"TX oracle capacity");expected_tx[g][sent[g]]=pushed_data[g*8 +: 8];sent[g]++;
            end
            if(sent[0]==supply_target)stream[0]=0;
            if(popped) begin
                check(received<acknowledged,"host response follows the ACK clock");
                check(popped_data===expected_rx[received],"host ACK/NACK matches target response");received++;
            end
            clk=0;#1;
            if(!stuck && stretch_left>0) begin
                stretch_left--;
                if(stretch_left==0)target_scl=0;
            end
        end
    endtask
    // Resolved wired-AND bus and independent target. This target ACKs/NACKs
    // according to address bits and stretches each low phase by varying amounts.
    always @(negedge sda) if(reset_n && local_n[0] && scl) begin
        check(!transaction,"no repeated START inside a probe");
        check(cycle-last_stop>=minimum,"bus-free interval before START");
        check(consumed<sent[0],"START has an acknowledged host address");
        expected_byte=expected_tx[0][consumed];consumed++;started++;
        check(!expected_byte[0] && expected_byte[7:1]>=8 && expected_byte[7:1]<=119,"host supplies an ordinary write address");
        transaction=1;rises=0;observed=0;start_cycle=cycle;
    end
    always @(posedge scl) if(reset_n && local_n[0] && transaction) begin
        check(cycle-last_fall>=minimum,"SCL low interval includes data setup");
        last_rise=cycle;
        if(rises<8) begin
            observed={observed[6:0],sda};rises++;
            if(rises==8) begin
                check(observed===expected_byte,"wire address and MSB-first bit order");
                nack=observed[2]^observed[5];
            end
        end else if(rises==8) begin
            check(!oes[0],"controller releases SDA for ACK clock");
            check(sda===nack,"resolved target ACK/NACK bit");
            expected_rx[acknowledged]={7'b0,nack};acknowledged++;rises++;
        end else begin
            check(rises==9 && !sda,"only STOP setup follows the ACK clock");rises++;
        end
    end
    always @(negedge scl) if(reset_n && local_n[0] && transaction) begin
        if(rises==0)check(cycle-start_cycle>=minimum,"START hold interval");
        else check(cycle-last_rise>=minimum,"SCL high interval waits for actual bus high");
        last_fall=cycle;
        if(rises==8) target_sda=!nack;
        if(rises==9) target_sda=0;
        target_scl=1;stretch_left=minimum+23+((started+rises)%7);
    end
    always @(posedge sda) if(reset_n && local_n[0] && scl && transaction) begin
        check(rises==10,"STOP follows eight data clocks, ACK and STOP setup");
        check(cycle-last_rise>=minimum,"STOP setup interval");
        transaction=0;stopped++;last_stop=cycle;
    end
    always @(negedge local_n[0] or negedge reset_n) begin
        transaction=0;target_sda=0;target_scl=0;stretch_left=0;
    end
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
        begin send(id,0,0,0);for(integer i=0;i<WORDS;i++)send(id,1,i,vectors[id*RECORD+4+i]);send(id,2,0,0);end
    endtask
    task supply(input integer count);
        begin supply_target=sent[0]+count;stream[0]=1;while(sent[0]<supply_target)tick;end
    endtask
    task drain;
        begin
            while(tx_count[2:0]!=0 || pc[5:0]!=4 || transaction || received<acknowledged)tick;
            check(scl && sda && consumed==sent[0] && received==acknowledged,"all completed probes accounted at idle");
        end
    endtask
    initial begin
        sent[0]=0;sent[1]=0;
        if(!$value$plusargs("vectors=%s",vector_path))$fatal(1,"missing vectors");$readmemh(vector_path,vectors);
        tick;reset_n=1;target_scl=1;stuck=1;
        load_image(0);load_image(1);commit=3;#1;check(ca==3,"bootstrap probe and UART");tick;commit=0;
        repeat(12)tick;stream[1]=1;repeat(200)tick;
        check(valid==3 && pc[5:0]==1 && started==0 && decoded>0,"busy initial bus prevents START while peer runs");
        target_sda=1;tick;stuck=0;target_scl=0;repeat(100)tick;
        check(pc[5:0]==2 && started==0 && !sda,"busy initial SDA prevents START until bus-free qualification");
        target_sda=0;drain;
        load_image(2);stuck=1;supply(1);
        while(pc[5:0]!=13 || !target_scl || oes[1])tick;
        captured=0;peer_before=decoded;commit=1;#1;check(ca[0] && !capture[0],"stretched probe cannot capture an update");tick;commit=0;
        repeat(200)tick;
        check(pc[5:0]==13 && !captured && !error[0] && !scl && decoded>peer_before,"stretch waits for actual SCL high before retirement");
        stuck=0;while(!captured)tick;minimum=39;while(!valid[0])tick;drain;
        check(bank[0]==0 && stopped==1,"replacement follows STOP and bus free");
        stop_before=stopped;supply(112);drain;check(stopped==stop_before+112,"all ordinary addresses at H=13");
        load_image(0);host_pop=0;supply(5);
        while(pc[5:0]!=24 || acknowledged-received<5)tick;
        check(transaction && !scl && !active[0],"RX-full response stalls before STOP");
        captured=0;peer_before=decoded;commit=1;#1;check(ca[0] && !capture[0],"RX backpressure prevents capture before STOP");tick;commit=0;
        repeat(200)tick;check(!captured && pc[5:0]==24 && decoded>peer_before,"blocked ACK response preserves unsafe transaction");
        host_pop=1;while(!captured)tick;minimum=24;while(!valid[0])tick;drain;
        stop_before=stopped;supply(112);drain;check(stopped==stop_before+112,"all ordinary addresses at H=8");
        load_image(2);stuck=1;supply(1);
        while(pc[5:0]!=13 || !target_scl || oes[1])tick;
        held_pads=pads;held_oes=oes;timeout_value[15:0]=32;commit=1;#1;check(ca[0] && !capture[0],"stuck clock enters unsafe drain");tick;commit=0;
        for(deadline=1;deadline<=32;deadline++) begin
            #1;check(!retire[0] && expired[0]==(deadline==32),"stretch timeout counts system clocks without retirements");tick;
        end
        check(error[0] && pads[3:0]==held_pads[3:0] && oes[3:0]==held_oes[3:0],"timeout holds local pin data and enables");
        peer_before=decoded;repeat(200)tick;check(error[0] && decoded>peer_before,"stuck-bus ERROR leaves peer running");
        local_n[0]=0;tick;stuck=0;local_n[0]=1;
        check(oes[3:0]==0,"local reset releases all local outputs");
        load_image(0);commit=1;#1;check(ca[0],"reload after local reset");tick;commit=0;repeat(12)tick;
        supply(8);drain;check(started==stopped+1,"only timed-out probe was abandoned");
        // ACK receipt is not transaction completion: the target can hold SCL
        // low during STOP setup after the host already received its response.
        load_image(2);ack_before=acknowledged;supply(1);
        while(acknowledged==ack_before)tick;
        stuck=1;while(pc[5:0]!=29 || oes[1])tick;
        check(received==acknowledged && transaction && !scl,"response can precede a stuck STOP");
        commit=1;#1;check(ca[0] && !capture[0],"delivered ACK cannot make an unfinished STOP safe");tick;commit=0;
        for(deadline=1;deadline<=32;deadline++) begin
            #1;check(!retire[0] && expired[0]==(deadline==32),"STOP timeout counts system clocks after response delivery");tick;
        end
        check(error[0] && transaction,"STOP failure remains an incomplete transaction");
        local_n[0]=0;tick;stuck=0;local_n[0]=1;
        load_image(0);commit=1;#1;check(ca[0],"reload after failed STOP");tick;commit=0;repeat(12)tick;
        supply(4);drain;
        check(started==stopped+2 && received==stopped+1,"two aborted probes, one with an already-delivered response");
        stream[1]=0;while(decoded<sent[1] || peer_decoding)tick;
        check(stretch_cycles>1000,"clock stretching exercised beyond controller low time");
        $display("PASS i2c_probe USE_LATCHES=%0d checks=%0d probes=%0d responses=%0d peer_uart=%0d stretch_cycles=%0d",USE_LATCHES,checks,stopped,received,decoded,stretch_cycles);
        $finish;
    end
endmodule
