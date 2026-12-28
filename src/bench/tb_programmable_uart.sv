`timescale 1ns/1ps
module tb_programmable_uart;
    parameter integer DEPTH=16, USE_LATCHES=0;
    localparam integer WORDS=DEPTH+4,IW=$clog2(WORDS+1),RECORD=WORDS+4;
    reg clk=0,reset_n=0,command=0,channel=0,target=1;
    reg [1:0] local_n=3,ce=3,op=0,commit=0,stream=0;
    reg [IW-1:0] index=0;
    reg [15:0] data=0,tag=0,crc=0;
    reg [31:0] timeout_value={16'd32,16'd32};
    wire accept,reject,retry;
    wire [1:0] host_accept,bank,ready,valid,error,seq_fault,ca,cr,capture,expired,init,retire,event_accept,active;
    wire [7:0] pads,oes;
    wire [11:0] pc;
    wire [5:0] tx_count;
    wire [1:0] tx={oes[4]?pads[4]:1'b1,oes[0]?pads[0]:1'b1};
    reg [7:0] expected[0:1][0:4095];
    integer sent[0:1],received[0:1],frames[0:1],baud[0:1],stops[0:1];
    reg [1:0] decoding=0;
    wire [15:0] host_data={8'h96 ^ sent[1][7:0],8'h53 ^ sent[0][7:0]};
    reg [15:0] vectors[0:4*RECORD-1];
    integer checks=0,cycle=0,before_peer,before_main,deadline;
    reg [5:0] saved_pc;
    reg [1:0] captures_seen=0;
    string vector_path;
    pe_programmable_proto #(.DEPTH(DEPTH),.USE_LATCHES(USE_LATCHES)) dut (.commit_keep_i(1'b0), 
        .clk_i(clk),.reset_n_i(reset_n),.channel_reset_n_i(local_n),.execution_enable_i(ce),
        .command_i(command),.command_channel_i(channel),.command_bank_i(target),.operation_i(op),
        .index_i(index),.data_i(data),.tag_i(tag),.crc_i(crc),.load_accept_o(accept),.load_reject_o(reject),.load_retry_o(retry),
        .commit_i(commit),.timeout_i(timeout_value),.flush_i(4'b0),.host_tx_push_i(stream),.host_rx_pop_i(2'b0),
        .host_tx_data_i(host_data),.host_tx_accept_o(host_accept),.host_tx_retry_o(),.host_rx_accept_o(),.host_rx_retry_o(),.host_rx_data_o(),
        .asynchronous_pins_i(8'hff),.pin_data_o(pads),.pin_oe_o(oes),.bank_o(bank),.ready_o(ready),.valid_o(valid),.error_o(error),
        .seq_fault_o(seq_fault),.commit_accept_o(ca),.commit_reject_o(cr),.capture_o(capture),.timeout_o(expired),
        .initialize_o(init),.retire_o(retire),.pc_o(pc),.event_o(event_accept),.runtime_active_o(active),.tx_count_o(tx_count)
    );
    task check(input bit ok,input string message);
        begin checks++; if(!ok) $fatal(1,"programmable_uart D=%0d L=%0d cycle=%0d: %s",DEPTH,USE_LATCHES,cycle,message); end
    endtask
    task tick;
        reg [1:0] accepted_push;
        reg [15:0] accepted_data;
        begin
            #2; cycle++; check(cycle<200000,"test watchdog");
            accepted_push=host_accept;accepted_data=host_data;
            if(reset_n) begin
                check(!seq_fault,"assembled UART never traps");
                for(integer g=0;g<2;g++) begin
                    if(capture[g]) begin
                        check(!decoding[g] && tx[g],"SAFE capture only after complete stop bit");
                        check(!retire[g],"capture vetoes old PC advancement"); captures_seen[g]=1;
                    end
                end
            end
            clk=1; #2;
            for(integer g=0;g<2;g++) if(accepted_push[g]) begin
                check(sent[g]<4096,"oracle capacity");expected[g][sent[g]]=accepted_data[g*8 +: 8];sent[g]++;
            end
            clk=0; #1;
        end
    endtask
    task automatic decode(input integer ch);
        integer b,s,p;
        reg [7:0] value,oracle;
        begin
            if(reset_n && local_n[ch]) begin
                check(!decoding[ch],"decoder reentry"); decoding[ch]=1; p=baud[ch];
                check(received[ch]<sent[ch],"frame has acknowledged host byte"); oracle=expected[ch][received[ch]];
                repeat(p/2) @(posedge clk); #1; check(!tx[ch],"start midpoint");
                for(b=0;b<8;b++) begin repeat(p) @(posedge clk); #1; value[b]=tx[ch]; end
                for(s=0;s<stops[ch];s++) begin repeat(p) @(posedge clk); #1; check(tx[ch],"stop midpoint"); end
                repeat(p-p/2) @(posedge clk); #1;
                check(value===oracle,"independent UART payload decode"); received[ch]++; frames[ch]++; decoding[ch]=0;
            end
        end
    endtask
    initial forever begin @(negedge tx[0]); decode(0); end
    initial forever begin @(negedge tx[1]); decode(1); end
    task send(input integer id,input [1:0] operation,input integer address,input [15:0] value);
        begin
            channel=vectors[id*RECORD][0]; target=vectors[id*RECORD+1][0];
            tag=vectors[id*RECORD+2]; crc=vectors[id*RECORD+3]; op=operation; index=address; data=value; command=1;
            #1; check(accept && !reject && !retry,"loaded program command accepted"); tick; command=0;tick;
        end
    endtask
    task load_image(input integer id);
        begin
            send(id,0,0,0);
            for(integer i=0;i<WORDS;i++) send(id,1,i,vectors[id*RECORD+4+i]);
            send(id,2,0,0); check(ready[vectors[id*RECORD][0]],"assembled image ready");
        end
    endtask
    task drain_queues;
        begin
            stream=0;
            while(tx_count!=0 || pc[5:0]!=2 || pc[11:6]!=2 || decoding!=0) tick;
            check(sent[0]==received[0] && sent[1]==received[1],"all accepted bytes decoded");
        end
    endtask
    initial begin
        sent[0]=0;sent[1]=0;received[0]=0;received[1]=0;frames[0]=0;frames[1]=0;
        baud[0]=8;baud[1]=11;stops[0]=1;stops[1]=1;
        if(!$value$plusargs("vectors=%s",vector_path)) $fatal(1,"missing vectors");
        $readmemh(vector_path,vectors);
        tick; reset_n=1; load_image(0); load_image(1);
        commit=3; #1; check(ca==3,"bootstrap both actual sequencers"); tick; commit=0;
        repeat(12) tick; check(valid==3 && pc[5:0]==2 && pc[11:6]==2,"programs reach blocking POP");
        stream=3; while(frames[0]<256 || frames[1]<256) tick; drain_queues;
        // Change channel 0's bit period AND executable stop-bit instruction.
        stream=3; load_image(2); while(!decoding[0] || pc[5:0]!=6) tick;
        before_peer=frames[1];before_main=frames[0];captures_seen=0;
        timeout_value[15:0]=1000; commit=1; #1;
        check(ca[0] && !capture[0],"mid-frame commit drains instead of cutting frame"); tick;commit=0;
        while(!captures_seen[0]) tick;
        baud[0]=13;stops[0]=2;
        while(!valid[0]) tick;
        check(bank[0]==0,"replacement bank selected");
        while(frames[0]<before_main+20) tick;
        check(frames[1]>before_peer,"peer UART continues during programmed replacement"); drain_queues;
        // Freeze PC mid-frame: hardware completes the launched transfer. A later
        // commit must timeout in system clocks because SAFE cannot retire.
        stream=3;load_image(0);while(!decoding[0] || pc[5:0]!=6) tick;
        ce[0]=0;saved_pc=pc[5:0];before_peer=frames[1];
        while(decoding[0]) tick;
        repeat(20) tick; check(!active[0] && pc[5:0]==saved_pc,"autonomous frame completes while sequencer disabled");
        stream[0]=0; timeout_value[15:0]=32;commit=1;#1;check(ca[0] && !capture[0],"unsafe stalled sequencer enters drain");
        tick;commit=0;
        for(deadline=1;deadline<=32;deadline++) begin
            #1;check(!retire[0] && pc[5:0]==saved_pc,"no disabled retirements");
            check(expired[0]==(deadline==32),"watchdog counts exact system clocks");tick;
        end
        check(error[0] && tx[0],"timeout holds final stop level");
        repeat(200) tick;check(error[0] && frames[1]>before_peer,"sticky local error leaves peer running");
        // Local reset abandons queued local bytes, then a fresh program boots.
        local_n[0]=0;tick;received[0]=sent[0];local_n[0]=1;baud[0]=8;stops[0]=1;
        load_image(0);commit=1;#1;check(ca[0],"reset requires fresh image");tick;commit=0;ce[0]=1;
        repeat(12) tick;check(valid[0] && !error[0],"programmed channel recovers");
        before_main=frames[0];stream[0]=1;while(frames[0]<before_main+20) tick;drain_queues;
        $display("PASS programmable_uart DEPTH=%0d USE_LATCHES=%0d checks=%0d decoded=%0d/%0d",DEPTH,USE_LATCHES,checks,frames[0],frames[1]);
        $finish;
    end
endmodule
