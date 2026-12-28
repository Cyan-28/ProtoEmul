`timescale 1ns/1ps
module tb_spi_peripheral;
    parameter integer USE_LATCHES=1, H=32, PHASE=1, BYTE_CASES=256;
    localparam integer WORDS=36, RECORD=40;
    reg clk=0, reset_n=0,command=0,channel=0,target=1;
    always #5 clk=~clk;
    reg [1:0] local_n=3,ce=3,op=0,commit=0,stream=0;
    reg pop_rx=1;
    reg [5:0] index=0;
    reg [15:0] data=0,tag=0,crc=0;
    reg [31:0] timeout_value={16'd60000,16'd60000};
    reg [7:0] inputs=8'hf8; // CS high; clock and MOSI low.
    wire accept,reject,retry;
    wire [1:0] host_accept,rx_accept,bank,ready,valid,error,seq_fault,ca,cr,capture,expired,init,retire,events,active;
    wire [1:0] rx_drop,rx_overflow;
    wire [7:0] pads,oes;
    wire [11:0] pc;
    wire [5:0] tx_count;
    wire [15:0] rx_data;
    wire peer_tx=oes[4]?pads[4]:1'b1;
    reg [15:0] vectors[0:3*RECORD-1];
    reg [7:0] expected_rx[0:511];
    integer checks=0,cycle=0,queued=0,received=0,sent=0,decoded=0,drops=0;
    integer before_rx, peer_before, aborts=0, transactions=0;
    reg peer_decoding=0;
    string vector_path;
    pe_programmable_proto #(.DEPTH(32),.USE_LATCHES(USE_LATCHES)) dut (.commit_keep_i(1'b0), 
        .clk_i(clk),.reset_n_i(reset_n),.channel_reset_n_i(local_n),.execution_enable_i(ce),
        .command_i(command),.command_channel_i(channel),.command_bank_i(target),.operation_i(op),
        .index_i(index),.data_i(data),.tag_i(tag),.crc_i(crc),.load_accept_o(accept),.load_reject_o(reject),.load_retry_o(retry),
        .commit_i(commit),.timeout_i(timeout_value),.flush_i(4'b0),.host_tx_push_i(stream),.host_rx_pop_i({1'b0,pop_rx}),
        .host_tx_data_i(16'h9600),.host_tx_accept_o(host_accept),.host_tx_retry_o(),
        .host_rx_accept_o(rx_accept),.host_rx_retry_o(),.host_rx_data_o(rx_data),
        .asynchronous_pins_i(inputs),.pin_data_o(pads),.pin_oe_o(oes),.bank_o(bank),.ready_o(ready),.valid_o(valid),.error_o(error),
        .seq_fault_o(seq_fault),.commit_accept_o(ca),.commit_reject_o(cr),.capture_o(capture),.timeout_o(expired),
        .initialize_o(init),.retire_o(retire),.pc_o(pc),.event_o(events),.runtime_active_o(active),.tx_count_o(tx_count),
        .rx_drop_o(rx_drop),.rx_overflow_o(rx_overflow)
    );
    task check(input bit ok,input string message);
        begin checks++;if(!ok) $fatal(1,"spi_peripheral L=%0d H=%0d P=%0d cycle=%0d: %s",USE_LATCHES,H,PHASE,cycle,message);end
    endtask
    // Keep PHASE=0..9 inside one system-clock interval, including phase 9.
    task tick; begin @(negedge clk);#0.1;end endtask
    always @(posedge clk) begin
        cycle++;
        check(cycle<1000000,"simulation watchdog");
        if(reset_n) begin
            check(!seq_fault,"program does not trap");
            check((oes[3:0]&4'b1011)==0,"peripheral never drives MOSI, SCLK or CS");
            if(host_accept[1]) sent++;
            if(rx_accept[0]) begin
                check(received<queued,"no partial or unexpected RX byte");
                check(rx_data[7:0]===expected_rx[received],"received MOSI matches external controller");
                received++;
            end
            if(rx_drop[0]) drops++;
            if(capture[0]) check(inputs[3] && !oes[2],"capture at deselected, released boundary");
        end
    end
    always @(pads[2] or oes[2]) if(reset_n && local_n[0] && valid[0] && !error[0] && !inputs[3] && inputs[1])
        check(0,"MISO remains stable during selected high clock phase");
    initial forever begin
        @(negedge peer_tx);
        if(reset_n && local_n[1]) begin : peer_decode
            reg [7:0] value;
            peer_decoding=1;
            repeat(5) @(posedge clk);#1;check(!peer_tx,"peer UART start");
            for(integer b=0;b<8;b++) begin repeat(11) @(posedge clk);#1;value[b]=peer_tx;end
            repeat(11) @(posedge clk);#1;check(peer_tx,"peer UART stop");
            repeat(6) @(posedge clk);#1;check(value===8'h96,"peer UART payload");
            decoded++;peer_decoding=0;
        end
    end
    task send(input integer id,input [1:0] operation,input integer address,input [15:0] value);
        begin
            channel=vectors[id*RECORD][0];target=vectors[id*RECORD+1][0];
            tag=vectors[id*RECORD+2];crc=vectors[id*RECORD+3];op=operation;index=address;data=value;command=1;
            #1;check(accept && !reject && !retry,"loader command accepted");tick;command=0;tick;
        end
    endtask
    task load_image(input integer id);
        begin send(id,0,0,0);for(integer i=0;i<WORDS;i++) send(id,1,i,vectors[id*RECORD+4+i]);send(id,2,0,0);end
    endtask
    task deselect;
        begin
            #PHASE;inputs[3]=1;
            repeat(16) tick;
            check(!oes[2],"MISO releases within 16 clocks after CS deassertion");
            repeat(H) tick;
        end
    endtask
    task select_device;
        begin
            inputs[1]=0;#PHASE;inputs[3]=0;
            repeat(H) tick;
        end
    endtask
    task bit_exchange(input bit value,input bit expected);
        time low_start_ps, high_start_ps;
        begin
            #PHASE;inputs[1]=0;inputs[0]=value;
            low_start_ps=$rtoi($realtime*1000+0.5);
            repeat(H) tick;
            #PHASE;check($rtoi($realtime*1000+0.5)-low_start_ps==H*10000,"external low half-period is exactly H clocks");
            check(oes[2] && pads[2]===expected,"MISO bit matches programmed reply");inputs[1]=1;
            high_start_ps=$rtoi($realtime*1000+0.5);
            repeat(H) tick;
            check($rtoi($realtime*1000+0.5)-high_start_ps+PHASE*1000==H*10000,"external high half-period including next phase offset is H clocks");
        end
    endtask
    task transaction(input [7:0] value,input [7:0] reply,input bit expect_receive);
        begin
            select_device;
            for(integer b=7;b>=0;b--) bit_exchange(value[b],reply[b]);
            #PHASE;inputs[1]=0;
            if(expect_receive) begin expected_rx[queued]=value;queued++;end
            deselect;
            transactions++;
        end
    endtask
    initial begin
        if(!$value$plusargs("vectors=%s",vector_path)) $fatal(1,"missing vectors");
        $readmemh(vector_path,vectors);
        tick;reset_n=1;load_image(0);load_image(1);commit=3;
        #1;check(ca==3,"bootstrap both channels");tick;commit=0;
        repeat(20) tick;check(valid==3 && !oes[2],"idle peripheral and UART active");stream[1]=1;
        // External controller oracle does not call the sequencer model.
        for(integer byte_value=0;byte_value<BYTE_CASES;byte_value++) transaction((byte_value*73)^8'ha6,8'ha5,1);
        check(received==BYTE_CASES,"all supplied MOSI values received exactly once");
        // Abort after each possible partial length, with SCLK stopped low/high.
        for(integer n=0;n<8;n++) for(integer level=0;level<2;level++) begin
            before_rx=received;select_device;
            for(integer b=0;b<n;b++) bit_exchange((8'h69>>(7-b))&1,(8'ha5>>(7-b))&1);
            #PHASE;inputs[1]=level;
            // For high with n=0 this supplies the first edge; still a partial byte.
            // For n>0, the preceding exchange already left SCLK high;
            // assigning high again produces no additional sample edge.
            repeat(H) tick;deselect;
            check(received==before_rx,"CS abort never queues partial byte");aborts++;
            transaction(8'hc3,8'ha5,1);
        end
        // Full receive queue must not prevent deselection/release; overflow is explicit.
        pop_rx=0;
        for(integer q=0;q<4;q++) transaction(8'h40+q,8'ha5,1);
        transaction(8'hee,8'ha5,0);
        check(drops==1 && rx_overflow[0],"full RX queue drops exactly one byte and records overflow");
        pop_rx=1;repeat(12) tick;check(received==queued,"preserved RX queue drains in order");
        // Swap only after external CS ends; the replacement changes device identity.
        load_image(2);select_device;bit_exchange(1,1);
        commit=1;#1;check(ca[0] && !capture[0],"selected transaction defers swap");tick;commit=0;
        repeat(20) tick;check(bank[0] && valid[0],"old image stays active while selected");
        peer_before=decoded;deselect;
        repeat(24) tick;check(!bank[0] && valid[0] && !error[0],"CS abort permits pending replacement");
        transaction(8'h96,8'h5a,1);
        // A fully completed transaction also releases a pending replacement.
        load_image(0);select_device;bit_exchange(1,0);
        commit=1;#1;check(ca[0] && !capture[0],"complete-transaction swap waits for CS");tick;commit=0;
        for(integer b=6;b>=0;b--) bit_exchange((8'hb6>>b)&1,(8'h5a>>b)&1);
        #PHASE;inputs[1]=0;expected_rx[queued]=8'hb6;queued++;deselect;transactions++;
        repeat(24) tick;check(bank[0] && valid[0] && !error[0],"completed CS boundary promotes replacement");
        transaction(8'h69,8'ha5,1);
        // Stopped external clock is unsafe: pending replacement expires in system time.
        load_image(2);select_device;bit_exchange(0,1);
        timeout_value[15:0]=64;commit=1;#1;check(ca[0] && !capture[0],"unsafe timeout request accepted");tick;commit=0;
        repeat(70) tick;check(error[0] && !valid[0] && bank[0],"clock-stall timeout invalidates without promoting");
        repeat(200) tick;check(decoded>peer_before && !error[1] && valid[1],"peer continues through swap and timeout");
        // ERROR deliberately holds driver state; local reset releases it.
        local_n[0]=0;tick;check(!oes[2],"local reset releases MISO in ERROR");inputs[3]=1;inputs[1]=0;
        repeat(4) tick;local_n[0]=1;load_image(0);commit=1;tick;commit=0;
        repeat(20) tick;transaction(8'h3c,8'ha5,1);
        stream[1]=0;while(decoded<sent || peer_decoding) tick;
        check(received==queued && drops==1,"all completed accepted bytes accounted");
        $display("PASS spi_peripheral L=%0d H=%0d PHASE=%0d checks=%0d transactions=%0d aborts=%0d rx=%0d peer=%0d",USE_LATCHES,H,PHASE,checks,transactions,aborts,received,decoded);
        $finish;
    end
endmodule
