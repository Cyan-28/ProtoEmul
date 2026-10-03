`timescale 1ns/1ps
module tb_configured_image;
    parameter integer DEPTH=32, USE_LATCHES=1, INPUT_SYNC=0;
    localparam integer WORDS=DEPTH+4, IW=$clog2(WORDS+1);
    reg clk=0,reset_n=0,command=0,channel=0,target=1,auto_peer=0;
    reg [1:0] local_n=3,op=0,commit=0,safe=0,launch=0,fault=0,host_push=0,host_pop=0,rx_push=0;
    reg [1:0] from_fifo=0;
    reg [IW-1:0] index=0;
    reg [15:0] data=0,tag=0,expected_crc=0;
    reg [4:0] fetch_addr_0=0,fetch_addr_1=0;
    wire load_accept,load_reject,load_retry;
    wire [1:0] ready,bank,ca,cr,valid,error,capture,expired,init,success,started,event_accept,done,active;
    wire [3:0] bank_valid;
    wire [63:0] configs[0:1];
    wire [31:0] startup;
    wire [7:0] pads,oes;
    wire [15:0] fetch_0,fetch_1,host_rx_data;
    wire [5:0] tx_count,rx_count;
    wire [1:0] host_rx_accept;
    wire [63:0] shift_tx,shift_rx;
    reg [7:0] raw_pins=0,history0=0,history1=0,history2=0;
    reg [31:0] random_state=32'h1acebeef;
    reg [7:0] expected_rx[0:1];
    wire [7:0] rising,falling;
    wire [1:0] input_ready;
    integer input_edges=0;
    integer checks=0,cycle=0,left[0:1],position[0:1],due[0:1],events[0:1],frames[0:1];
    integer i,bit_index,peer_before;
    reg [15:0] model_salt[0:1];
    reg [1:0] event_snapshot,bit_snapshot;
    reg [3:0] saved_pad,saved_oe;
    pe_system_fixture #(.DEPTH(DEPTH),.CONFIG_WORDS(4),.USE_LATCHES(USE_LATCHES),.INPUT_SYNC(INPUT_SYNC)) dut (
        .clk_i(clk),.reset_n_i(reset_n),.channel_reset_n_i(local_n),
        .command_i(command),.command_channel_i(channel),.operation_i(op),.command_bank_i(target),.index_i(index),
        .data_i(data),.tag_i(tag),.crc_i(expected_crc),.load_accept_o(load_accept),.load_reject_o(load_reject),.load_retry_o(load_retry),
        .commit_i(commit),.timeout_i(16'h6464),.flush_i(4'b0),.execution_enable_i(2'b11),.safe_i(safe),.launch_i(launch),
        .from_fifo_i(from_fifo),.tx_pop_i(2'b0),.rx_push_i(rx_push),.pin_write_i(2'b0),.fault_i(fault),
        // Deliberately invalid external settings: configured mode must ignore them.
        .launch_data_i(64'h0000003c000000a5),.width_i(4'hf),.lsb_first_i(2'b0),.count_i(12'b0),
        .first_delay_i(16'b0),.period_i(16'b0),.rx_push_data_i(16'h6251),
        .host_tx_push_i(host_push),.host_tx_data_i(16'h3ca5),.host_rx_pop_i(host_pop),
        .pin_data_i(8'b0),.pin_oe_i(8'b0),.serial_i(2'b11),.synchronized_levels_i(8'b0),
        .asynchronous_levels_i(raw_pins),.input_ready_o(input_ready),
        .ready_o(ready),.bank_valid_o(bank_valid),.bank_o(bank),.commit_accept_o(ca),.commit_reject_o(cr),
        .valid_o(valid),.error_o(error),.capture_o(capture),.timeout_o(expired),.init_o(init),.success_o(success),
        .instruction_invalid_o(),.launch_accept_o(started),.event_accept_o(event_accept),.done_o(done),.active_o(active),
        .tx_pop_accept_o(),.tx_pop_data_o(),.rx_push_accept_o(),.pin_write_accept_o(),
        .host_tx_accept_o(),.host_tx_retry_o(),.host_rx_accept_o(host_rx_accept),.host_rx_retry_o(),.host_rx_data_o(host_rx_data),
        .tx_count_o(tx_count),.rx_count_o(rx_count),.shift_tx_o(shift_tx),.shift_rx_o(shift_rx),.pin_data_o(pads),.pin_oe_o(oes),
        .rising_o(rising),.falling_o(falling),.fetch_addr_0_i(fetch_addr_0),.fetch_addr_1_i(fetch_addr_1),.fetch_0_o(fetch_0),.fetch_1_o(fetch_1),
        .config_0_o(configs[0]),.config_1_o(configs[1]),.startup_words_o(startup)
    );
    function automatic [15:0] payload(input integer address,input [15:0] salt);
        begin
            if(address<DEPTH) payload=16'h9531 ^ (address*16'h123) ^ salt;
            else case(address-DEPTH)
                0: payload=16'ha000 ^ salt; // opaque startup word
                1: payload=1+(salt&3); // first delay
                2: payload=1+((salt>>2)&3); // period
                3: payload=16'd8 | ((salt&16)?16'h100:0); // 8-bit, count 8, bit order
                default: payload=0;
            endcase
        end
    endfunction
    function automatic [63:0] config_value(input [15:0] salt);
        config_value={payload(DEPTH+3,salt),payload(DEPTH+2,salt),payload(DEPTH+1,salt),payload(DEPTH,salt)};
    endfunction
    function automatic [15:0] crc_ref(input [15:0] prior,input [15:0] value);
        reg [15:0] r; integer a,b;
        begin r=prior; for(a=1;a>=0;a--) begin r=r^(((value>>(8*a))&255)<<8);
            for(b=0;b<8;b++) r=r[15]?((r<<1)^16'h1021):(r<<1); end crc_ref=r; end
    endfunction
    function automatic [15:0] image_crc(input integer ch,input bit bnk,input [15:0] image_tag,input [15:0] salt);
        reg [15:0] r; integer a;
        begin r=crc_ref(16'hffff,16'ha100|(ch<<1)|bnk); r=crc_ref(r,WORDS); r=crc_ref(r,image_tag);
            for(a=0;a<WORDS;a++) r=crc_ref(r,payload(a,salt)); image_crc=r; end
    endfunction
    task check(input bit ok,input string message);
        begin checks++; if(!ok) $fatal(1,"configured_image D=%0d L=%0d: %s at %0t",DEPTH,USE_LATCHES,message,$time); end
    endtask
    task tick;
        reg [7:0] wire_byte;
        begin
            if(auto_peer) launch[1]=valid[1] && !active[1];
            #1;
            random_state={random_state[30:0],random_state[31]^random_state[21]^random_state[1]^random_state[0]};
            raw_pins=random_state[7:0];
            #2; cycle++; event_snapshot=event_accept;
            for(integer g=0;g<2;g++) begin
                if(INPUT_SYNC) begin
                    if(!reset_n || !local_n[g]) begin
                        history0[g*4 +: 4]=0; history1[g*4 +: 4]=0; history2[g*4 +: 4]=0;
                    end
                    check(rising[g*4 +: 4] === ((input_ready[g] && valid[g])?(history1[g*4 +: 4]&~history2[g*4 +: 4]):4'b0),"EDGE rising uses delayed inputs and qualified history");
                    check(falling[g*4 +: 4] === ((input_ready[g] && valid[g])?(~history1[g*4 +: 4]&history2[g*4 +: 4]):4'b0),"EDGE falling uses delayed inputs and qualified history");
                    if(|rising[g*4 +: 4] || |falling[g*4 +: 4]) input_edges++;
                end
                if(!reset_n || !local_n[g]) begin left[g]=0; events[g]=0; frames[g]=0; expected_rx[g]=0; end
                else begin
                    if(valid[g] && left[g]>0) check(event_accept[g]==(cycle==due[g]),"configured timer cadence matches loaded image");
                    if(event_accept[g]) begin
                        check(left[g]>0 && done[g]==(left[g]==1),"configured transfer event count");
                        wire_byte=(g==0)?8'ha5:8'h3c;
                        bit_snapshot[g]=model_salt[g][4]?wire_byte[position[g]]:wire_byte[7-position[g]];
                        position[g]++; left[g]--; events[g]++; due[g]=cycle+payload(DEPTH+2,model_salt[g]);
                        expected_rx[g]=model_salt[g][4]?{(INPUT_SYNC?history1[g*4]:1'b1),expected_rx[g][7:1]}:
                            {expected_rx[g][6:0],(INPUT_SYNC?history1[g*4]:1'b1)};
                    end
                    if(started[g]) begin
                        left[g]=8; position[g]=0; frames[g]++; due[g]=cycle+payload(DEPTH+1,model_salt[g]); expected_rx[g]=0;
                    end
                    if(init[g]) begin left[g]=0; expected_rx[g]=0; end
                end
            end
            clk=1; #2;
            for(integer g=0;g<2;g++) if(event_snapshot[g])
                check(pads[g*4]===bit_snapshot[g] && oes[g*4]===1'b1,"wire bit order comes from validated banked format");
            if(INPUT_SYNC) for(integer g=0;g<2;g++) begin
                check(shift_rx[g*32 +: 32]=={24'b0,expected_rx[g]},"RX samples second synchronizer stage on accepted events");
                if(reset_n && local_n[g]) begin
                    history2[g*4 +: 4]=history1[g*4 +: 4];
                    history1[g*4 +: 4]=history0[g*4 +: 4];
                    history0[g*4 +: 4]=raw_pins[g*4 +: 4];
                end
            end
            clk=0; #1;
        end
    endtask
    task send(input integer ch,input [1:0] operation,input bit bnk,input integer address,input [15:0] value,input integer outcome);
        begin command=1; channel=ch; op=operation; target=bnk; index=address; data=value; #1;
            check(load_accept==(outcome==0) && load_reject==(outcome==1) && load_retry==(outcome==2),"loader command outcome");
            tick; command=0;
        end
    endtask
    task begin_image(input integer ch,input [15:0] salt);
        begin tag=16'h100+salt; expected_crc=image_crc(ch,!bank[ch],tag,salt); send(ch,0,!bank[ch],0,0,0); end
    endtask
    task load_image(input integer ch,input [15:0] salt);
        begin begin_image(ch,salt);
            for(integer a=0;a<WORDS;a++) begin
                send(ch,1,!bank[ch],a,payload(a,salt),0);
                if(valid[ch]) check(configs[ch]==config_value(model_salt[ch]),"staging writes cannot change selected configuration");
            end
            // Tail is edge-written DFF storage, so no additional pending cycle.
            send(ch,2,!bank[ch],0,0,0); check(ready[ch],"complete program plus tail validated");
        end
    endtask
    task activate(input integer ch,input [15:0] salt);
        reg had_active;
        reg [2:0] saved_count;
        begin
            had_active=valid[ch];
            safe[ch]=1; commit[ch]=1; #1; check(ca[ch] && capture[ch],"validated configured image captures boundary");
            tick; commit=0; safe=0;
            if(had_active) check(configs[ch]==config_value(model_salt[ch]),"configuration has not selected early");
            tick; model_salt[ch]=salt;
            check(configs[ch]==config_value(salt) && (ch==0?fetch_0:fetch_1)==payload(0,salt),"one pointer atomically selects program and all config words");
            check(init[ch],"initialization follows selection"); tick;
            check(startup[ch*16 +: 16]==payload(DEPTH,salt),"startup capture uses newly selected tail");
            tick; check(valid[ch] && !error[ch],"configured image releases after checks");
            if(INPUT_SYNC) begin
                saved_count=tx_count[ch*3 +: 3];
                from_fifo[ch]=(saved_count!=0);
                launch[ch]=1;
                repeat(2) begin
                    #1; check(!input_ready[ch] && !started[ch],"transfer waits for post-activation input settling"); tick;
                    check(tx_count[ch*3 +: 3]==saved_count,"settling cannot partially consume a FIFO-backed launch");
                end
                launch[ch]=0; from_fifo[ch]=0;
                check(input_ready[ch],"input path ready after two settling clocks");
            end
        end
    endtask
    initial begin
        model_salt[0]=0; model_salt[1]=0; tick; reset_n=1;
        load_image(0,16'h11); load_image(1,16'h36); activate(0,16'h11); activate(1,16'h36);
        host_push=1; rx_push=1; tick; host_push=0; rx_push=0;
        auto_peer=1; launch[0]=1; tick; launch[0]=0;
        while(active[0]) tick;
        check(events[0]==8 && (INPUT_SYNC || shift_rx[31:0]==8'hff),"initial configured transfer completed");
        saved_pad=pads[3:0]; saved_oe=oes[3:0]; peer_before=events[1];
        load_image(0,16'h24); activate(0,16'h24);
        check(pads[3:0]==saved_pad && oes[3:0]==saved_oe && tx_count[2:0]==1 && rx_count[2:0]==1,"configuration switch preserves pad and queued bytes");
        check(events[1]>peer_before && configs[1]==config_value(16'h36),"peer repeats transfers during complete-image loading/activation");
        launch[0]=1; tick; launch[0]=0; while(active[0]) tick;
        check(events[0]==16,"replacement uses new delay/period/bit order");
        host_pop=1; #1; check(host_rx_accept[0] && host_rx_data[7:0]==8'h51,"preserved RX byte after configuration change"); tick; host_pop=0;

        // A payload truncated at the old program-only length cannot become ready.
        begin_image(0,16'h37);
        for(i=0;i<DEPTH;i++) send(0,1,!bank[0],i,payload(i,16'h37),0);
        send(0,2,!bank[0],0,0,1); check(!ready[0],"omitted configuration tail rejects FINISH");
        // All 64 single-bit errors in the four configuration/startup words reject.
        for(bit_index=0;bit_index<64;bit_index++) begin
            begin_image(0,16'h37);
            for(i=0;i<WORDS;i++) send(0,1,!bank[0],i,payload(i,16'h37)^((i==DEPTH+bit_index/16)?(16'b1<<(bit_index%16)):0),0);
            send(0,2,!bank[0],0,0,1);
            check(!ready[0] && valid[0] && configs[0]==config_value(16'h24),"corrupt configuration never replaces resident settings");
        end
        // Pointer returns to the alternate private bank; metadata and startup
        // follow it on successive activations, not a separately updated selector.
        load_image(0,16'h37); activate(0,16'h37); launch[0]=1; tick; launch[0]=0; while(active[0]) tick;
        load_image(0,16'h28); activate(0,16'h28);
        // Reset invalidates unreset configuration storage along with program words.
        peer_before=events[1]; local_n[0]=0; tick;
        check(configs[0]==0 && startup[15:0]==0 && bank_valid[1:0]==0 && oes[3:0]==0,"local reset masks configuration and invalidates complete image");
        local_n[0]=1; commit=1; #1; check(cr[0] && !ca[0],"persistent config storage is not valid after reset"); tick; commit=0;
        load_image(0,16'h19); activate(0,16'h19); launch[0]=1; tick; launch[0]=0; while(active[0]) tick;
        check(events[1]>peer_before && valid[1],"peer cadence survives configured-image recovery");
        auto_peer=0; launch=0;
        $display("PASS configured_image DEPTH=%0d USE_LATCHES=%0d checks=%0d peer_frames=%0d: CRC-covered config, atomic selection, loaded timing/format, startup, reset",DEPTH,USE_LATCHES,checks,frames[1]);
        if(INPUT_SYNC) begin
            check(input_edges>100,"nonvacuous synchronized edge activity during peer service");
            $display("PASS configured_inputs DEPTH=%0d USE_LATCHES=%0d edges=%0d checks=%0d",DEPTH,USE_LATCHES,input_edges,checks);
        end
        $finish;
    end
endmodule
