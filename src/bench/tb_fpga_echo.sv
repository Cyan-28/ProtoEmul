`timescale 1ns/1ps
module tb_fpga_echo;
    parameter integer FIFO_DEPTH=4;
    localparam integer BURST=48*FIFO_DEPTH+16;
    reg clk=0,reset_n=1;
    reg [1:0] local_n=3,rx=3;
    wire [1:0] tx,ready,activity,error;
    wire reset_probe;
    wire [1:0] raw_reset={2{reset_n}} & local_n;
    reg [7:0] expected[0:1][0:2047];
    integer head[0:1],tail[0:1],epoch[0:1],decoded[0:1];
    integer checks=0,peer_before;
    always #5 clk=~clk;
    // Fast but legal simulation periods: 8 and 13 system clocks per bit.
    pe_uart_echo_top #(.CLOCK_HZ(100000000),.BAUD_0(12500000),.BAUD_1(7692308),.FIFO_DEPTH(FIFO_DEPTH)) dut (
        .clk_i(clk),.reset_n_i(reset_n),.channel_reset_n_i(local_n),.uart_rx_i(rx),
        .uart_tx_o(tx),.ready_o(ready),.activity_o(activity),.error_o(error)
    );
    pe_reset_release reset_observer (.clk_i(clk),.asynchronous_reset_n_i(reset_n),.reset_n_o(reset_probe));
    task automatic check(input bit ok,input string message);
        begin checks++; if(!ok) $fatal(1,"fpga_echo D=%0d: %s at %0t",FIFO_DEPTH,message,$time); end
    endtask
    task automatic cycles(input integer n); repeat(n) @(negedge clk); endtask
    task automatic wait_ready(input integer ch);
        integer waited;
        begin #1; waited=0;
            while(!ready[ch]) begin cycles(1); waited++; if(waited>200) $fatal(1,"Echo did not acquire idle"); end
        end
    endtask
    task automatic wait_empty;
        integer waited;
        begin waited=0;
            while(head[0]!=tail[0] || head[1]!=tail[1]) begin
                cycles(1); waited++; if(waited>5000) $fatal(1,"Echo lost or delayed an expected byte");
            end
            cycles(20);
        end
    endtask
    task automatic send_byte(input integer ch,input [7:0] data,input bit stop_ok,input bit record_byte);
        integer b;
        begin
            b=(ch==0)?8:13;
            if(record_byte) begin expected[ch][tail[ch]%2048]=data; tail[ch]++; end
            rx[ch]=0; #(b*10);
            for(integer k=0;k<8;k++) begin rx[ch]=data[k]; #(b*10); end
            rx[ch]=stop_ok; #(b*10);
        end
    endtask
    task automatic decode(input integer ch);
        integer b,captured_epoch;
        reg [7:0] byte_value;
        begin b=(ch==0)?8:13;
            begin
                captured_epoch=epoch[ch]; byte_value=0;
                #(b*5);
                if(epoch[ch]==captured_epoch) check(tx[ch]===1'b0,"TX start bit midpoint");
                for(integer k=0;k<8;k++) begin #(b*10); byte_value[k]=tx[ch]; end
                #(b*10);
                if(epoch[ch]==captured_epoch) begin
                    check(tx[ch]===1'b1,"TX stop bit midpoint");
                    check(head[ch]<tail[ch],"no unsolicited echoed frame");
                    check(byte_value===expected[ch][head[ch]%2048],"echoed wire byte matches external stimulus in order");
                    head[ch]++; decoded[ch]++;
                end
            end
        end
    endtask
    always @(negedge raw_reset[0]) begin epoch[0]++; head[0]=tail[0]; end
    always @(negedge raw_reset[1]) begin epoch[1]++; head[1]=tail[1]; end
    // Constant event selects avoid Icarus aliasing the sensitivity of two
    // concurrent automatic tasks waiting on a variable bit select.
    initial forever begin @(negedge tx[0]); decode(0); end
    initial forever begin @(negedge tx[1]); decode(1); end
    initial begin
        for(integer ch=0;ch<2;ch++) begin head[ch]=0; tail[ch]=0; epoch[ch]=0; decoded[ch]=0; end
        #1; reset_n=0; #1;
        check(reset_probe==0 && tx==3 && ready==0 && error==0,"asynchronous reset forces idle-high outputs and clears status");
        cycles(2); reset_n=1; #1; check(!reset_probe,"reset does not release asynchronously");
        cycles(1); check(!reset_probe,"reset remains asserted after first release clock");
        cycles(1); check(reset_probe,"reset releases after second clock");
        wait_ready(0); wait_ready(1);
        // Size bursts to fill the TX FIFO and exercise bridge backpressure,
        // while leaving enough combined FIFO capacity for the finite burst.
        // Drain between bursts: the TX demo deliberately has inter-frame gaps.
        for(integer base=0;base<256;base+=BURST) begin
            fork
                begin @(negedge clk); #2; for(integer v=base;v<256 && v<base+BURST;v++) send_byte(0,v,1,1); end
                begin @(negedge clk); #7; for(integer v=base;v<256 && v<base+BURST;v++) send_byte(1,255-v,1,1); end
            join
            wait_empty; check(error==0,"two concurrent paced streams have no receive errors");
        end
        check(decoded[0]==256 && decoded[1]==256,"all payload values returned on both ports");
        // Reset port 0 in the middle of its frame using a pulse shorter than a
        // clock. Port 1 continues independently through a longer burst.
        peer_before=decoded[1];
        fork
            begin @(negedge clk); #2; send_byte(0,8'h45,1,1); end
            begin cycles(22); #1; local_n[0]=0; #1;
                check(tx[0] && !ready[0] && !error[0] && !activity[0],"short local reset immediately clears only its port");
                #1; local_n[0]=1;
            end
            begin @(negedge clk); #3; for(integer v=0;v<64;v++) send_byte(1,v^8'ha5,1,1); end
        join
        wait_empty; wait_ready(0); check(decoded[1]==peer_before+64 && !error[1],"peer wire sequence survives local reset");
        @(negedge clk); #2; send_byte(0,8'he7,1,1); wait_empty;
        // Bad framing lights a sticky port-local error; no malformed byte echoes.
        @(negedge clk); #2; send_byte(0,8'h39,0,0); cycles(4);
        check(error==1,"framing error is sticky and local"); rx[0]=1; wait_ready(0);
        @(negedge clk); #2; send_byte(0,8'h82,1,1); wait_empty; check(error[0],"good traffic does not clear sticky error");
        @(negedge clk); local_n[0]=0; #1; check(error==0 && tx[0],"local reset clears sticky error and restores idle TX");
        #1; local_n[0]=1; wait_ready(0);
        fork
            begin @(negedge clk); #2; send_byte(0,8'h24,1,1); end
            begin @(negedge clk); #4; send_byte(1,8'hdb,1,1); end
        join
        wait_empty;
        #1; reset_n=0; #1; check(tx==3 && ready==0 && activity==0 && error==0,"global reset clears both interfaces");
        $display("PASS fpga_echo DEPTH=%0d checks=%0d decoded=%0d/%0d: independent wire echoes, backpressure, reset release, peer isolation, sticky errors",FIFO_DEPTH,checks,decoded[0],decoded[1]);
        $finish;
    end
    initial begin #10000000; $fatal(1,"FPGA echo test timeout"); end
endmodule
