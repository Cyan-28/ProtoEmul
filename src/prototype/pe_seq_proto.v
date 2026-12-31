`timescale 1ns/1ps
// Experimental instruction encoding, not the final ISA. No protocol FSM here.
// EXTENDED adds compare-and-skip, condition and pin branches, timed pin waits, tentative queue access and
// the packet line instructions. With EXTENDED=0 all of those remain illegal.
module pe_seq_proto #(
    parameter integer PROGRAM_WORDS=16, EXTENDED=0, DECODED=0,
    parameter integer AW=(PROGRAM_WORDS>32) ? 6 : 5
) (
    input wire clk_i, reset_n_i, initialize_i, active_valid_i, enable_i,
    input wire execution_allowed_i,
    input wire [15:0] instruction_i,
    input wire [16:0] kind_i,      // with DECODED, pe_decode of instruction_i, from a register
    output wire [AW-1:0] address_o,
    output wire away_o,            // going to a jump target or skipping, if this retires
    output reg safe_o, pop_o, pin_o, launch_o,
    output reg push_o,
    output wire receive_only_o,
    output wire paired_o,
    output wire [3:0] pin_mask_o, pin_data_o, pin_oe_o,
    output wire [5:0] transfer_count_o,
    output wire [31:0] accumulator_o,
    input wire safe_accept_i, pop_accept_i, pin_accept_i, launch_accept_i,
    input wire [7:0] pop_data_i,
    input wire runtime_active_i,
    input wire push_accept_i, input_ready_i,
    input wire [3:0] input_levels_i,
    input wire [31:0] receive_data_i,
    input wire [15:0] period_i,
    output reg retire_o,
    output wire fault_o,
    output wire push_drop_o,
    output reg push_overflow_o,
    output wire [5:0] pc_o,
    // Extended operations. Every strobe below is one accepted instruction.
    output wire pop_tentative_o, push_tentative_o,
    output wire tx_keep_o, tx_rewind_o, rx_keep_o, rx_drop_o, timer_stop_o,
    input wire tx_packet_i, tx_any_i, rx_empty_i, rx_lost_i,
    input wire line_present_i, line_busy_i,
    output wire line_put_o, line_end_o, line_next_o, line_get_o,
    output wire line_end_crc_o,
    output wire [7:0] line_put_data_o,
    input wire line_put_ready_i, line_end_ready_i, line_next_ready_i, line_get_ready_i,
    input wire line_get_byte_i, input wire [7:0] line_get_data_i,
    input wire line_get_end_i, line_good_i, line_underrun_i,
    input wire [31:0] match_i,
    // The check over single bits, in pe_bit_check.
    output wire check_new_o, check_take_o,
    input wire check_drop_i, check_stuffed_i, check_good_i, input wire [15:0] check_crc_i,
    // A long program keeps its second half in the inactive bank. FJMP and FCALL cross over.
    input wire halves_match_i, output wire second_o,
    // Where RET would go, for pe_prefetch.
    output wire [AW-1:0] return_o, output wire return_far_o
);
    reg [AW:0] pc_q;               // one spare bit: just past the end is a fault
    wire [AW:0] pc_next;
    reg [31:0] accumulator_q, spare_q;
    reg [10:0] loop_remaining_q;      // up to 2047, what a queue can hold
    reg fault_q, second_q;
    // One level of call and return. Reset leaves RET going to the first word of the first half.
    reg [AW:0] return_q;           // may be just past the end, like pc_q
    reg return_first_q;            // the call came from the first half
    assign second_o=second_q;
    reg [15:0] qualify_ticks_q;
    reg [6:0] qualify_periods_q;
    wire [3:0] opcode=instruction_i[15:12];
    wire odbit=(instruction_i[15:7]==9'h010);
    wire [3:0] bit_pin=4'b0001 << instruction_i[1:0];
    // Offers do NOT depend on execution_allowed_i: the guard needs to see them
    // to decide whether an old-program effect or a captured boundary wins.
    // With DECODED, as in the chip, an offer may also be made with no program running. The guard
    // refuses it (needs_program in formal/channel_fv.sv), and execution_allowed_i is low.
    wire offer=enable_i && !fault_q && (DECODED!=0 || (active_valid_i && !initialize_i));
    // Not limited to the program: a bank reads as zero past its end, and nothing is legal there.
    assign address_o=pc_q[AW-1:0];
    assign pc_o=pc_q[5:0];
    assign accumulator_o=accumulator_q;
    assign fault_o=fault_q;
    // Open-drain bit: drive zero for a zero bit, release for a one bit.
    assign pin_mask_o=odbit ? bit_pin : instruction_i[11:8];
    assign pin_data_o=odbit ? 4'b0 : instruction_i[7:4];
    assign pin_oe_o=odbit ? (accumulator_q[instruction_i[6:2]] ? 4'b0 : bit_pin) : instruction_i[3:0];
    assign transfer_count_o=instruction_i[5:0];
    assign receive_only_o=(opcode==4'ha);
    assign paired_o=(opcode==4'h7 && instruction_i[6]);
    // TRYPUSH consumes one attempt even when the RX queue has no space.
    // A vetoed retirement is not an attempt and must not report overflow.
    assign push_drop_o=retire_o && instruction_i==16'hc001 && !push_accept_i;
    // Extended encodings live in unused parts of opcodes 0 and f.
    wire ext=(EXTENDED!=0);
    wire skip_eq=ext && instruction_i[15:8]==8'h01;
    wire skip_ne=ext && instruction_i[15:8]==8'h02;
    wire put_imm=ext && instruction_i[15:8]==8'h03;
    wire misc=ext && instruction_i[15:4]==12'h040;
    wire copy=ext && instruction_i==16'h0410;
    wire [3:0] sub=instruction_i[3:0];
    localparam [3:0] LNEXT=0, LGET=1, LPUTA=2, LEND=3, LENDCRC=4,
                     KEEPTX=5, REWIND=6, KEEPRX=7, DROPRX=8, SETLOOPA=9, STOP=10, SETLOOPW=11,
                     CHECKNEW=12, CHECKBIT=13, READCHECK=14, SWAP=15;
    wire jump_if=ext && instruction_i[15:10]==6'b111101;
    wire jump_pin=ext && instruction_i[15:9]==7'b1111100;
    wire jump_check=ext && instruction_i[15:8]==8'hfc;
    wire check_condition=instruction_i[7] ? check_good_i : check_stuffed_i;
    // FJMP and FCALL do nothing if the other half is not loaded, or is being replaced.
    wire call_far=ext && instruction_i[15:6]==10'h3ec;
    wire jump_far=(ext && instruction_i[15:6]==10'h3e8) || call_far;
    wire call_near=ext && instruction_i[15:6]==10'h3f4;
    wire returns=ext && instruction_i==16'hfe00;
    // RET crosses only from the second half to the first, which is always there. The other way the
    // second half might have been replaced since.
    assign return_far_o=second_q && return_first_q;
    assign return_o=return_q[AW-1:0];
    wire crossing=(jump_far && (second_q || halves_match_i)) || (returns && return_far_o);
    reg condition;
    always @* case(instruction_i[9:7])
        3'd0: condition=line_get_end_i;
        3'd1: condition=line_good_i && !rx_lost_i;
        3'd2: condition=tx_packet_i;
        3'd3: condition=rx_empty_i;
        3'd4: condition=tx_any_i;
        3'd5: condition=line_underrun_i;
        3'd6: condition=(accumulator_q[15:0]==match_i[15:0]);
        default: condition=(accumulator_q[15:0]==match_i[31:16]);
    endcase
    wire same_byte=(accumulator_q[7:0]==instruction_i[7:0]);
    wire skip=(skip_eq && same_byte) || (skip_ne && !same_byte);
    // JBIT keeps its sixth target bit in bit 11; the others use bit 5.
    wire [5:0] target=(opcode==4'hd) ? {instruction_i[11],instruction_i[4:0]} : instruction_i[5:0];
    assign pop_tentative_o=(instruction_i==16'h3001);
    wire pop_shift=ext && instruction_i==16'h3002;
    assign push_tentative_o=(instruction_i==16'hc002);
    assign tx_keep_o=retire_o && misc && sub==KEEPTX;
    assign tx_rewind_o=retire_o && misc && sub==REWIND;
    assign rx_keep_o=retire_o && misc && sub==KEEPRX;
    assign rx_drop_o=retire_o && misc && sub==DROPRX;
    assign timer_stop_o=retire_o && misc && sub==STOP;
    assign line_put_o=retire_o && (put_imm || (misc && sub==LPUTA));
    assign line_put_data_o=put_imm ? instruction_i[7:0] : accumulator_q[7:0];
    assign line_end_o=retire_o && misc && (sub==LEND || sub==LENDCRC);
    assign line_end_crc_o=(sub==LENDCRC);
    assign line_next_o=retire_o && misc && sub==LNEXT;
    assign line_get_o=retire_o && misc && sub==LGET;
    assign check_new_o=retire_o && misc && sub==CHECKNEW;
    assign check_take_o=retire_o && misc && sub==CHECKBIT;
    wire qualify=(instruction_i[15:10]==6'b101101);
    wire sample_pin=(instruction_i[15:2]==14'h2c42);
    wire sample_shift=(instruction_i[15:2]==14'h2c44);
    wire level_match=input_ready_i && (input_levels_i[instruction_i[1:0]]==instruction_i[2]);
    // With DECODED the period last changed at least a clock before the program ran.
    reg period_set_q;
    always @(posedge clk_i or negedge reset_n_i)
        if(!reset_n_i) period_set_q<=0; else period_set_q<=(period_i!=0);
    wire period_set=(DECODED!=0) ? period_set_q : (period_i!=0);
    wire qualified=(period_set && qualify_periods_q>=instruction_i[9:3]);
    wire branch_taken=(opcode==4'h9) || crossing || call_near || returns ||
        (opcode==4'hd && accumulator_q[instruction_i[10:6]]==instruction_i[5]) ||
        (instruction_i[15:6]==10'h3c8 && loop_remaining_q>11'd1) || (jump_if && condition==instruction_i[6]) ||
        (jump_check && check_condition==instruction_i[6]) ||
        (jump_pin && input_levels_i[instruction_i[8:7]]==instruction_i[6]);
    // What kind of instruction this is, from pe_decode. Every kind but the first two is legal.
    wire [16:0] kind;
    generate if(DECODED!=0) assign kind=kind_i;
    else pe_decode #(.PROGRAM_WORDS(PROGRAM_WORDS),.EXTENDED(EXTENDED)) decode (.word_i(instruction_i),.kind_o(kind)); endgenerate
    wire legal_kind,line_kind,at_once,is_pin,is_safe,is_pop,is_launch,is_push,push_waits,
         when_idle,when_input,when_timed,when_level,is_put,is_next,is_get,is_end;
    assign {legal_kind,line_kind,at_once,is_pin,is_safe,is_pop,is_launch,is_push,push_waits,
            when_idle,when_input,when_timed,when_level,is_put,is_next,is_get,is_end}=kind;
    wire in_program=(pc_q<PROGRAM_WORDS);
    wire legal=in_program && legal_kind && (!line_kind || line_present_i);
    wire run=offer && in_program;
    always @* begin
        pin_o=run && is_pin;
        safe_o=run && is_safe && !(EXTENDED!=0 && line_busy_i);  // the line engine is part of being quiescent
        pop_o=run && is_pop;
        launch_o=run && is_launch;
        push_o=run && is_push;
        retire_o=run && execution_allowed_i && (at_once ||
            (is_pin && pin_accept_i) || (is_safe && safe_accept_i) || (is_pop && pop_accept_i) ||
            (is_launch && launch_accept_i) || (is_push && (!push_waits || push_accept_i)) ||
            (when_idle && !runtime_active_i) || (when_input && input_ready_i) ||
            (when_timed && (level_match || !runtime_active_i)) ||
            (when_level && level_match && (!qualify || qualified)) ||
            (line_present_i && ((is_put && line_put_ready_i) || (is_next && line_next_ready_i) ||
                                (is_get && line_get_ready_i) || (is_end && line_end_ready_i))));
    end
    assign away_o=branch_taken || skip;
    wire [AW:0] following=pc_q+{{(AW-1){1'b0}},skip,!skip};
    assign pc_next=!branch_taken ? following : returns ? return_q : {1'b0,target[AW-1:0]};
    // SHL and SHR (bit 15) share one right shifter, with the bits turned round for a left shift.
    reg [31:0] shift_in, shifted;
    wire [31:0] moved=shift_in >> instruction_i[4:0];
    // ADDI, a signed constant. XORI is in the same place of the other shift's opcode.
    wire [31:0] sum=accumulator_q+{{21{instruction_i[10]}},instruction_i[10:0]};
    integer i,j;     // two blocks, or a simulator may miss that moved changed
    always @* for(i=0;i<32;i=i+1) shift_in[i]=instruction_i[15] ? accumulator_q[i] : accumulator_q[31-i];
    always @* for(j=0;j<32;j=j+1) shifted[j]=instruction_i[15] ? moved[j] : moved[31-j];
    always @(posedge clk_i or negedge reset_n_i) begin
        if(!reset_n_i) begin
            pc_q<=0; accumulator_q<=0; fault_q<=0; loop_remaining_q<=0; second_q<=0; spare_q<=0; return_q<=0; return_first_q<=1;
        end else if(initialize_i) begin
            pc_q<=0; accumulator_q<=0; fault_q<=0; loop_remaining_q<=0; second_q<=0; spare_q<=0; return_q<=0; return_first_q<=1;
        end
        else if(offer && execution_allowed_i && !legal) fault_q<=1;
        else if(retire_o) begin
            if(crossing) second_q<=!second_q;
            if(call_near || (call_far && crossing)) begin return_q<=following; return_first_q<=!second_q; end
            pc_q<=pc_next;
            case(opcode)
                4'h0: if(line_get_o) begin
                        if(line_get_byte_i) accumulator_q<={accumulator_q[23:0],line_get_data_i};
                      end else if(line_next_o) accumulator_q<=0;
                      else if(misc && sub==SETLOOPA) loop_remaining_q<={3'b0,accumulator_q[7:0]};
                      // A length as the queue writes it, taken with POP and POPS: its low byte is the older.
                      else if(misc && sub==SETLOOPW) loop_remaining_q<={accumulator_q[2:0],accumulator_q[15:8]};
                      // A stuffed bit goes as if it had never been shifted in.
                      else if(misc && sub==CHECKBIT) begin if(check_drop_i) accumulator_q<=accumulator_q>>1; end
                      else if(misc && sub==READCHECK) accumulator_q<={16'b0,check_crc_i};
                      else if(misc && sub==SWAP) begin accumulator_q<=spare_q; spare_q<=accumulator_q; end
                      else if(copy) spare_q<=accumulator_q;
                4'h3: accumulator_q<=pop_shift ? {accumulator_q[23:0],pop_data_i} : {24'b0,pop_data_i};
                4'h4: accumulator_q<={20'b0,instruction_i[11:0]};
                4'h5: accumulator_q<=accumulator_q | {20'b0,instruction_i[11:0]};
                4'h6: accumulator_q<=instruction_i[11] ? sum : shifted;
                4'he: accumulator_q<=instruction_i[11] ? accumulator_q ^ {21'b0,instruction_i[10:0]} : shifted;
                4'hb: if(instruction_i==16'hb000) accumulator_q<=receive_data_i;
                      else if(sample_pin) accumulator_q<={31'b0,input_levels_i[instruction_i[1:0]]};
                      else if(sample_shift) accumulator_q<={accumulator_q[30:0],input_levels_i[instruction_i[1:0]]};
                // SETLOOP replaces the one counter. LOOP saturates at zero;
                // only a retired LOOP consumes an iteration, never a veto.
                4'hf: if(instruction_i[11:8]==4'h1) loop_remaining_q<={3'b0,instruction_i[7:0]};
                      else if(instruction_i[11:10]==0 && loop_remaining_q!=0) loop_remaining_q<=loop_remaining_q-1'b1;
                default: begin end
            endcase
        end
    end
    always @(posedge clk_i or negedge reset_n_i) begin
        if(!reset_n_i) push_overflow_o<=0;
        else if(initialize_i) push_overflow_o<=0;
        else if(push_drop_o) push_overflow_o<=1;
    end
    // Consecutive matching input observations spanning N complete periods.
    // Timing progresses while retirement is vetoed, but disabled/invalid input
    // clears qualification. This observes pins and never drives a channel effect.
    always @(posedge clk_i or negedge reset_n_i) begin
        if(!reset_n_i) begin qualify_ticks_q<=0; qualify_periods_q<=0; end
        // The last term is a retiring QUALIFY, given the others: shorter than retire_o itself.
        else if(!run || !qualify || !when_level || !level_match || !period_set ||
                (qualified && execution_allowed_i)) begin
            qualify_ticks_q<=0; qualify_periods_q<=0;
        end else if(!qualified) begin
            if(qualify_ticks_q>=period_i-1'b1) begin
                qualify_ticks_q<=0; qualify_periods_q<=qualify_periods_q+1'b1;
            end else qualify_ticks_q<=qualify_ticks_q+1'b1;
        end
    end
`ifndef SYNTHESIS
    initial if(PROGRAM_WORDS!=16 && PROGRAM_WORDS!=32 && PROGRAM_WORDS!=48 && PROGRAM_WORDS!=60 && PROGRAM_WORDS!=64) $fatal(1,"Prototype depth must be 16, 32, 48 or 64");
