`timescale 1ns/1ps
module tb_spi_host;
    parameter integer DEPTH=32, USE_LATCHES=0, BYTE_CASES=256;
    reg clk=0, reset_n=0, cs=1, sck=0, mosi=0;
    always #5 clk=~clk;
    wire miso, oe;
    wire [7:0] pin_data,pin_oe;
    integer checks=0, commands=0, transactions=0, half_time=40, id=0;
    reg [63:0] response;
    reg [15:0] words[0:DEPTH+3];
    reg [15:0] recovery_vectors[0:319];
    reg target_sda_low=0, recovery_monitor=0, release_target=0, admission_seen=0;
    reg stall_response=0;
    wire [7:0] pads=(pin_data | ~pin_oe) & {7'h7f,!target_sda_low};
    integer recovery_rises=0,recovery_falls=0,recovery_stops=0,recovery_captures=0;
    reg [1023:0] recovery_path;
    pe_spi_programmable_proto #(.DEPTH(DEPTH),.USE_LATCHES(USE_LATCHES)) dut (
        .clk_i(clk),.reset_n_i(reset_n),.host_cs_n_i(cs),.host_sck_i(sck),.host_mosi_i(mosi),
        .host_miso_o(miso),.host_miso_oe_o(oe),.asynchronous_pins_i(pads),
        .pin_data_o(pin_data),.pin_oe_o(pin_oe)
    );
    task check(input bit condition,input string message);
        begin checks=checks+1; if(!condition) $fatal(1,"%s",message); end
    endtask
    always @(posedge clk) if(reset_n && dut.command) commands=commands+1;
    always @(posedge pads[1]) if(recovery_monitor && !pin_oe[0]) recovery_rises=recovery_rises+1;
    always @(negedge pads[1]) if(recovery_monitor && recovery_rises>recovery_falls) begin
        recovery_falls=recovery_falls+1;
        if(release_target && recovery_falls==9) target_sda_low=0;
    end
    always @(posedge pads[0]) if(recovery_monitor && pads[1]) recovery_stops=recovery_stops+1;
    always @(posedge clk) if(recovery_monitor) begin
        if(dut.core.retire_o[0]) check(admission_seen,"recovery cannot retire before atomic admission");
        if(dut.commit[0] && dut.commit_accept[0]) begin
            check(!dut.enable[0],"atomic admission uses old disabled execution state");
            admission_seen=1;
        end
        if(dut.core.capture_o[0]) begin
            recovery_captures=recovery_captures+1;
            check(pads[1:0]==3 && !target_sda_low,"recovery capture requires free bus");
        end
    end
    task serial_bit(input bit value,output bit received);
        begin
            mosi=value; #(half_time); sck=1; #1;
            received=miso; check(oe,"MISO enabled while selected");
            #(half_time-1); sck=0;
        end
    endtask
    task select_bus;
        begin #(7+(transactions%7)); cs=0; #40; end
    endtask
    task deselect_bus;
        begin #40; cs=1; #1; check(!oe,"MISO disabled immediately on CS"); #59; end
    endtask
    task exchange(input [63:0] request,input integer extra);
        integer i,before_count;
        bit bit_in;
        begin
            before_count=commands; response=0; select_bus();
            for(i=63;i>=0;i=i-1) serial_bit(request[i],bit_in);
            if(stall_response) #100000;
            for(i=0;i<8;i=i+1) serial_bit(1'b0,bit_in);
            for(i=0;i<64;i=i+1) begin
                serial_bit(1'b0,bit_in); response={response[62:0],bit_in};
            end
            for(i=0;i<extra;i=i+1) begin
                serial_bit(1'b1,bit_in); check(!bit_in,"extra clocks return zero");
            end
            deselect_bus(); transactions=transactions+1;
            check(commands==before_count+1,"one command per complete selection");
            check(response[63:56]==8'h5a && response[55:48]==request[55:48] &&
                  response[39:32]==request[47:40],"response correlates to request");
        end
    endtask
    task transact(input [7:0] op,sel,input [31:0] arg,input [7:0] expected);
        begin
            exchange({8'ha5,id[7:0],op,sel,arg},0); id=id+1;
            if(response[47:40]!=expected)
                $display("command op=%h select=%h arg=%h expected=%h response=%h",op,sel,arg,expected,response);
            check(response[47:40]==expected,"command result matches expected");
            if(expected!=0) check(response[31:0]==0,"failed response payload invalidated");
        end
    endtask
    function [15:0] crc_word(input [15:0] prior,value);
        reg [15:0] crc;
        integer b;
        begin
            crc=prior;
            for(b=15;b>=0;b=b-1)
                crc={crc[14:0],1'b0} ^ ((crc[15]^value[b]) ? 16'h1021 : 16'h0);
            crc_word=crc;
        end
    endfunction
    task load_image(input bit ch,bank,input [15:0] tag,input bit corrupt);
        reg [15:0] crc;
        reg [7:0] sel;
        integer w;
        begin
            sel={6'b0,bank,ch};
            crc=crc_word(crc_word(crc_word(16'hffff,16'ha100|{14'b0,ch,bank}),DEPTH+4),tag);
            for(w=0;w<DEPTH+4;w=w+1) crc=crc_word(crc,words[w]);
            transact(8'h10,sel,{tag,crc ^ {15'b0,corrupt}},0);
            for(w=0;w<DEPTH+4;w=w+1) transact(8'h11,sel,(w<<16)|words[w],0);
            transact(8'h12,sel,0,corrupt?2:0);
        end
    endtask
    integer i,j,before_count;
    bit sampled;
    reg [63:0] packet;
    initial begin
        #33; reset_n=1; #80;
        transact(0,0,0,0); check(response[31:0]==0,"channels start held in reset");
        transact(8'h30,0,8'h55,6);
        transact(1,0,1,0); transact(1,1,1,0);
        // Every incomplete request length must have no effect; each CS starts fresh.
        packet={8'ha5,8'h92,8'h30,8'h00,32'h55};
        for(i=0;i<64;i=i+1) begin
            before_count=commands; select_bus();
            for(j=63;j>=64-i;j=j-1) serial_bit(packet[j],sampled);
            deselect_bus(); check(commands==before_count,"truncated request has no command");
        end
        transact(0,0,0,0); check(response[17:15]==0,"truncated writes leave FIFO empty");
        exchange({8'h00,8'hff,8'h30,8'h00,32'h55},0);
        check(response[47:40]==1,"bad magic rejected");
        transact(8'hff,0,0,1); transact(8'h30,4,0,1);
        transact(8'h30,0,32'h100,1); transact(1,0,2,1);
        transact(8'h20,0,0,1); transact(8'h11,2,(DEPTH+4)<<16,1);
        transact(8'h20,0,200,2); transact(8'h31,0,0,4);
        transact(8'h21,0,200,2);
        transact(0,0,0,0); check(!response[1],"rejected atomic commit does not enable");
        transact(8'h21,0,0,1); transact(0,0,2,1);
        // Aborting AFTER bit 64 loses the reply, but cannot undo the accepted TX.
        before_count=commands; select_bus();
        for(j=63;j>=0;j=j-1) serial_bit(packet[j],sampled);
        deselect_bus(); check(commands==before_count+1,"complete request survives response abort");
        // Reusing a sequence number is not deduplication: this is a second write.
        exchange(packet,160); check(response[47:40]==0,"same identifier is separate command");
        transact(8'h30,0,8'h66,0); transact(8'h30,0,8'h77,0);
        transact(8'h30,0,8'h88,4);
        transact(0,0,0,0); check(response[17:15]==4,"full queue status");
        transact(1,0,0,0); transact(1,0,1,0);
        for(i=0;i<DEPTH+4;i=i+1) words[i]=16'hf000;
        words[0]=16'h2000; words[1]=16'h3000; words[2]=16'hc000; words[3]=16'h9000;
        words[DEPTH]=0; words[DEPTH+1]=8; words[DEPTH+2]=8; words[DEPTH+3]=1;
        load_image(0,1,16'h1234,1);
        transact(0,0,0,0); check(!response[3],"bad CRC image is not ready");
        load_image(0,1,16'h1234,0);
        transact(0,0,0,0); check(response[3] && !response[4],"loaded image ready before commit");
        transact(8'h20,0,16'hffff,0);
        transact(0,0,0,0); check(response[4:2]==3'b101 && !response[1],"disabled bootstrap activates bank one");
        transact(0,0,1,0); check(response[15:0]==16'h1234 && response[20] && response[19],"resident tag and validity are one snapshot");
        transact(1,0,3,0);
        load_image(1,1,16'h2345,0); transact(8'h20,1,16'hffff,0); transact(1,1,3,0);
        // All byte values, both channels, three legal rates, varied clock phase.
        for(i=0;i<BYTE_CASES;i=i+1) begin
            half_time=40+10*(i%3);
            transact(8'h30,i%2,i,0); transact(8'h31,i%2,0,0);
            check(response[31:0]==i,"SPI to program FIFO loopback byte");
        end
        transact(8'h31,0,0,4); transact(8'h31,1,0,4);
        // Pending update + CE=0 must time out in system clocks; peer still runs.
        // Fill RX, then leave a fifth byte blocked at PUSH so SAFE is cleared.
        for(i=0;i<5;i=i+1) transact(8'h30,0,i,0);
        transact(1,0,1,0);
        transact(0,0,0,0); check(response[14:9]==2,"watchdog fixture is unsafe at blocked PUSH");
        transact(0,0,1,0); check(response[18:16]==4 && response[15:0]==16'h1234,"RX full count with old resident tag");
        load_image(0,0,16'h3456,0);
        transact(8'h20,0,32,0);
        transact(0,0,0,0); check(response[5] && !response[4] && response[2],"watchdog error holds old bank invalid");
        transact(0,0,1,0); check(response[25] && response[21] && !response[20] && !response[24],"sticky timeout distinguishes failed activation");
        transact(8'h30,1,8'hd3,0); transact(8'h31,1,0,0);
        check(response[7:0]==8'hd3,"peer survives timeout");
        transact(1,0,0,0);
        transact(0,0,0,0); check(response[31:0]==0,"local reset clears error and image state");
        transact(0,0,1,0); check(response[31:0]==0,"local reset clears lifecycle snapshot");
        transact(8'h30,1,8'h93,0); transact(8'h31,1,0,0);
        check(response[7:0]==8'h93,"peer survives local reset");
        // Both selectors: a 32-cycle budget succeeds without a second host command.
        for(i=0;i<2;i=i+1) begin
            transact(1,i,0,0); transact(8'h21,i,32,6); transact(1,i,1,0);
            load_image(i,1,16'h4567,0); transact(8'h20,i,32,0);
            load_image(i,0,16'h5678,0);
            transact(8'h21,i,32,0);
            transact(0,i,1,0);
            check(response[15:0]==16'h5678 && response[23] && response[20] &&
                  !response[19] && !response[21] && !response[25],"atomic commit enables and promotes before response ends");
            transact(8'h30,i,8'hc5,0); transact(8'h31,i,0,0);
            check(response[7:0]==8'hc5,"atomic successor executes FIFO program");
        end
        if(DEPTH==32) begin
            if(!$value$plusargs("recovery=%s",recovery_path)) $fatal(1,"missing recovery vectors");
            $readmemh(recovery_path,recovery_vectors);
            for(i=0;i<2;i=i+1) begin
                transact(1,0,0,0); transact(1,0,1,0);
                for(j=0;j<36;j=j+1) words[j]=recovery_vectors[4+j];
                load_image(0,1,16'h6789,0); transact(8'h20,0,32,0);
                for(j=0;j<32;j=j+1) words[j]=16'hf000;
                words[0]=16'h2000; words[1]=16'h3000; words[2]=16'hc000; words[3]=16'h9000;
                // Keep the recovery image's timing configuration for the echo fixture.
                load_image(0,0,16'h789a,0);
                target_sda_low=1; release_target=(i==0); admission_seen=0;
                recovery_rises=0; recovery_falls=0; recovery_stops=0; recovery_captures=0;
                recovery_monitor=1; stall_response=(i==0);
                transact(8'h21,0,2048,0); stall_response=0;
                transact(0,0,1,0);
                if(i==0) begin
                    check(response[15:0]==16'h789a && response[20] && !response[21] && !response[25],"SPI recovery activates tagged successor while SCK stopped");
                    check(recovery_rises==9 && recovery_falls==9 && recovery_stops==1 && recovery_captures==1,"SPI recovery completes nine clocks and STOP");
                    transact(8'h31,0,0,0); check(response[7:0]==1,"recovery success diagnostic preserved");
                    transact(8'h30,0,8'h5e,0); transact(8'h31,0,0,0);
                    check(response[7:0]==8'h5e,"recovery successor functional through SPI");
                end else begin
                    check(response[24] && !response[21],"pending update visible before recovery deadline");
                    transact(0,0,1,0);
                    check(response[25] && response[21] && !response[20] && response[15:0]==16'h6789,"failed recovery exposes old tag invalid with timeout");
                    check(recovery_rises==9 && recovery_falls==9 && recovery_stops==0 && recovery_captures==0,"failed recovery never captures boundary");
                    transact(8'h31,0,0,0); check(response[7:0]==0,"recovery failure diagnostic preserved");
                end
                recovery_monitor=0;
                transact(8'h30,1,8'hf2,0); transact(8'h31,1,0,0);
                check(response[7:0]==8'hf2,"peer survives SPI recovery outcome");
                transact(1,0,0,0);
                if(i==1) check(!pads[0],"controller reset leaves target fault intact");
                target_sda_low=0;
            end
        end
        // Global reset during a partial frame, then a new command.
        select_bus(); for(j=63;j>40;j=j-1) serial_bit(packet[j],sampled);
        reset_n=0; #1; check(!oe,"reset disables MISO");
        cs=1; sck=0; #80; reset_n=1; #80;
        transact(0,1,0,0); check(response[31:0]==0,"global reset clears both channels");
        $display("PASS spi_host DEPTH=%0d USE_LATCHES=%0d checks=%0d transactions=%0d commands=%0d",DEPTH,USE_LATCHES,checks,transactions,commands);
        $finish;
    end
    initial begin #100000000; $fatal(1,"test timeout"); end
endmodule
