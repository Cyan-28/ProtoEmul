`timescale 1ns/1ps
// Cross-language CRC/admission check. Store acceptance is a test stub; storage,
// activation and execution are covered by their separate integration benches.
module tb_host_image;
    parameter integer DEPTH=16, CONFIG_WORDS=4;
    localparam integer N=DEPTH+CONFIG_WORDS, IW=$clog2(N+1), CASES=8;
    reg clk=0, reset_n=0, command=0, channel=0, bank=0, active_bank=1;
    reg blocked=0, pending=0;
    reg [1:0] op=0;
    reg [IW-1:0] index=0;
    reg [15:0] data=0, tag=0, expected_crc=0;
    wire [1:0] accept, reject, retry, write_valid, ready, failed;
    wire [IW-1:0] count[0:1];
    wire [15:0] crc[0:1];
    reg [15:0] vectors[0:CASES*(N+4)-1];
    reg [15:0] saved_crc;
    reg [IW-1:0] saved_count;
    integer checks=0, image_number, fault, base, i;
    string vector_path;
    always #5 clk=~clk;
    genvar g;
    generate for(g=0;g<2;g=g+1) begin: loaders
        pe_image_loader #(.CHANNEL_ID(g),.IMAGE_WORDS(N)) loader (.cancel_i(1'b0), .second_running_i(1'b0), .halves_match_o(), 
            .clk_i(clk),.reset_n_i(reset_n),.active_bank_i(active_bank),
            .staging_locked_i(1'b0),.commit_accept_i(1'b0),.store_pending_i(pending),
            .command_i(command && channel==g),.operation_i(op),.command_bank_i(bank),
            .word_index_i(index),.word_data_i(data),.image_tag_i(tag),.expected_crc_i(expected_crc),
            .command_accept_o(accept[g]),.command_reject_o(reject[g]),.command_retry_o(retry[g]),
            .write_valid_o(write_valid[g]),.write_index_o(),.write_data_o(),
            .write_accept_i(write_valid[g] && !blocked),.image_ready_o(ready[g]),.ready_tag_o(),
            .resident_valid_o(),.resident_tag_o(),.bank_valid_o(),.loading_o(),
            .failed_o(failed[g]),.words_accepted_o(count[g]),.crc_o(crc[g])
        );
    end endgenerate
    task check(input bit ok, input string message);
        begin
            checks++;
            if(!ok) $fatal(1,"host_image D=%0d C=%0d image=%0d fault=%0d: %s",
                DEPTH,CONFIG_WORDS,image_number,fault,message);
        end
    endtask
    // Sample handshake before the accepting edge; state checks follow the edge.
    task request(input [1:0] operation, input integer outcome);
        begin
            @(negedge clk); op=operation; command=1; #1;
            check({accept[channel],retry[channel],reject[channel]} ===
                ((outcome==0)?3'b100:(outcome==1)?3'b010:3'b001),"command outcome");
            check({accept[!channel],retry[!channel],reject[!channel]}===3'b000,"peer command isolation");
            @(posedge clk); #1;
            @(negedge clk); command=0;
        end
    endtask
    initial begin
        if(!$value$plusargs("vectors=%s",vector_path)) $fatal(1,"missing +vectors");
        $readmemh(vector_path,vectors);
        for(image_number=0;image_number<CASES;image_number++) begin
            base=image_number*(N+4);
            for(fault=0;fault<7;fault++) begin
                @(negedge clk); reset_n=0; command=0; pending=0; blocked=0;
                channel=vectors[base][0] ^ (fault==5);
                bank=vectors[base+1][0] ^ (fault==4); active_bank=!bank;
                tag=vectors[base+2] ^ ((fault==3)?16'h1:16'h0);
                expected_crc=vectors[base+3] ^ ((fault==2)?16'h1:16'h0);
                repeat(2) @(negedge clk);
                reset_n=1;
                request(0,0);
                for(i=0;i<N;i++) begin
                    index=i; data=vectors[base+4+i];
                    if((fault==1 && i==0) || (fault==6 && i==N-1)) data=data ^ 16'h1;
                    // A blocked offer must not enter the checksum twice.
                    if(i==N/2) begin
                        saved_crc=crc[channel]; saved_count=count[channel]; blocked=1;
                        request(1,1);
                        check(crc[channel]===saved_crc && count[channel]===saved_count,"retry changes CRC/count");
                        blocked=0;
                    end
                    request(1,0);
                end
                if(fault==0) begin
                    check(crc[channel]===expected_crc,"software CRC equals RTL");
                    pending=1; request(2,1);
                    check(!ready[channel],"pending write cannot finish");
                    pending=0; request(2,0);
                    check(ready[channel] && !failed[channel],"valid packed image ready");
                end else begin
                    request(2,2);
                    check(!ready[channel] && failed[channel],"corrupt envelope rejected");
                end
            end
        end
        $display("PASS host_image DEPTH=%0d CONFIG_WORDS=%0d checks=%0d valid=8 rejected=48",DEPTH,CONFIG_WORDS,checks);
        $finish;
    end
    initial begin #1000000; $fatal(1,"host image watchdog"); end
endmodule
