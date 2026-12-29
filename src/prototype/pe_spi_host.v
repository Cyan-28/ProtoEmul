`timescale 1ns/1ps
// Fixed-frame command decoder. The core resolves every offer on this same edge.
// See docs/gpt-spi-host-handoff.md for the provisional host wire contract.
module pe_spi_host #(
    parameter integer DEPTH=32, IW=$clog2(DEPTH+5),
    parameter integer EXTENDED=0, FIFO_DEPTH=4, FW=$clog2(FIFO_DEPTH)+1
) (
    input wire clk_i, reset_n_i, command_i,
    input wire [63:0] request_i, output reg [63:0] response_o,
    output reg [1:0] channel_reset_n_o, execution_enable_o,
    output reg load_command_o,
    output wire channel_o, bank_o, output wire [1:0] operation_o,
    output wire [IW-1:0] index_o,
    output wire [15:0] data_o, tag_o, crc_o,
    input wire load_accept_i, load_reject_i, load_retry_i,
    output reg [1:0] commit_o, tx_push_o, rx_pop_o,
    output wire [31:0] timeout_o, output wire [3:0] flush_o, output wire keep_o,
    output wire [15:0] tx_data_o,
    input wire [1:0] commit_accept_i, commit_reject_i,
    input wire [1:0] tx_accept_i, tx_retry_i, rx_accept_i, rx_retry_i,
    input wire [15:0] rx_data_i,
    input wire [1:0] active_bank_i, ready_i, valid_i, error_i, seq_fault_i,
    input wire [1:0] runtime_active_i, rx_overflow_i,
    input wire [1:0] second_i,
    input wire [11:0] pc_i, input wire [2*FW-1:0] tx_count_i,
    input wire [2*FW-1:0] rx_count_i, input wire [31:0] resident_tag_i,
    input wire [1:0] update_pending_i, timeout_i,
    // Packet line engine settings; the word travels on data_o.
    output reg [1:0] tx_clear_o,      // discard bytes not yet sent, extended core only
    output reg line_config_o, output wire [3:0] line_index_o,
    input wire line_config_accept_i, input wire [7:0] line_status_i,
    // Later bytes of a multiple read, sent to the transport's response register.
    output wire append_o, append_flushed_o, output wire [7:0] append_data_o,
    // Long queues only.
    output wire tx_hide_o, output reg [1:0] tx_show_o,
    input wire [1:0] tx_start_i, input wire [5:0] rx_ready_i
);
    localparam integer LONG=(FIFO_DEPTH>64);
    localparam [7:0] OK=0, BAD_COMMAND=1, REJECTED=2, RETRY_FLUSH=3,
                     WOULD_BLOCK=4, RETRY_LOAD=5, CHANNEL_RESET=6;
    wire [7:0] opcode=request_i[47:40], select_byte=request_i[39:32];
    wire [31:0] arg=request_i[31:0];
    wire ch=select_byte[0];
    reg legal;
    reg [1:0] timeout_seen_q;
    // Commands 34-37 write and 38-3b read 1 to 4 bytes, one a clock starting with the
    // command itself. The transport holds the request until well after the last one.
    // A program change can empty the queue in between. The rest is then dropped, so a write
    // looks as if it came just before the change, and a read just after it.
    reg [1:0] left_q;
    // 3c-3f write like 34-37, but the program does not see the bytes until 33 or an ordinary write.
    wire hidden=(LONG!=0) && opcode[7:2]==6'b001111;
    wire multiple=EXTENDED!=0 && opcode[7:4]==4'h3 && (opcode[3:2]==2'b01 || opcode[3:2]==2'b10 || hidden);
    wire reading=opcode[3] && !hidden;
    assign tx_hide_o=hidden;
    wire later=left_q!=0;
    wire [1:0] byte_select=later ? left_q-2'd1 : (multiple ? opcode[1:0] : 2'd0);
    wire space,stored;
    generate if (LONG!=0) begin: long_queues
        assign space=tx_start_i[ch];
        assign stored=rx_ready_i[ch*3 +: 3] > {1'b0,opcode[1:0]};
    end else begin: short_queues
        assign space=FIFO_DEPTH-{{(32-FW){1'b0}},tx_count_i[ch*FW +: FW]} > {30'b0,opcode[1:0]};
        assign stored={{(32-FW){1'b0}},rx_count_i[ch*FW +: FW]} > {30'b0,opcode[1:0]};
    end endgenerate
    // The first status words have room for six bits, so there 63 means that or more. Page 3 has it all.
    wire [15:0] tx_full_level={{(16-FW){1'b0}},tx_count_i[ch*FW +: FW]};
    wire [15:0] rx_full_level={{(16-FW){1'b0}},rx_count_i[ch*FW +: FW]};
    wire [5:0] tx_level=tx_full_level[5:0] | {6{|tx_full_level[15:6]}};
    wire [5:0] rx_level=rx_full_level[5:0] | {6{|rx_full_level[15:6]}};
    wire flushed=reading ? rx_retry_i[ch] : tx_retry_i[ch];
    // Checked while the request waits its one clock for command_i, to shorten the command itself.
    reg legal_q;
    always @(posedge clk_i or negedge reset_n_i)
        if (!reset_n_i) legal_q<=0; else legal_q<=legal;
    wire enabled_command=command_i && legal_q;
    wire control_write=enabled_command && opcode==8'h01;
    reg [7:0] result;
    reg [31:0] payload;
    assign channel_o=ch;
    assign bank_o=select_byte[1];
    assign operation_o=opcode[1:0];
    assign index_o=arg[16 +: IW];
    assign data_o=arg[15:0];
    assign tag_o=arg[31:16];
    assign crc_o=arg[15:0];
    assign timeout_o={2{arg[15:0]}};
    assign flush_o={2{arg[17:16]}};
    assign keep_o=arg[18];
    assign line_index_o=arg[19:16];
    assign tx_data_o={2{arg[byte_select*8 +: 8]}};
    assign append_o=later && reading;
    assign append_flushed_o=rx_retry_i[ch];
    assign append_data_o=rx_data_i[ch*8 +: 8];
    always @* begin
        legal=request_i[63:56]==8'ha5 && select_byte[7:2]==0;
        case(opcode)
            8'h00: legal=legal && arg<=((LONG!=0) ? 3 : (EXTENDED!=0) ? 2 : 1);
            8'h12,8'h13,8'h31: legal=legal && arg==0;
            8'h01: legal=legal && arg[31:2]==0 && (!arg[1] || arg[0]);
            8'h10: begin end
            8'h11: legal=legal && arg[31:24]==0 && arg[23:16] < DEPTH+4;
            8'h20,8'h21: legal=legal && arg[31:19]==0 && arg[15:0]!=0;
            8'h30: legal=legal && arg[31:8]==0;
            8'h32: legal=legal && EXTENDED!=0 && arg==0;
            8'h33: legal=legal && LONG!=0 && arg==0;
            8'h34,8'h3c: legal=legal && EXTENDED!=0 && arg[31:8]==0;
            8'h35,8'h3d: legal=legal && EXTENDED!=0 && arg[31:16]==0;
            8'h36,8'h3e: legal=legal && EXTENDED!=0 && arg[31:24]==0;
            8'h37,8'h3f: legal=legal && EXTENDED!=0;
            8'h38,8'h39,8'h3a,8'h3b: legal=legal && EXTENDED!=0 && arg==0;
            8'h40: legal=legal && EXTENDED!=0 && arg[31:20]==0;
            default: legal=0;
        endcase
        if (opcode[7:2]==6'b001111) legal=legal && LONG!=0;
        if (opcode < 8'h10 || opcode > 8'h13) legal=legal && !select_byte[1];
    end
    // The queue is cleared a clock after the command. In the same clock, the command would decide
    // whether the program may take a byte, a long path. The next command is many clocks away.
    reg [1:0] clear_offer,show_offer;
    // Offers must not depend on acknowledgements from the core.
    always @* begin
        load_command_o=0; commit_o=0; tx_push_o=0; rx_pop_o=0;
        clear_offer=0; show_offer=0;
        line_config_o=enabled_command && opcode==8'h40;
        if (enabled_command && channel_reset_n_o[ch]) begin
            case(opcode)
                8'h10,8'h11,8'h12,8'h13: load_command_o=1;
                8'h20,8'h21: commit_o[ch]=1;
                8'h30: tx_push_o[ch]=1;
                8'h31: rx_pop_o[ch]=1;
                8'h32: clear_offer[ch]=1;
                8'h33: show_offer[ch]=1;
                8'h34,8'h35,8'h36,8'h37: tx_push_o[ch]=space;
                8'h3c,8'h3d,8'h3e,8'h3f: tx_push_o[ch]=hidden && space;
                8'h38,8'h39,8'h3a,8'h3b: rx_pop_o[ch]=stored;
                default: begin end
            endcase
        end
        if (later) begin
            if (reading) rx_pop_o[ch]=1;
            else tx_push_o[ch]=1;
        end
    end
    always @* begin
        result=BAD_COMMAND; payload=0;
        if (enabled_command) begin
            result=OK;
            if (opcode==8'h00) begin
                payload[0]=channel_reset_n_o[ch]; payload[1]=execution_enable_o[ch];
                payload[2]=active_bank_i[ch]; payload[3]=ready_i[ch];
                payload[4]=valid_i[ch]; payload[5]=error_i[ch];
                payload[6]=seq_fault_i[ch]; payload[7]=rx_overflow_i[ch];
                payload[8]=runtime_active_i[ch]; payload[14:9]=pc_i[ch*6 +: 6];
                payload[19:15]=tx_level[4:0];
                if(EXTENDED!=0) payload[21:20]={tx_level[5],second_i[ch]};
                if(arg==1) begin
                    payload=0;
                    payload[15:0]=resident_tag_i[ch*16 +: 16];
                    payload[18:16]=rx_level[2:0];
                    payload[19]=active_bank_i[ch]; payload[20]=valid_i[ch];
                    payload[21]=error_i[ch]; payload[22]=channel_reset_n_o[ch];
                    payload[23]=execution_enable_o[ch]; payload[24]=update_pending_i[ch];
                    payload[25]=timeout_seen_q[ch];
                    if(EXTENDED!=0) payload[28:26]=rx_level[5:3];
                end else if(arg==2) begin
                    payload=0;
                    payload[5:0]=rx_level;
                    payload[13:8]=tx_level;
                    payload[16]=line_status_i[ch*4]; payload[20:18]=line_status_i[ch*4+1 +: 3];
                end else if(LONG!=0 && arg==3) payload={rx_full_level,tx_full_level};
            end else if (opcode==8'h01) result=OK;
            else if (opcode==8'h40) result=line_config_accept_i ? OK : REJECTED;
            else if (!channel_reset_n_o[ch]) result=CHANNEL_RESET;
            else case(opcode)
                8'h10,8'h11,8'h12,8'h13: begin
                    if (load_accept_i) result=OK;
                    else if (load_retry_i) result=RETRY_LOAD;
                    else result=REJECTED;
                end
                8'h20,8'h21: begin
                    if (!commit_accept_i[ch]) result=REJECTED;
                end
                8'h30,8'h34,8'h35,8'h36,8'h37,8'h3c,8'h3d,8'h3e,8'h3f: begin
                    if (tx_retry_i[ch]) result=RETRY_FLUSH;
                    else if (!tx_accept_i[ch]) result=WOULD_BLOCK;
                end
                8'h31,8'h38,8'h39,8'h3a,8'h3b: begin
                    if (rx_retry_i[ch]) result=RETRY_FLUSH;
                    else if (!rx_accept_i[ch]) result=WOULD_BLOCK;
                    else payload[7:0]=rx_data_i[ch*8 +: 8];
                end
                8'h32,8'h33: result=OK;
                default: result=BAD_COMMAND;
            endcase
        end
        response_o={8'h5a,request_i[55:48],result,opcode,payload};
    end
    always @(posedge clk_i or negedge reset_n_i) begin
        if (!reset_n_i) begin
            channel_reset_n_o<=0; execution_enable_o<=0; timeout_seen_q<=0; left_q<=0; tx_clear_o<=0; tx_show_o<=0;
        end else begin
            tx_clear_o<=clear_offer; tx_show_o<=show_offer;
            if (later) left_q<=flushed ? 2'd0 : byte_select;
            else if (multiple && (tx_accept_i[ch] || rx_accept_i[ch])) left_q<=opcode[1:0];
            timeout_seen_q <= (timeout_seen_q | timeout_i) & channel_reset_n_o;
            if(control_write) begin
                channel_reset_n_o[ch]<=arg[0]; execution_enable_o[ch]<=arg[1];
                if(!arg[0]) timeout_seen_q[ch]<=0;
            end
            if(|(commit_o & commit_accept_i)) timeout_seen_q[ch]<=0;  // it describes the latest update
            // Register the enable on admission. No execution before the commit edge;
            // rejected/malformed/reset-held commands cannot change either channel.
            if(commit_o[ch] && opcode==8'h21 && commit_accept_i[ch])
                execution_enable_o[ch]<=1;
        end
    end
endmodule