`endif
endmodule

// Sorts one program word by what it needs before it can retire. pe_prefetch does this as the
// word arrives and keeps the answer in a register, so that running it starts from a few bits
// instead of all sixteen. A word that is not legal has every bit clear.
module pe_decode #(
    parameter integer PROGRAM_WORDS=16, EXTENDED=0
) (
    input wire [15:0] word_i,
    // legal, needs a line engine, retires at once, pin write, SAFE, pop, launch, push, push that waits,
    // waits for idle, for the inputs, for a level or the timer, for a level; line put, next, get, end
    output wire [16:0] kind_o
);
    wire ext=(EXTENDED!=0);
    wire [3:0] op=word_i[15:12];
    wire [11:0] rest=word_i[11:0];
    wire [5:0] target=(op==4'hd) ? {word_i[11],word_i[4:0]} : word_i[5:0];
    wire in_program=(target<PROGRAM_WORDS);
    wire misc=ext && word_i[15:4]==12'h040;
    wire put=(ext && word_i[15:8]==8'h03) || (misc && word_i[3:0]==4'd2);
    wire next=misc && word_i[3:0]==4'd0;
    wire get=misc && word_i[3:0]==4'd1;
    wire ends=misc && (word_i[3:0]==4'd3 || word_i[3:0]==4'd4);
    wire line=put || next || get || ends;
    wire pin=(op==4'h1) || (word_i[15:7]==9'h010);
    wire safe=(op==4'h2 && rest==0);
    wire pop=(op==4'h3) && (rest==0 || (ext && (rest==12'd1 || rest==12'd2)));
    wire launch=(op==4'h7 && word_i[11:7]==0 && (!word_i[6] || !word_i[0])) || (op==4'ha && word_i[11:6]==0);
    wire push=(op==4'hc) && (word_i[11:1]==0 || (ext && rest==12'd2));
    wire idle=(op==4'h8 && rest==0) || (word_i==16'hb000);
    wire jump_pin=ext && word_i[15:9]==7'b1111100;
    wire inputs=(word_i[15:2]==14'h2c42) || (word_i[15:2]==14'h2c44) || (jump_pin && in_program);
    wire timed=ext && word_i[15:3]==13'h1623;
    wire level=(word_i[15:3]==13'h1620) || (word_i[15:10]==6'b101101 && word_i[9:3]!=0);
    wire at_once=(word_i==0) || (ext && (word_i[15:8]==8'h01 || word_i[15:8]==8'h02)) ||
        (misc && word_i[3:0]>=4'd5) || (ext && word_i==16'h0410) || (op==4'h4) || (op==4'h5) ||
        ((op==4'h6 || op==4'he) && word_i[11:5]==0) || (ext && (op==4'h6 || op==4'he) && word_i[11]) || (op==4'h9 && word_i[11:6]==0 && in_program) ||
        (op==4'hd && in_program) || (op==4'hf && word_i[11:8]==4'h1 && word_i[7:0]!=0) ||
        (op==4'hf && in_program && (word_i[11:6]==6'h08 ||
            (ext && (word_i[11:10]==2'b01 || word_i[11:8]==4'hc || word_i[11:6]==6'h28 ||
                     word_i[11:6]==6'h2c || word_i[11:6]==6'h34)))) || (ext && word_i==16'hfe00);
    wire legal=at_once || pin || safe || pop || launch || push || idle || inputs || timed || level || line;
    assign kind_o={legal,line,at_once,pin,safe,pop,launch,push,push && word_i[1:0]==0,
                   idle,inputs,timed,level,put,next,get,ends};
endmodule
