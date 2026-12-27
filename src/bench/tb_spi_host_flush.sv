`timescale 1ns/1ps
// Wire transport + real queue/flush arbiter; completion is supplied by the bench.
// Whole activation and loading are exercised separately by tb_spi_host.
module tb_spi_host_flush;
    reg clk=0, reset_n=0, cs=1, sck=0, mosi=0;
    always #5 clk=~clk;
    wire miso,oe,command;
    wire [63:0] request,response;
    wire [1:0] local_reset,enable,tx_push,rx_pop,tx_accept,tx_retry,rx_accept,rx_retry;
    wire [15:0] tx_data,rx_data;
    wire [5:0] tx_count,rx_count;
    reg [1:0] commit=0,policy=0,program_push=0;
    reg [15:0] program_data=0;
    reg flush_on_offer=0;
    wire [1:0] success={1'b0,flush_on_offer && (tx_push[0] || rx_pop[0])};
    reg load_accept=0,load_retry=0;
    integer checks=0,exchanges=0;
    reg [63:0] received;
    pe_spi_transport transport (
        .clk_i(clk),.reset_n_i(reset_n),.cs_n_i(cs),.sck_i(sck),.mosi_i(mosi),
        .miso_o(miso),.miso_oe_o(oe),.command_o(command),.request_o(request),.response_i(response)
    );
    pe_spi_host host (.keep_o(), .second_i(2'b0), 
        .clk_i(clk),.reset_n_i(reset_n),.command_i(command),.request_i(request),.response_o(response),
        .channel_reset_n_o(local_reset),.execution_enable_o(enable),
        .load_accept_i(load_accept),.load_reject_i(!load_accept&&!load_retry),.load_retry_i(load_retry),
        .tx_push_o(tx_push),.rx_pop_o(rx_pop),.tx_data_o(tx_data),
        .commit_accept_i(2'b0),.commit_reject_i(2'b11),
        .tx_accept_i(tx_accept),.tx_retry_i(tx_retry),.rx_accept_i(rx_accept),.rx_retry_i(rx_retry),.rx_data_i(rx_data),
        .active_bank_i(2'b0),.ready_i(2'b0),.valid_i(2'b0),.error_i(2'b0),.seq_fault_i(2'b0),
        .runtime_active_i(2'b0),.rx_overflow_i(2'b0),.pc_i(12'b0),.tx_count_i(tx_count),
        .rx_count_i(rx_count),.resident_tag_i(32'b0),.update_pending_i(2'b0),.timeout_i(2'b0)
    );
    genvar g;
    generate for(g=0;g<2;g=g+1) begin:q
        pe_channel_queues queues (.cancel_i(1'b0), 
            .clk_i(clk),.reset_n_i(reset_n && local_reset[g]),
            .commit_accept_i(commit[g]),.commit_flush_i(policy),
            .activation_success_i(success[g]),.activation_abort_i(1'b0),
            .host_tx_push_i(tx_push[g]),.host_tx_data_i(tx_data[g*8 +: 8]),
            .host_tx_accept_o(tx_accept[g]),.host_tx_retry_flush_o(tx_retry[g]),
            .host_rx_pop_i(rx_pop[g]),.host_rx_data_o(rx_data[g*8 +: 8]),
            .host_rx_accept_o(rx_accept[g]),.host_rx_retry_flush_o(rx_retry[g]),
            .program_allow_i(1'b1),.program_tx_pop_i(1'b0),
            .program_rx_push_i(program_push[g]),.program_rx_data_i(program_data[g*8 +: 8]),
            .tx_count_o(tx_count[g*3 +: 3]),.rx_count_o(rx_count[g*3 +: 3])
        );
    end endgenerate
    task check(input bit condition,input string message);
        begin checks=checks+1; if(!condition) $fatal(1,"%s",message); end
    endtask
    task serial_bit(input bit value,output bit sampled);
        begin mosi=value; #43; sck=1; #1; sampled=miso; #42; sck=0; end
    endtask
    task exchange(input [7:0] op,sel,input [31:0] arg,input [7:0] result,input [31:0] payload);
        reg [63:0] packet;
        bit sampled;
        integer i;
        begin
            packet={8'ha5,exchanges[7:0],op,sel,arg}; received=0;
            #47; cs=0; #40;
            for(i=63;i>=0;i=i-1) serial_bit(packet[i],sampled);
            for(i=0;i<8;i=i+1) serial_bit(0,sampled);
            for(i=0;i<64;i=i+1) begin serial_bit(0,sampled); received={received[62:0],sampled}; end
            #40; cs=1; #60;
            check(received=={8'h5a,exchanges[7:0],result,op,payload},"queue response including flush retry is exact");
            exchanges=exchanges+1;
        end
    endtask
    task fill_rx;
        begin
            @(negedge clk); program_push=3; program_data=16'hb7a6;
            @(negedge clk); program_push=0;
        end
    endtask
    task arm(input [1:0] frozen);
        begin
            @(negedge clk); commit=1; policy=frozen;
            @(negedge clk); commit=0; policy=0; flush_on_offer=1;
        end
    endtask
    initial begin
        #33; reset_n=1; #80;
        exchange(1,0,1,0,0); exchange(1,1,1,0,0);
        fill_rx();
        exchange(8'h30,0,8'h11,0,0); exchange(8'h30,1,8'h22,0,0);
        arm(3); exchange(8'h30,0,8'h33,3,0); flush_on_offer=0;
        check(tx_count[2:0]==0 && rx_count[2:0]==0,"TX flush collision has no enqueue and flushes frozen queues");
        check(tx_count[5:3]==1 && rx_count[5:3]==1,"flush leaves peer queues intact");
        exchange(8'h30,0,8'h33,0,0);
        exchange(8'h31,0,0,4,0); exchange(8'h31,1,0,0,8'hb7);
        fill_rx(); arm(2); exchange(8'h31,0,0,3,0); flush_on_offer=0;
        check(rx_count[2:0]==0 && tx_count[2:0]==1,"RX flush collision returns no data and preserves TX");
        exchange(8'h31,0,0,4,0); exchange(8'h31,1,0,0,8'hb7);
        fill_rx(); arm(1); exchange(8'h31,0,0,0,8'ha6); flush_on_offer=0;
        check(tx_count[2:0]==0 && rx_count[2:0]==0,"unaffected RX accepted on TX flush edge");
        // No pending commit: a later success pulse must not apply the old policy.
        fill_rx(); flush_on_offer=1; exchange(8'h31,0,0,0,8'ha6); flush_on_offer=0;
        load_retry=1; exchange(8'h10,2,32'h12345678,5,0);
        load_retry=0; load_accept=1; exchange(8'h10,2,32'h12345678,0,0);
        load_accept=0; exchange(8'h10,2,32'h12345678,2,0);
        $display("PASS spi_host_flush checks=%0d exchanges=%0d",checks,exchanges);
        $finish;
    end
    initial begin #10000000; $fatal(1,"test timeout"); end
endmodule
