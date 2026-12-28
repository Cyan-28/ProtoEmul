`timescale 1ns/1ps
module tb_programmable_rx;
    parameter integer DEPTH=16, USE_LATCHES=0, STREAM=0;
    localparam integer WORDS=DEPTH+4,IW=$clog2(WORDS+1),RECORD=WORDS+4;
    reg clk=0,reset_n=0,command=0,channel=0,target=1;
    reg [1:0] local_n=3,ce=3,op=0,commit=0;
    reg [IW-1:0] index=0;
    reg [15:0] data=0,tag=0,crc=0;
    wire accept,reject,retry;
    wire [1:0] host_accept,rx_accept,bank,ready,valid,error,seq_fault,ca,cr,capture,expired,init,retire,events,active;
    wire [7:0] pads,oes;
    wire [11:0] pc;
    wire [5:0] tx_count;
    wire [15:0] rx_data;
    wire [1:0] drops,overflow;
    reg [7:0] inputs=8'hff;
    reg peer_stream=0,host_pop=1;
    wire peer_tx=oes[4]?pads[4]:1'b1;
    integer sent=0,decoded=0,received=0,expected_count=0;
    reg [7:0] expected[0:1023];
    reg [7:0] peer_expected[0:8191];
    reg [15:0] vectors[0:3*RECORD-1];
    integer checks=0,cycle=0,baud=32,peer_before,rx_before,samples=0;
    integer first_sample,last_sample,launch_cycle;
    integer burst_length=1,drop_count=0,drops_before;
    reg launched=0,captured=0;
    reg go=0,finished=0;
    reg [7:0] frame_byte;
    integer frame_mode=0; // 0 good, 1 short false start, 2 bad stop
    string vector_path;
    pe_programmable_proto #(.DEPTH(DEPTH),.USE_LATCHES(USE_LATCHES)) dut (.commit_keep_i(1'b0), 
        .clk_i(clk),.reset_n_i(reset_n),.channel_reset_n_i(local_n),.execution_enable_i(ce),
        .command_i(command),.command_channel_i(channel),.command_bank_i(target),.operation_i(op),
        .index_i(index),.data_i(data),.tag_i(tag),.crc_i(crc),.load_accept_o(accept),.load_reject_o(reject),.load_retry_o(retry),
        .commit_i(commit),.timeout_i({16'd2000,16'd2000}),.flush_i(4'b0),
        .host_tx_push_i({peer_stream,1'b0}),.host_rx_pop_i({1'b0,host_pop}),
        .host_tx_data_i({(8'h96 ^ sent[7:0]),8'b0}),.host_tx_accept_o(host_accept),.host_tx_retry_o(),
        .host_rx_accept_o(rx_accept),.host_rx_retry_o(),.host_rx_data_o(rx_data),
        .asynchronous_pins_i(inputs),.pin_data_o(pads),.pin_oe_o(oes),.bank_o(bank),.ready_o(ready),.valid_o(valid),.error_o(error),
        .seq_fault_o(seq_fault),.commit_accept_o(ca),.commit_reject_o(cr),.capture_o(capture),.timeout_o(expired),
        .initialize_o(init),.retire_o(retire),.pc_o(pc),.event_o(events),.runtime_active_o(active),.tx_count_o(tx_count),
        .rx_drop_o(drops),.rx_overflow_o(overflow)
    );
    task check(input bit ok,input string message);
        begin checks++;if(!ok) $fatal(1,"programmable_rx D=%0d L=%0d cycle=%0d: %s",DEPTH,USE_LATCHES,cycle,message);end
    endtask
    task tick;
        reg pushed,popped;
        reg [7:0] popped_byte;
        begin
            #2;cycle++;check(cycle<400000,"test watchdog");
            pushed=host_accept[1];popped=rx_accept[0];popped_byte=rx_data[7:0];
            if(drops[0]) drop_count++;
            if(reset_n) begin
                check(!seq_fault && !error,"programs neither trap nor enter ERROR");
                check(oes[3:0]==0,"receive-only events never drive RX pins");
                if(capture[0]) begin check(!retire[0] && !active[0],"capture vetoes retirement at quiescence");captured=1;end
                if(!active[0]) begin
                    if(launched && local_n[0] && valid[0]) check(samples==10,"ten samples per completed RX transfer");
                    launched=0;
                end
                if(active[0] && !launched) begin launched=1;launch_cycle=cycle-1;samples=0;end
                if(events[0]) begin
                    if(samples==0) begin first_sample=cycle;check(cycle-launch_cycle==baud/2,"RX initial delay");end
                    else check(cycle-last_sample==baud,"RX sample period");
                    samples++;last_sample=cycle;
                end
            end
            clk=1;#2;
            if(pushed) begin check(sent<8192,"peer oracle capacity");peer_expected[sent]=8'h96 ^ sent[7:0];sent++;end
            if(popped) begin
                check(received<expected_count,"no extra RX byte from invalid framing");
                check(popped_byte===expected[received],$sformatf("RX data expected=%h actual=%h",expected[received],popped_byte));
                received++;
            end
            clk=0;#1;
        end
    endtask
    initial forever begin
        @(negedge peer_tx);
        if(reset_n && local_n[1]) begin : decode_peer
            reg [7:0] value,oracle;
            check(decoded<sent,"peer start has acknowledged byte");oracle=peer_expected[decoded];
            repeat(5) @(posedge clk);#1;check(!peer_tx,"peer start midpoint");
            for(integer i=0;i<8;i++) begin repeat(11) @(posedge clk);#1;value[i]=peer_tx;end
            repeat(11) @(posedge clk);#1;check(peer_tx,"peer stop midpoint");
            repeat(6) @(posedge clk);#1;check(value===oracle,"peer wire payload");decoded++;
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
        begin
            send(id,0,0,0);for(integer i=0;i<WORDS;i++) send(id,1,i,vectors[id*RECORD+4+i]);
            send(id,2,0,0);check(ready[vectors[id*RECORD][0]],"image ready");
        end
    endtask
    // The wire stimulus derives bits only from the requested byte and period.
    // It never reads the accumulator or SHIFT to determine expected data.
    initial forever begin
        wait(go);
        @(negedge clk);
        for(integer f=0;f<burst_length;f++) begin
        #0.5;inputs[0]=0;
        if(frame_mode==1) begin
            repeat(baud/4) @(negedge clk);#0.5;inputs[0]=1;
            repeat(10*baud-baud/4) @(negedge clk);
        end else begin
            repeat(baud) @(negedge clk);
            for(integer i=0;i<8;i++) begin #0.5;inputs[0]=frame_byte[i] ^ ((f>>i)&1);repeat(baud) @(negedge clk);end
            #0.5;inputs[0]=(frame_mode!=2);repeat(baud) @(negedge clk);
        end
        end
        #0.5;inputs[0]=1;
        finished=1;wait(!go);finished=0;
    end
    task start_frame(input [7:0] value,input integer mode);
        begin
            frame_byte=value;frame_mode=mode;burst_length=1;
            if(mode==0) begin expected[expected_count]=value;expected_count++;end
            go=1;
        end
    endtask
    task finish_frame;
        begin while(!finished) tick;go=0;tick;end
    endtask
    task idle_gap;
        begin inputs[0]=1;repeat(11*baud) tick;end
    endtask
    task frame(input [7:0] value,input integer mode);
        begin start_frame(value,mode);finish_frame;idle_gap;end
    endtask
    task start_burst(input [7:0] value,input integer count,input integer keep);
        begin
            frame_byte=value;frame_mode=0;burst_length=count;
            for(integer i=0;i<keep;i++) begin expected[expected_count]=value ^ i[7:0];expected_count++;end
            go=1;
        end
    endtask
    task stream_tests;
        begin
            start_burst(0,256,256);finish_frame;repeat(20) tick;
            check(received==256 && drop_count==0 && !overflow,"back-to-back stream receives every byte without overflow");
            // Four FIFO residents and four discarded complete bytes. Expected
            // acceptance is fixed by the host schedule, not by DUT drop signals.
            host_pop=0;drops_before=drop_count;start_burst(8'ha0,8,4);finish_frame;repeat(20) tick;
            check(drop_count==drops_before+4 && overflow[0] && !overflow[1],"full FIFO drops exactly four complete bytes locally");
            check(pc[5:0]==3 && !active[0],"overflow does not block next start");
            host_pop=1;repeat(10) tick;check(received==expected_count,"overflow preserves resident byte order");
            start_burst(8'h51,8,8);finish_frame;repeat(20) tick;
            check(received==expected_count && drop_count==drops_before+4 && overflow[0],"stream resumes immediately and sticky overflow remains");
            // Same-edge full FIFO pop/push must accept the new byte, not drop it.
            host_pop=0;start_burst(8'hb0,4,4);finish_frame;
            start_burst(8'h66,1,1);while(pc[5:0]!=10) tick;
            host_pop=1;#1;check(rx_accept[0] && !drops[0],"same-edge host pop provides FIFO space");
            tick;finish_frame;repeat(20) tick;
            check(received==expected_count && drop_count==drops_before+4,"same-edge delivery counted exactly once");
            // A disabled TRYPUSH is not a failed delivery attempt.
            host_pop=0;start_burst(8'hc0,4,4);finish_frame;
            start_burst(8'h77,1,0);while(pc[5:0]!=10) tick;
            ce[0]=0;repeat(8) tick;
            check(drop_count==drops_before+4 && pc[5:0]==10,"disabled TRYPUSH reports no drop");
            ce[0]=1;finish_frame;repeat(20) tick;
            check(drop_count==drops_before+5,"resumed TRYPUSH reports one drop");
            host_pop=1;repeat(10) tick;check(received==expected_count,"disabled attempt preserves queue contents");
            // Framing failure discards the frame and requires idle recovery.
            rx_before=received;frame(8'ha5,1);frame(8'h5a,2);
            check(received==rx_before && drop_count==drops_before+5,"malformed frames are not FIFO overflows");
            inputs[0]=0;repeat(20*baud) tick;
            check(received==rx_before && pc[5:0]==1,"break holds receiver in qualification");idle_gap;
            start_burst(8'h19,16,16);finish_frame;repeat(20) tick;check(received==expected_count,"idle gap recovers after break");
            // Replace image during a frame. Sender is quiesced after that frame;
            // activation then demands a new idle qualification interval.
            load_image(2);start_frame(8'h35,0);while(!active[0]) tick;
            captured=0;peer_before=decoded;commit=1;#1;check(ca[0] && !capture[0],"stream commit drains active frame");tick;commit=0;
            finish_frame;while(!captured) tick;while(!valid[0]) tick;
            check(received==expected_count && !overflow[0],"activation preserves byte and clears image overflow status");
            baud=37;idle_gap;check(bank[0]==0 && decoded>peer_before,"stream replacement leaves peer running");
            start_burst(8'h5a,256,256);finish_frame;repeat(20) tick;
            check(received==expected_count && !overflow[0],"odd-period back-to-back stream");
            // Independent local reset while sampling, then clean requalification.
            start_frame(8'h42,0);while(!active[0]) tick;local_n[0]=0;tick;expected_count--;
            finish_frame;local_n[0]=1;baud=32;load_image(0);commit=1;#1;check(ca[0],"stream reset reload");tick;commit=0;
            idle_gap;start_burst(8'h81,16,16);finish_frame;repeat(20) tick;
            check(received==expected_count && !overflow[0],"stream reset recovery");
        end
    endtask
    initial begin
        if(!$value$plusargs("vectors=%s",vector_path)) $fatal(1,"missing vectors");
        $readmemh(vector_path,vectors);
        tick;reset_n=1;load_image(0);load_image(1);
        commit=3;#1;check(ca==3,"bootstrap both programs");tick;commit=0;peer_stream=1;
        inputs[0]=0;repeat(2*baud) tick;
        inputs[0]=1;repeat(5*baud) tick;check(pc[5:0]==1,"short idle cannot qualify");
        inputs[0]=0;repeat(4) tick;
        inputs[0]=1;repeat(5*baud) tick;check(pc[5:0]==1,"interrupted idle qualification restarts");
        idle_gap;
        check(valid==3 && pc[5:0]==3,"RX waits for start after idle qualification");
        if(STREAM) stream_tests;
        else begin
        for(integer value=0;value<256;value++) frame(value,0);
        check(received==256,"all 256 byte values received");
        rx_before=received;frame(8'ha5,1);frame(8'h5a,2);
        check(received==rx_before,"false start and bad stop discarded");frame(8'hc3,0);
        // CE freezes software, while the accepted RX transfer still completes.
        start_frame(8'h69,0);while(!active[0]) tick;ce[0]=0;finish_frame;
        check(!active[0],"RX hardware completes with sequencer disabled");
        repeat(30) tick;check(received==expected_count-1,"disabled sequencer cannot enqueue");
        ce[0]=1;idle_gap;check(received==expected_count,"captured byte delivered after resume");
        // Four resident bytes plus one blocked PUSH; no byte is overwritten.
        host_pop=0;for(integer value=0;value<5;value++) frame(8'hd0+value,0);
        check(pc[5:0]==10,"full queue blocks PUSH");peer_before=decoded;
        repeat(200) tick;check(pc[5:0]==10 && decoded>peer_before,"blocked RX leaves peer running");
        host_pop=1;idle_gap;check(received==expected_count,"blocked byte delivered once after host makes room");
        // Live baud replacement starts during an old frame, preserves its byte,
        // and captures only after the old program reaches SAFE.
        load_image(2);start_frame(8'h35,0);while(!active[0]) tick;
        captured=0;peer_before=decoded;commit=1;#1;check(ca[0] && !capture[0],"RX commit drains active frame");tick;commit=0;
        finish_frame;while(!captured) tick;
        check(received==expected_count,"old frame delivered before promotion");
        baud=37;while(!valid[0]) tick;idle_gap;
        check(bank[0]==0 && decoded>peer_before,"baud replacement preserves peer progress");
        for(integer value=0;value<256;value++) frame(value ^ 8'h5a,0);
        check(received==expected_count,"all odd-period frames received");
        // Reset while sampling discards only the local in-flight byte.
        start_frame(8'h42,0);while(!active[0]) tick;local_n[0]=0;tick;expected_count--;
        finish_frame;local_n[0]=1;baud=32;load_image(0);commit=1;#1;check(ca[0],"local reset reload");tick;commit=0;
        idle_gap;frame(8'h81,0);check(received==expected_count,"local reset reacquires cleanly");
        end
        peer_stream=0;while(decoded<sent) tick;
        $display("PASS programmable_rx DEPTH=%0d USE_LATCHES=%0d STREAM=%0d checks=%0d received=%0d peer=%0d drops=%0d",DEPTH,USE_LATCHES,STREAM,checks,received,decoded,drop_count);
        $finish;
    end
endmodule
