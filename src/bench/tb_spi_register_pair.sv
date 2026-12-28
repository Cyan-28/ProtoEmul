`timescale 1ns/1ps
module tb_spi_register_pair;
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
    wire miso_line=oes[2]?pads[2]:1'b1; // Ideal pull-up, no analog rise-time model.
    wire peer_tx=oes[4]?pads[4]:1'b1;
    reg [15:0] vectors[0:3*RECORD-1];
    integer checks=0,cycle=0,sent=0,decoded=0;
    integer peer_before, aborts=0, transactions=0;
    reg peer_decoding=0;
    string vector_path;
    pe_programmable_proto #(.DEPTH(32),.USE_LATCHES(USE_LATCHES)) dut (.commit_keep_i(1'b0), 
        .clk_i(clk),.reset_n_i(reset_n),.channel_reset_n_i(local_n),.execution_enable_i(ce),
        .command_i(command),.command_channel_i(channel),.command_bank_i(target),.operation_i(op),
        .index_i(index),.data_i(data),.tag_i(tag),.crc_i(crc),.load_accept_o(accept),.load_reject_o(reject),.load_retry_o(retry),
        .commit_i(commit),.timeout_i(timeout_value),.flush_i(4'b0),.host_tx_push_i(stream),.host_rx_pop_i({1'b0,pop_rx}),
        .host_tx_data_i(16'h9600),.host_tx_accept_o(host_accept),.host_tx_retry_o(),
        .host_rx_accept_o(rx_accept),.host_rx_retry_o(),.host_rx_data_o(rx_data),
        .asynchronous_pins_i({inputs[7:3],miso_line,inputs[1:0]}),.pin_data_o(pads),.pin_oe_o(oes),.bank_o(bank),.ready_o(ready),.valid_o(valid),.error_o(error),
        .seq_fault_o(seq_fault),.commit_accept_o(ca),.commit_reject_o(cr),.capture_o(capture),.timeout_o(expired),
        .initialize_o(init),.retire_o(retire),.pc_o(pc),.event_o(events),.runtime_active_o(active),.tx_count_o(tx_count),
        .rx_drop_o(rx_drop),.rx_overflow_o(rx_overflow)
    );
    task check(input bit ok,input string message);
        begin checks++;if(!ok) $fatal(1,"spi_register_pair L=%0d H=%0d P=%0d cycle=%0d: %s",USE_LATCHES,H,PHASE,cycle,message);end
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
            check(!capture[0] || (inputs[3] && !oes[2]), "capture at deselected, released boundary");
            check(!rx_accept[0] && !rx_drop[0] && !rx_overflow[0], "register device never uses RX queue");
            check(!(oes[2] && pads[2]), "MISO is open drain, never driven high");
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
        time low_start, high_start;
        begin
            #PHASE;inputs[1]=0;inputs[0]=value;
            low_start=$time;
            repeat(H) tick;
            #PHASE;check($time-low_start==H*10,"external low half-period is exactly H clocks");
            check(miso_line===expected,"MISO matches selected register");inputs[1]=1;
            high_start=$time;
            repeat(H) tick;
            check($time-high_start+PHASE==H*10,"external high half-period including next phase offset is H clocks");
        end
    endtask
    task transaction(input [7:0] address,input [7:0] dummy,input [7:0] reply);
        reg [15:0] outgoing,expected;
        begin
            outgoing={address,dummy};expected={8'h00,reply};
            select_device;
            for(integer b=15;b>=0;b--) bit_exchange(outgoing[b],expected[b]);
            #PHASE;inputs[1]=0;deselect;transactions++;
        end
    endtask
    initial begin
        if(!$value$plusargs("vectors=%s",vector_path)) $fatal(1,"missing vectors");
        $readmemh(vector_path,vectors);
        tick;reset_n=1;load_image(0);load_image(1);commit=3;
        #1;check(ca==3,"bootstrap both channels");tick;commit=0;
        repeat(20) tick;check(valid==3 && !oes[2],"idle device and UART active");stream[1]=1;
        // All command aliases and a bijective sweep of second-byte dummy data.
        for(integer a=0;a<BYTE_CASES;a++) transaction(a,(a*73)^8'ha6,(a&1)?8'h5a:8'ha5);
        // Extra clocks do not start a new request before CS releases.
        select_device;
        for(integer b=15;b>=0;b--) bit_exchange((16'h0100>>b)&1,(16'h005a>>b)&1);
        for(integer b=0;b<4;b++) bit_exchange(1,0);
        #PHASE;inputs[1]=0;deselect;transactions++;
        // Stop low/high after every partial bit count, including the byte boundary.
        for(integer n=0;n<16;n++) for(integer level=0;level<2;level++) begin
            select_device;
            for(integer b=0;b<n;b++) bit_exchange((16'h0155>>(15-b))&1,(16'h005a>>(15-b))&1);
            #PHASE;inputs[1]=level;repeat(H) tick;deselect;aborts++;
            transaction(n&1,8'hff,(n&1)?8'h5a:8'ha5);
        end
        // A status update waits for the complete command+response selection.
        load_image(2);select_device;bit_exchange(0,0);
        commit=1;#1;check(ca[0] && !capture[0],"selected read defers replacement");tick;commit=0;
        repeat(20) tick;check(bank[0] && valid[0],"old image retained during read");
        for(integer b=14;b>=0;b--) bit_exchange((16'h0100>>b)&1,(16'h005a>>b)&1);
        #PHASE;inputs[1]=0;deselect;transactions++;
        repeat(24) tick;check(!bank[0] && valid[0] && !error[0],"completed read permits replacement");
        transaction(0,8'hff,8'ha5);transaction(1,8'hff,8'he1);
        // An aborted read also permits replacement and clears partial command state.
        load_image(0);select_device;bit_exchange(0,0);
        commit=1;#1;check(ca[0] && !capture[0],"partial read defers replacement");tick;commit=0;
        deselect;repeat(24) tick;check(bank[0] && valid[0],"abort permits replacement");
        transaction(1,8'h00,8'h5a);
        // A selected low MISO is held through ERROR and released by local reset.
        load_image(2);select_device;bit_exchange(0,0);
        peer_before=decoded;timeout_value[15:0]=64;commit=1;
        #1;check(ca[0] && !capture[0],"unsafe deadline accepted");tick;commit=0;
        repeat(70) tick;check(error[0] && !valid[0] && bank[0],"stopped clock expires without promotion");
        #PHASE;inputs[3]=1;repeat(20) tick;check(oes[2] && !pads[2],"ERROR holds MISO low despite CS release");
        repeat(200) tick;check(decoded>peer_before && valid[1] && !error[1],"peer continues through timeout");
        local_n[0]=0;tick;check(!oes[2],"local reset releases ERROR MISO");inputs[1]=0;
        repeat(4) tick;local_n[0]=1;load_image(0);commit=1;tick;commit=0;
        repeat(20) tick;transaction(0,0,8'ha5);transaction(1,0,8'h5a);
        stream[1]=0;while(decoded<sent || peer_decoding) tick;
        $display("PASS spi_register_pair L=%0d H=%0d PHASE=%0d checks=%0d reads=%0d aborts=%0d peer=%0d",USE_LATCHES,H,PHASE,checks,transactions,aborts,decoded);
        $finish;
    end
endmodule
