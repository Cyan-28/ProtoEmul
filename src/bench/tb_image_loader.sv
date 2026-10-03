`timescale 1ns/1ps
module tb_image_loader;
    parameter integer DEPTH=32, USE_LATCHES=1;
    localparam integer IW=$clog2(DEPTH+1);
    reg clk=0, reset_n=0;
    reg [1:0] local_n=3, commit=0, safe=0;
    reg command=0, channel=0, target=1, blocked=0;
    reg [1:0] op=0;
    reg [IW-1:0] index=0;
    reg [15:0] data=0, tag=0, expected_crc=0;
    reg [7:0] timeout_value=8;
    reg [4:0] fetch_addr[0:1];
    wire accept,reject,retry;
    wire [1:0] ca,cr,ready,loading,failed,bank,valid,error,init,success;
    wire [3:0] bank_valid;
    wire [15:0] crc[0:1],fetch[0:1];
    wire [IW-1:0] count[0:1];
    integer checks=0,i,c,bit_number,case_number;
    reg [15:0] saved_crc, payload_salt[0:1];
    pe_loader_fixture #(.DEPTH(DEPTH),.USE_LATCHES(USE_LATCHES)) dut (
        .clk_i(clk),.reset_n_i(reset_n),.channel_reset_n_i(local_n),
        .command_i(command),.command_channel_i(channel),.operation_i(op),.command_bank_i(target),
        .index_i(index),.data_i(data),.tag_i(tag),.crc_i(expected_crc),.write_block_i(blocked),
        .accept_o(accept),.reject_o(reject),.retry_o(retry),
        .commit_i(commit),.safe_i(safe),.timeout_i(timeout_value),.commit_accept_o(ca),.commit_reject_o(cr),
        .ready_o(ready),.loading_o(loading),.failed_o(failed),.bank_o(bank),.valid_o(valid),.error_o(error),
        .initialize_o(init),.success_o(success),.bank_valid_o(bank_valid),
        .crc_0_o(crc[0]),.crc_1_o(crc[1]),.count_0_o(count[0]),.count_1_o(count[1]),
        .fetch_addr_0_i(fetch_addr[0]),.fetch_addr_1_i(fetch_addr[1]),.fetch_0_o(fetch[0]),.fetch_1_o(fetch[1])
    );
    // Reference runs byte-at-a-time: xor each byte into the high remainder, then
    // polynomial division. DUT instead injects each original bit during shifts.
    function automatic [15:0] crc_ref(input [15:0] prior,input [15:0] word_value);
        reg [15:0] r;
        reg [7:0] octet;
        integer byte_index,b;
        begin
            r=prior;
            for(byte_index=1;byte_index>=0;byte_index--) begin
                octet=(word_value>>(8*byte_index)); r=r^{octet,8'b0};
                for(b=0;b<8;b++) r=r[15]?((r<<1)^16'h1021):(r<<1);
            end
            crc_ref=r;
        end
    endfunction
    function automatic [15:0] payload(input integer position,input [15:0] salt);
        payload=16'ha531 ^ (position*16'h0123) ^ salt;
    endfunction
    function automatic [15:0] image_crc(input integer ch,input bit bnk,input [15:0] image_tag,input [15:0] salt);
        reg [15:0] r;
        integer a;
        begin
            r=crc_ref(16'hffff,16'ha100|(ch<<1)|bnk);
            r=crc_ref(r,DEPTH); r=crc_ref(r,image_tag);
            for(a=0;a<DEPTH;a++) r=crc_ref(r,payload(a,salt));
            image_crc=r;
        end
    endfunction
    task check(input bit ok,input string message);
        begin checks++; if(!ok) $fatal(1,"image_loader D=%0d L=%0d: %s at %0t",DEPTH,USE_LATCHES,message,$time); end
    endtask
    task tick;
        begin
            #3;
            if(reset_n && command) check(({1'b0,accept}+{1'b0,reject}+{1'b0,retry})==1,"one command outcome");
            clk=1; #2; clk=0; #1;
        end
    endtask
    task send(input integer ch,input [1:0] operation,input bit bnk,input integer address,input [15:0] value,input integer outcome);
        begin
            command=1; channel=ch; op=operation; target=bnk; index=address; data=value; #1;
            check(accept==(outcome==0) && reject==(outcome==1) && retry==(outcome==2),"expected command outcome");
            tick; command=0;
        end
    endtask
    task reset_all;
        begin
            reset_n=0; local_n=3; command=0; commit=0; safe=0; blocked=0; timeout_value=8;
            fetch_addr[0]=0; fetch_addr[1]=0; tick; reset_n=1; #1;
            check(bank_valid==0 && ready==0 && valid==0,"reset invalidates all images");
        end
    endtask
    task start_image(input integer ch,input [15:0] image_tag,input [15:0] salt,input [15:0] crc_xor);
        begin tag=image_tag; expected_crc=image_crc(ch,!bank[ch],image_tag,salt)^crc_xor;
            send(ch,0,!bank[ch],0,0,0);
            check(loading[ch] && !ready[ch] && count[ch]==0 && !failed[ch],"begin resets transfer state");
        end
    endtask
    task fill_image(input integer ch,input [15:0] salt);
        begin for(integer a=0;a<DEPTH;a++) send(ch,1,!bank[ch],a,payload(a,salt),0); end
    endtask
    task finish_image(input integer ch);
        begin
            // Immediate FINISH after final write must wait one pipeline edge.
            send(ch,2,!bank[ch],0,0,2);
            check(!ready[ch],"not ready before store drains");
            send(ch,2,!bank[ch],0,0,0);
            check(ready[ch] && !loading[ch] && bank_valid[2*ch+!bank[ch]],"complete validated bank ready");
        end
    endtask
    task activate(input integer ch);
        begin
            safe[ch]=1; commit[ch]=1; #1; check(ca[ch],"validated image admits commit");
            tick; commit=0; safe=0;
            check(!ready[ch],"commit consumes readiness");
            tick; check(init[ch],"promotion followed by initialization");
            tick; check(success[ch],"resident loader metadata passes selection/tag check");
            tick; check(valid[ch] && !error[ch],"loaded program active");
        end
    endtask
    initial begin
        reset_all; commit=3; #1; check(cr==3 && ca==0,"unloaded commits rejected"); tick; commit=0;
        // Both channels interleave a complete stream with independent CRC state.
        payload_salt[0]=16'h0011; payload_salt[1]=16'h0022;
        start_image(0,16'h100,payload_salt[0],0); start_image(1,16'h101,payload_salt[1],0);
        for(i=0;i<DEPTH;i++) for(c=0;c<2;c++) begin
            if(i%3==0) begin
                saved_crc=crc[c]; blocked=1;
                send(c,1,1,i,16'hbad,2);
                check(count[c]==i && crc[c]==saved_crc && loading[c],"rejected store admission does not advance CRC/count"); blocked=0;
            end
            // BEGIN's expected CRC/tag are frozen against all later changes.
            tag=16'hdead; expected_crc=0;
            send(c,1,1,i,payload(i,payload_salt[c]),0);
        end
        // Channel 0's final write already settled while channel 1 accepted its own.
        send(0,2,1,0,0,0); send(1,2,1,0,0,0);
        check(ready==3,"both images independently ready");
        activate(0); activate(1);
        for(i=0;i<DEPTH;i++) begin fetch_addr[0]=i; fetch_addr[1]=i; #1;
            check(fetch[0]==payload(i,payload_salt[0]) && fetch[1]==payload(i,payload_salt[1]),"every accepted program word selected correctly");
        end

        // Successful live replacement preserves peer program and marks only the
        // newly transferred bank ready (old resident validity is not readiness).
        start_image(0,16'h200,16'h44,0); fill_image(0,16'h44); finish_image(0);
        activate(0); check(!ready[0] && bank_valid[1:0]==3,"old valid image cannot implicitly recommit");
        fetch_addr[0]=0; fetch_addr[1]=0; #1;
        check(fetch[0]==payload(0,16'h44) && fetch[1]==payload(0,16'h22),"live image changed only addressed channel");

        // Malformed, truncated, reordered, duplicate and overlong streams never
        // gain readiness. Each requires a new BEGIN, not repair of live inputs.
        for(case_number=0;case_number<8;case_number++) begin
            start_image(0,16'h300,16'h55,0);
            case(case_number)
                0: send(0,2,!bank[0],0,0,1); // short
                1: send(0,1,!bank[0],1,payload(1,16'h55),1); // skipped first
                2: begin send(0,1,!bank[0],0,payload(0,16'h55),0); send(0,1,!bank[0],0,payload(0,16'h55),1); end
                3: send(0,1,bank[0],0,payload(0,16'h55),1); // wrong target
                4: begin fill_image(0,16'h55); send(0,1,!bank[0],DEPTH,0,1); end
                5: begin fill_image(0,16'h55); finish_image(0); send(0,1,!bank[0],DEPTH,0,1); end
                6: begin send(0,3,!bank[0],0,0,0); send(0,2,!bank[0],0,0,1); end
                7: begin send(0,1,!bank[0],0,16'hffff,0); start_image(0,16'h301,16'h55,0); send(0,2,!bank[0],0,0,1); end
            endcase
            check(!ready[0] && !loading[0] && failed[0],"malformed stream invalidates pending image");
            commit=1; #1; check(cr[0] && !ca[0],"malformed image cannot drain/commit"); tick; commit=0;
            check(fetch[1]==payload(0,16'h22) && valid[1],"malformed peer transfer contained");
        end

        // Every single-bit corruption in every payload position is rejected.
        for(i=0;i<DEPTH;i++) for(bit_number=0;bit_number<16;bit_number++) begin
            start_image(0,16'h400,16'h66,0);
            for(integer a=0;a<DEPTH;a++)
                send(0,1,!bank[0],a,payload(a,16'h66) ^ ((a==i)?(16'b1<<bit_number):0),0);
            send(0,2,!bank[0],0,0,1);
            check(!ready[0] && failed[0],"payload bit corruption rejected");
        end
        // Wrong expected checksum and wrong metadata association.
        for(case_number=0;case_number<4;case_number++) begin
            tag=16'h500;
            case(case_number)
                0: expected_crc=image_crc(0,!bank[0],tag,16'h77)^1;
                1: expected_crc=image_crc(1,!bank[0],tag,16'h77);
                2: expected_crc=image_crc(0,bank[0],tag,16'h77);
                3: expected_crc=image_crc(0,!bank[0],tag^1,16'h77);
            endcase
            send(0,0,!bank[0],0,0,0); fill_image(0,16'h77); send(0,2,!bank[0],0,0,1);
            check(!ready[0] && failed[0],"checksum binds channel, bank and tag");
        end

        // Commit wins same-edge abort, and locked malformed commands cannot
        // invalidate the promoted bank's resident checks.
        start_image(0,16'h600,16'h88,0); fill_image(0,16'h88); finish_image(0);
        safe[0]=1; commit[0]=1; send(0,3,!bank[0],0,0,1); commit=0; safe=0;
        check(!ready[0] && !failed[0],"commit consumes ready without poisoning metadata");
        send(0,0,!bank[0],0,0,1); send(0,1,!bank[0],0,0,1); send(0,2,!bank[0],0,0,1);
        check(valid[0] && !error[0],"locked host interference cannot break activation");

        // Start-over invalidates a formerly ready image until the new full stream
        // completes, and explicit abort discards transfer readiness.
        start_image(0,16'h700,16'h99,0); fill_image(0,16'h99); finish_image(0);
        start_image(0,16'h701,16'haa,0); check(!ready[0],"new BEGIN invalidates old staging image");
        send(0,3,!bank[0],0,0,0); check(!loading[0] && !ready[0] && !failed[0],"explicit abort clears pending transaction");

        // Real local reset invalidates BOTH image metadata slots and cancels its
        // transfer, while peer loading and activation remain possible.
        start_image(0,16'h800,16'hbb,0); send(0,1,!bank[0],0,payload(0,16'hbb),0);
        local_n[0]=0; #1;
        check(bank_valid[1:0]==0 && !ready[0] && !loading[0] && !valid[0],"local reset clears bank validity and partial progress");
        start_image(1,16'h801,16'hcc,0); fill_image(1,16'hcc); finish_image(1); activate(1);
        local_n[0]=1; commit=1; #1; check(cr[0] && !ca[0],"reset cannot reuse persistent memory as valid image"); tick; commit=0;
        start_image(0,16'h802,16'hdd,0); fill_image(0,16'hdd); finish_image(0); activate(0);
        fetch_addr[0]=0; fetch_addr[1]=0; #1;
        check(fetch[0]==payload(0,16'hdd) && fetch[1]==payload(0,16'hcc),"fresh image recovery preserves peer");
        $display("PASS image_loader DEPTH=%0d USE_LATCHES=%0d checks=%0d: real writes, CRC, malformed streams, interleaving, activation and reset",DEPTH,USE_LATCHES,checks);
        $finish;
    end
endmodule
