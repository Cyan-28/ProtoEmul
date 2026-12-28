`timescale 1ns/1ps
module tb_programmable_spi;
    parameter integer DEPTH=16,USE_LATCHES=0;
    localparam integer WORDS=DEPTH+4,IW=$clog2(WORDS+1),RECORD=WORDS+4;
    reg clk=0,reset_n=0,command=0,channel=0,target=1;
    reg [1:0] local_n=3,ce=3,op=0,commit=0,stream=0;
    reg host_pop=1;
    reg [IW-1:0] index=0;
    reg [15:0] data=0,tag=0,crc=0;
    reg [31:0] timeout_value={16'd2000,16'd2000};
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
    integer spi_consumed=0,frames=0,received=0,decoded=0;
    reg [7:0] expected_tx[0:1][0:4095],expected_rx[0:4095];
    reg [15:0] vectors[0:3*RECORD-1];
    wire [15:0] host_data={8'h96 ^ sent[1][7:0],8'h5a ^ sent[0][7:0]};
    integer checks=0,cycle=0,half_period=4,peer_before,frames_before,deadline;
    integer rises=0,falls=0,last_edge=0,select_cycle=0;
    reg transaction=0,captured=0,peer_decoding=0;
    reg [7:0] observed,reply,expected_byte;
    reg [5:0] saved_pc;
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
        begin checks++;if(!ok) $fatal(1,"programmable_spi D=%0d L=%0d cycle=%0d: %s",DEPTH,USE_LATCHES,cycle,message);end
    endtask
    task tick;
        reg [1:0] pushed;
        reg popped;
        reg [15:0] pushed_data;
        reg [7:0] popped_data;
        begin
            #2;cycle++;check(cycle<200000,"test watchdog");
            pushed=host_accept;pushed_data=host_data;popped=rx_accept[0];popped_data=rx_data[7:0];
            if(reset_n) begin
                check(!seq_fault,"programs never trap");check(!oes[2],"MISO remains an input");
                if(capture[0]) begin check(cs && !active[0] && !retire[0],"SAFE capture follows CS release and vetoes retirement");captured=1;end
            end
            clk=1;#2;
            for(integer g=0;g<2;g++) if(pushed[g]) begin
                check(sent[g]<4096,"TX oracle capacity");expected_tx[g][sent[g]]=pushed_data[g*8 +: 8];sent[g]++;
            end
            if(popped) begin
                check(received<frames,"RX only after completed wire transaction");
                check(popped_data===expected_rx[received],$sformatf("MISO byte expected=%h actual=%h",expected_rx[received],popped_data));received++;
            end
            clk=0;#1;
        end
    endtask
    // Independent mode-0 peripheral: source reply solely from transaction number,
    // sample MOSI on wire rising edges, update MISO on wire falling edges.
    always @(negedge cs) if(reset_n && local_n[0]) begin
        check(!transaction && !sck,"CS asserts with idle-low clock");
        check(spi_consumed<sent[0],"SPI byte has acknowledged host input");
        expected_byte=expected_tx[0][spi_consumed];spi_consumed++;
        reply=(frames*37)^8'hc3;observed=0;rises=0;falls=0;select_cycle=cycle;last_edge=cycle;transaction=1;
        inputs[2]=reply[7];
    end
    always @(posedge sck) if(reset_n && local_n[0]) begin
        check(transaction && !cs && rises==falls && rises<8,"valid SPI sample edge");
        if(rises==0) check(cycle-select_cycle>=half_period,"first bit CS setup");
        else check(cycle-last_edge==half_period,"SPI low half-period");
        observed={observed[6:0],mosi};rises++;last_edge=cycle;
    end
    always @(negedge sck) if(reset_n && local_n[0]) begin
        check(transaction && !cs && rises==falls+1,"valid SPI trailing edge");
        check(cycle-last_edge==half_period,"SPI high half-period");falls++;last_edge=cycle;
        if(falls<8) inputs[2]=reply[7-falls];
    end
    always @(posedge cs) if(transaction) begin
        if(reset_n && local_n[0]) begin
            check(!sck && rises==8 && falls==8,"CS releases only after complete eight-bit transfer");
            check(cycle>last_edge,"CS holds after final clock edge");
            check(observed===expected_byte,$sformatf("MOSI byte expected=%h actual=%h",expected_byte,observed));
            expected_rx[frames]=reply;frames++;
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
    task drain;
        begin
            stream=0;while(tx_count!=0 || pc[5:0]!=2 || pc[11:6]!=2 || peer_decoding || received<frames) tick;
            check(cs && received==frames && spi_consumed==sent[0] && decoded==sent[1],"all acknowledged input and wire responses accounted");
        end
    endtask
    initial begin
        sent[0]=0;sent[1]=0;
        if(!$value$plusargs("vectors=%s",vector_path)) $fatal(1,"missing vectors");$readmemh(vector_path,vectors);
        tick;reset_n=1;load_image(0);load_image(1);commit=3;#1;check(ca==3,"bootstrap SPI and UART");tick;commit=0;
        repeat(12) tick;check(valid==3 && cs && !sck,"SPI idle after initialization");
        stream=3;while(frames<256) tick;drain;
        // RX FIFO full: master finishes CS, then blocks delivery between frames.
        stream=3;host_pop=0;while(pc[5:0]!=8 || frames-received<5) tick;
        peer_before=decoded;frames_before=frames;repeat(200) tick;
        check(cs && !active[0] && pc[5:0]==8 && frames==frames_before && decoded>peer_before,"full RX queue blocks between SPI transactions");
        host_pop=1;drain;
        // Replace half-period while a byte is on the wire.
        stream=3;load_image(2);while(!active[0]) tick;
        captured=0;peer_before=decoded;frames_before=frames;commit=1;#1;check(ca[0] && !capture[0],"SPI update drains active transfer");tick;commit=0;
        while(!captured) tick;half_period=7;while(!valid[0]) tick;
        while(frames<frames_before+260) tick;
        check(bank[0]==0 && decoded>peer_before,"new SPI timing and uninterrupted UART peer");drain;
        // Hardware clocks finish while PC is disabled; CS remains asserted until
        // software resumes. This is deliberately unsafe for image replacement.
        stream=3;load_image(0);while(!active[0]) tick;ce[0]=0;saved_pc=pc[5:0];
        while(active[0]) tick;repeat(20) tick;
        check(!sck && !cs && pc[5:0]==saved_pc && rises==8 && falls==8,"paired transfer finishes autonomously with CS still selected");
        stream[0]=0;timeout_value[15:0]=32;commit=1;#1;check(ca[0] && !capture[0],"disabled SPI program enters unsafe drain");tick;commit=0;
        for(deadline=1;deadline<=32;deadline++) begin
            #1;check(!retire[0] && expired[0]==(deadline==32),"SPI watchdog uses exact system clocks");tick;
        end
        check(error[0] && !cs && !sck,"timeout holds CS and clock state");peer_before=decoded;repeat(200) tick;
        check(error[0] && decoded>peer_before,"local timeout leaves UART peer running");
        local_n[0]=0;tick;spi_consumed=sent[0];local_n[0]=1;ce[0]=1;half_period=4;
        load_image(0);commit=1;#1;check(ca[0],"local reset fresh SPI image");tick;commit=0;repeat(12) tick;
        frames_before=frames;stream[0]=1;while(frames<frames_before+20) tick;drain;
        $display("PASS programmable_spi DEPTH=%0d USE_LATCHES=%0d checks=%0d full_duplex=%0d peer_uart=%0d",DEPTH,USE_LATCHES,checks,received,decoded);
        $finish;
    end
endmodule
