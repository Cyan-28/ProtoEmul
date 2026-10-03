`timescale 1ns/1ps
// Host-produced vectors through the actual channel/store/activation/runtime.
// Program words remain opaque; a test driver supplies instruction actions.
module tb_host_activation;
    parameter integer DEPTH=16, USE_LATCHES=0;
    localparam integer WORDS=DEPTH+4, IW=$clog2(WORDS+1), RECORD=WORDS+4;
    reg clk=0, reset_n=0, command=0, channel=0, target=1;
    reg [1:0] local_n=3,op=0,commit=0,safe=0,launch=0,auto_run=0;
    reg [1:0] host_push=0,rx_push=0,host_pop=0;
    reg [IW-1:0] index=0;
    reg [15:0] data=0,tag=0,expected_crc=0;
    reg [4:0] fetch_addr[0:1];
    wire load_accept,load_reject,load_retry;
    wire [1:0] ready,bank,ca,cr,valid,error,capture,init,started,event_accept,done,active,input_ready;
    wire [3:0] bank_valid;
    wire [63:0] configs[0:1];
    wire [31:0] startup;
    wire [7:0] pads,oes;
    wire [15:0] fetch[0:1],host_rx_data;
    wire [5:0] tx_count,rx_count;
    wire [1:0] host_rx_accept;
    wire [63:0] shift_rx;
    reg [15:0] vectors[0:8*RECORD-1];
    integer resident[0:1],left[0:1],due[0:1],events[0:1],frames[0:1];
    reg [31:0] model_tx[0:1],model_rx[0:1];
    reg [1:0] snapshot,bits_expected;
    integer checks=0,cycle=0,i,j,k,before_peer;
    string vector_path;
    pe_system_fixture #(.DEPTH(DEPTH),.CONFIG_WORDS(4),.USE_LATCHES(USE_LATCHES),.INPUT_SYNC(1)) dut (
        .clk_i(clk),.reset_n_i(reset_n),.channel_reset_n_i(local_n),
        .command_i(command),.command_channel_i(channel),.operation_i(op),.command_bank_i(target),.index_i(index),
        .data_i(data),.tag_i(tag),.crc_i(expected_crc),.load_accept_o(load_accept),.load_reject_o(load_reject),.load_retry_o(load_retry),
        .commit_i(commit),.timeout_i(16'h6464),.flush_i(4'b0),.execution_enable_i(2'b11),.safe_i(safe),.launch_i(launch),
        .from_fifo_i(2'b0),.tx_pop_i(2'b0),.rx_push_i(rx_push),.pin_write_i(2'b0),.fault_i(2'b0),
        .launch_data_i(64'h89abcdef13579bdf),.width_i(4'hf),.lsb_first_i(2'b0),.count_i(12'b0),
        .first_delay_i(16'b0),.period_i(16'b0),.rx_push_data_i(16'h6251),
        .host_tx_push_i(host_push),.host_tx_data_i(16'h3ca5),.host_rx_pop_i(host_pop),
        .pin_data_i(8'b0),.pin_oe_i(8'b0),.serial_i(2'b0),.synchronized_levels_i(8'b0),
        .asynchronous_levels_i(8'h11),.input_ready_o(input_ready),
        .ready_o(ready),.bank_valid_o(bank_valid),.bank_o(bank),.commit_accept_o(ca),.commit_reject_o(cr),
        .valid_o(valid),.error_o(error),.capture_o(capture),.timeout_o(),.init_o(init),.success_o(),
        .instruction_invalid_o(),.launch_accept_o(started),.event_accept_o(event_accept),.done_o(done),.active_o(active),
        .tx_pop_accept_o(),.tx_pop_data_o(),.rx_push_accept_o(),.pin_write_accept_o(),
        .host_tx_accept_o(),.host_tx_retry_o(),.host_rx_accept_o(host_rx_accept),.host_rx_retry_o(),.host_rx_data_o(host_rx_data),
        .tx_count_o(tx_count),.rx_count_o(rx_count),.shift_tx_o(),.shift_rx_o(shift_rx),
        .pin_data_o(pads),.pin_oe_o(oes),.rising_o(),.falling_o(),
        .fetch_addr_0_i(fetch_addr[0]),.fetch_addr_1_i(fetch_addr[1]),.fetch_0_o(fetch[0]),.fetch_1_o(fetch[1]),
        .config_0_o(configs[0]),.config_1_o(configs[1]),.startup_words_o(startup)
    );
    function automatic [15:0] word_at(input integer image_id, address);
        word_at=vectors[image_id*RECORD+4+address];
    endfunction
    function automatic [63:0] config_at(input integer image_id);
        config_at={word_at(image_id,DEPTH+3),word_at(image_id,DEPTH+2),word_at(image_id,DEPTH+1),word_at(image_id,DEPTH)};
    endfunction
    task check(input bit ok,input string message);
        begin
            checks++;
            if(!ok) $fatal(1,"host_activation D=%0d L=%0d cycle=%0d: %s",DEPTH,USE_LATCHES,cycle,message);
        end
    endtask
    task tick;
        reg [15:0] format_word;
        reg [31:0] mask;
        integer width_bits;
        begin
            for(integer g=0;g<2;g++) launch[g]=auto_run[g] && valid[g] && input_ready[g] && !active[g] && !rx_push[g] && !safe[g];
            #2; cycle++; snapshot=event_accept;
            check(cycle<100000,"bounded test execution");
            for(integer g=0;g<2;g++) begin
                if(!reset_n || !local_n[g]) begin
                    left[g]=0; events[g]=0; frames[g]=0; model_tx[g]=0; model_rx[g]=0;
                end else if(resident[g]>=0) begin
                    format_word=word_at(resident[g],DEPTH+3);
                    width_bits=8 << format_word[7:6];
                    mask=32'hffffffff >> (32-width_bits);
                    if(valid[g] && left[g]>0)
                        check(event_accept[g]==(cycle==due[g]),"loaded timer cadence");
                    if(event_accept[g]) begin
                        check(left[g]>0 && done[g]==(left[g]==1),"loaded event count");
                        bits_expected[g]=format_word[8]?model_tx[g][0]:model_tx[g][width_bits-1];
                        model_tx[g]=(format_word[8]?(model_tx[g]>>1):(model_tx[g]<<1)) & mask;
                        model_rx[g]=(format_word[8]?((model_rx[g]>>1)|(32'b1<<(width_bits-1))):((model_rx[g]<<1)|1)) & mask;
                        left[g]--; events[g]++; due[g]=cycle+word_at(resident[g],DEPTH+2);
                    end
                    if(started[g]) begin
                        left[g]=format_word[5:0]; frames[g]++;
                        model_tx[g]=((g==0)?32'h13579bdf:32'h89abcdef) & mask;
                        model_rx[g]=0; due[g]=cycle+word_at(resident[g],DEPTH+1);
                    end
                    if(init[g]) begin left[g]=0; model_tx[g]=0; model_rx[g]=0; end
                end
            end
            clk=1; #2;
            for(integer g=0;g<2;g++) if(snapshot[g]) begin
                check(pads[g*4]===bits_expected[g] && oes[g*4]===1'b1,"wire bit from loaded width/order");
                check(shift_rx[g*32 +: 32]===model_rx[g],"synchronized RX sample and loaded width/order");
            end
            clk=0; #1;
        end
    endtask
    task check_resident(input integer ch);
        begin
            if(resident[ch]>=0) begin
                check(configs[ch]===config_at(resident[ch]),"resident configuration unchanged");
                check(fetch[ch]===word_at(resident[ch],fetch_addr[ch]),"resident program readback");
                check(startup[ch*16 +: 16]===word_at(resident[ch],DEPTH),"resident startup state");
            end
        end
    endtask
    task send(input integer id,input [1:0] operation,input integer address,input [15:0] value,input bit rejected);
        begin
            channel=vectors[id*RECORD][0]; target=vectors[id*RECORD+1][0];
            tag=vectors[id*RECORD+2]; expected_crc=vectors[id*RECORD+3];
            op=operation; index=address; data=value; command=1; #1;
            check(load_accept==!rejected && load_reject==rejected && !load_retry,"real-store loader outcome");
            tick; command=0;
            check_resident(0); check_resident(1);
        end
    endtask
    task load_image(input integer id,input bit corrupt);
        begin
            send(id,0,0,0,0);
            for(integer a=0;a<WORDS;a++) send(id,1,a,word_at(id,a)^((corrupt && a==WORDS-1)?16'h1:16'h0),0);
            send(id,2,0,0,corrupt);
            check(ready[vectors[id*RECORD][0]]==!corrupt,"CRC admission determines readiness");
        end
    endtask
    task activate(input integer id);
        integer ch;
        reg old_bank;
        reg [3:0] saved_pad,saved_oe;
        reg [2:0] saved_tx,saved_rx;
        begin
            ch=vectors[id*RECORD][0]; auto_run[ch]=0;
            while(active[ch]) tick;
            launch[ch]=0; safe[ch]=1; commit[ch]=1; old_bank=bank[ch];
            saved_pad=pads[ch*4 +: 4]; saved_oe=oes[ch*4 +: 4];
            saved_tx=tx_count[ch*3 +: 3]; saved_rx=rx_count[ch*3 +: 3];
            #1; check(ca[ch] && capture[ch],"ready image captures a safe boundary");
            tick; commit=0; safe=0;
            check(bank[ch]==old_bank,"no early bank promotion");
            tick; resident[ch]=id;
            check(bank[ch]==vectors[id*RECORD+1][0] && configs[ch]===config_at(id),"atomic bank and tail promotion");
            check(init[ch],"new image initialization pulse"); tick;
            check_resident(ch);
            tick; check(valid[ch] && !error[ch],"resident validation and release");
            repeat(2) tick;
            check(input_ready[ch],"synchronized input rearmed after activation");
            check(pads[ch*4 +: 4]===saved_pad && oes[ch*4 +: 4]===saved_oe,"held pins survive activation");
            check(tx_count[ch*3 +: 3]==saved_tx && rx_count[ch*3 +: 3]==saved_rx,"queues survive activation");
            for(integer a=0;a<DEPTH;a++) begin fetch_addr[ch]=a; #1; check_resident(ch); tick; end
            auto_run[ch]=1;
        end
    endtask
    initial begin
        if(!$value$plusargs("vectors=%s",vector_path)) $fatal(1,"missing +vectors");
        $readmemh(vector_path,vectors);
        resident[0]=-1; resident[1]=-1; fetch_addr[0]=0; fetch_addr[1]=0;
        tick; reset_n=1;
        // Images 2/3 target bank 1. Interleave both real loaders word by word.
        send(2,0,0,0,0); send(3,0,0,0,0);
        for(i=0;i<WORDS;i++) begin send(2,1,i,word_at(2,i),0); send(3,1,i,word_at(3,i),0); end
        send(2,2,0,0,0); send(3,2,0,0,0); activate(2); activate(3);
        host_push=3; rx_push=3; tick; host_push=0; rx_push=0;
        check(tx_count==6'b001001 && rx_count==6'b001001,"seed preserved host queues");
        // Replacements exercise both physical banks with changing width/order/timing.
        for(j=2;j<8;j++) begin
            k=j^2; before_peer=events[!vectors[k*RECORD][0]];
            load_image(k,0); activate(k);
            repeat(450) tick;
            check(events[!vectors[k*RECORD][0]]>before_peer,"peer continues through load/swap");
        end
        before_peer=events[1];
        load_image(2,1); commit=1; #1; check(cr[0] && !ca[0],"corrupt replacement cannot commit"); tick; commit=0;
        check(valid==3 && !error,"rejected image leaves both residents running");
        load_image(2,0); activate(2);
        check(events[1]>before_peer,"peer continues through corrupt transfer and retry");
        // A partial new image is abandoned by local reset; peer keeps its image.
        send(0,0,0,0,0); for(i=0;i<DEPTH/2;i++) send(0,1,i,word_at(0,i),0);
        auto_run[0]=0; local_n[0]=0; resident[0]=-1; before_peer=events[1]; tick;
        check(configs[0]==0 && bank_valid[1:0]==0 && tx_count[2:0]==0 && rx_count[2:0]==0,"local reset invalidates image and clears local queues");
        repeat(50) tick; local_n[0]=1; commit=1; #1;
        check(cr[0] && !ca[0],"partial image cannot reactivate after reset"); tick; commit=0;
        load_image(2,0); activate(2); repeat(450) tick;
        check(events[1]>before_peer && valid==3,"fresh host image recovers beside live peer");
        host_pop=2; #1;
        check(host_rx_accept[1] && host_rx_data[15:8]==8'h62,"peer queued byte survives all updates and reset"); tick; host_pop=0;
        check_resident(0); check_resident(1);
        $display("PASS host_activation DEPTH=%0d USE_LATCHES=%0d checks=%0d events=%0d/%0d",DEPTH,USE_LATCHES,checks,events[0],events[1]);
        $finish;
    end
endmodule
