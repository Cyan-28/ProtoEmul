`timescale 1ns/1ps
// Experimental instruction encoding, not the final ISA. No protocol FSM here.
// EXTENDED adds compare-and-skip, condition and pin branches, timed pin waits, tentative queue access and
// the packet line instructions. With EXTENDED=0 all of those remain illegal.
module pe_seq_proto #(
    parameter integer PROGRAM_WORDS=16, EXTENDED=0,
    parameter integer AW=(PROGRAM_WORDS>32) ? 6 : 5
) (
    input wire clk_i, reset_n_i, initialize_i, active_valid_i, enable_i,
    input wire execution_allowed_i,
    input wire [15:0] instruction_i,
    output wire [AW-1:0] address_o, address_1_o,  // the same address, one copy per bank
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
    // A long program keeps its second half in the inactive bank. FJMP crosses over.
    input wire halves_match_i, output wire second_o
);
    reg [AW:0] pc_q;               // one spare bit: just past the end is a fault
    // Fetching is the slowest path on the chip, and one register would have to drive the word
    // selection of both banks. So each bank gets its own copy of the program counter. The
    // second is stored inverted, or synthesis would merge the two again.
    reg [AW-1:0] fetch_q, fetch_1_n_q;
    wire [AW:0] pc_next;
    reg [31:0] accumulator_q;
    reg [7:0] loop_remaining_q;
    reg fault_q, second_q;
    assign second_o=second_q;
    reg [15:0] qualify_ticks_q;
    reg [6:0] qualify_periods_q;
    reg legal;
    wire [3:0] opcode=instruction_i[15:12];
    wire odbit=(instruction_i[15:7]==9'h010);
    wire [3:0] bit_pin=4'b0001 << instruction_i[1:0];
    // Offers do NOT depend on execution_allowed_i: the guard needs to see them
    // to decide whether an old-program effect or a captured boundary wins.
    wire offer=reset_n_i && active_valid_i && enable_i && !initialize_i && !fault_q;
    // Not limited to the program: a bank reads as zero past its end, and nothing is legal there.
    assign address_o=fetch_q;
    assign address_1_o=~fetch_1_n_q;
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
    wire [3:0] sub=instruction_i[3:0];
    localparam [3:0] LNEXT=0, LGET=1, LPUTA=2, LEND=3, LENDCRC=4,
                     KEEPTX=5, REWIND=6, KEEPRX=7, DROPRX=8, SETLOOPA=9, STOP=10;
    wire line_op=put_imm || (misc && sub<=LENDCRC);
    wire extended=skip_eq || skip_ne || put_imm || (misc && sub<=STOP);
    wire extended_ready=!line_op || ((put_imm || sub==LPUTA) ? line_put_ready_i :
        (sub==LNEXT) ? line_next_ready_i : (sub==LGET) ? line_get_ready_i : line_end_ready_i);
    wire jump_if=ext && instruction_i[15:10]==6'b111101;
    wire jump_pin=ext && instruction_i[15:9]==7'b1111100;
    // FJMP does nothing if the other half is not loaded, or is being replaced.
    wire jump_far=ext && instruction_i[15:6]==10'h3e8;
    wire crossing=jump_far && (second_q || halves_match_i);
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
    wire qualify=(instruction_i[15:10]==6'b101101);
    wire sample_pin=(instruction_i[15:2]==14'h2c42);
    wire sample_shift=(instruction_i[15:2]==14'h2c44);
    wire timed_wait=ext && instruction_i[15:3]==13'h1623;  // ends at the level or with the timer
    wire level_match=input_ready_i && (input_levels_i[instruction_i[1:0]]==instruction_i[2]);
    wire qualified=(period_i!=0 && qualify_periods_q>=instruction_i[9:3]);
    wire branch_taken=(opcode==4'h9) || crossing ||
        (opcode==4'hd && accumulator_q[instruction_i[10:6]]==instruction_i[5]) ||
        (instruction_i[15:6]==10'h3c8 && loop_remaining_q>8'd1) || (jump_if && condition==instruction_i[6]) ||
        (jump_pin && input_levels_i[instruction_i[8:7]]==instruction_i[6]);
    always @* begin
        legal=0; safe_o=0; pop_o=0; pin_o=0; launch_o=0; push_o=0; retire_o=0;
        if(pc_q<PROGRAM_WORDS) case(opcode)
            4'h0: legal=(instruction_i==0 || odbit || (extended && (!line_op || line_present_i)));
            4'h2,4'h8: legal=(instruction_i[11:0]==0);
            4'h3: legal=(instruction_i[11:0]==0) || (ext && pop_tentative_o) || pop_shift;
            4'hc: legal=(instruction_i[11:1]==0) || (ext && push_tentative_o);
            4'h1,4'h4,4'h5: legal=1;
            4'h6,4'he: legal=(instruction_i[11:5]==0);
            4'h7: legal=(instruction_i[11:7]==0 && (!instruction_i[6] || !instruction_i[0]));
            4'ha: legal=(instruction_i[11:6]==0);
            4'h9: legal=(instruction_i[11:6]==0 && target<PROGRAM_WORDS);
            4'hb: legal=(instruction_i==16'hb000 || sample_pin || sample_shift || timed_wait || instruction_i[11:3]==9'h020 ||
                        (qualify && instruction_i[9:3]!=0));
            4'hd: legal=(target<PROGRAM_WORDS);
            4'hf: legal=(instruction_i[11:8]==4'h1 && instruction_i[7:0]!=0) ||
                        ((instruction_i[11:6]==6'h08 || jump_if || jump_pin || jump_far) && target<PROGRAM_WORDS);
            default: legal=0;
        endcase
        if(offer && legal) begin
            case(opcode)
                4'h0: pin_o=odbit;
                4'h1: pin_o=1;
                4'h2: safe_o=!(ext && line_busy_i);  // the line engine is part of being quiescent
                4'h3: pop_o=1;
                4'h7,4'ha: launch_o=1;
                4'hc: push_o=1;
                default: begin end
            endcase
            if(execution_allowed_i) case(opcode)
                4'h0: retire_o=odbit ? pin_accept_i : (!extended || extended_ready);
                4'h1: retire_o=pin_accept_i;
                4'h2: retire_o=safe_accept_i;
                4'h3: retire_o=pop_accept_i;
                4'h7,4'ha: retire_o=launch_accept_i;
                4'h8: retire_o=!runtime_active_i;
                4'hb: retire_o=(instruction_i==16'hb000) ? !runtime_active_i :
                    (sample_pin || sample_shift) ? input_ready_i :
                    timed_wait ? (level_match || !runtime_active_i) :
                    (level_match && (!qualify || qualified));
                4'hf: retire_o=!jump_pin || input_ready_i;
                4'hc: retire_o=(instruction_i[1:0]!=0) || push_accept_i;
                default: retire_o=1;
            endcase
        end
    end
    assign pc_next=branch_taken?{1'b0,target[AW-1:0]}:(pc_q+{{(AW-1){1'b0}},skip,!skip});
    always @(posedge clk_i or negedge reset_n_i) begin
        if(!reset_n_i) begin
            pc_q<=0; accumulator_q<=0; fault_q<=0; loop_remaining_q<=0; second_q<=0;
            fetch_q<=0; fetch_1_n_q<={AW{1'b1}};
        end else if(initialize_i) begin
            pc_q<=0; accumulator_q<=0; fault_q<=0; loop_remaining_q<=0; second_q<=0;
            fetch_q<=0; fetch_1_n_q<={AW{1'b1}};
        end
        else if(offer && execution_allowed_i && !legal) fault_q<=1;
        else if(retire_o) begin
            if(crossing) second_q<=!second_q;
            pc_q<=pc_next; fetch_q<=pc_next[AW-1:0]; fetch_1_n_q<=~pc_next[AW-1:0];
            case(opcode)
                4'h0: if(line_get_o) begin
                        if(line_get_byte_i) accumulator_q<={accumulator_q[23:0],line_get_data_i};
                      end else if(line_next_o) accumulator_q<=0;
                      else if(misc && sub==SETLOOPA) loop_remaining_q<=accumulator_q[7:0];
                4'h3: accumulator_q<=pop_shift ? {accumulator_q[23:0],pop_data_i} : {24'b0,pop_data_i};
                4'h4: accumulator_q<={20'b0,instruction_i[11:0]};
                4'h5: accumulator_q<=accumulator_q | {20'b0,instruction_i[11:0]};
                4'h6: accumulator_q<=accumulator_q << instruction_i[4:0];
                4'hb: if(instruction_i==16'hb000) accumulator_q<=receive_data_i;
                      else if(sample_pin) accumulator_q<={31'b0,input_levels_i[instruction_i[1:0]]};
                      else if(sample_shift) accumulator_q<={accumulator_q[30:0],input_levels_i[instruction_i[1:0]]};
                4'he: accumulator_q<=accumulator_q >> instruction_i[4:0];
                // SETLOOP replaces the one counter. LOOP saturates at zero;
                // only a retired LOOP consumes an iteration, never a veto.
                4'hf: if(instruction_i[11:8]==4'h1) loop_remaining_q<=instruction_i[7:0];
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
        else if(!offer || !legal || !qualify || !level_match || period_i==0 || retire_o) begin
            qualify_ticks_q<=0; qualify_periods_q<=0;
        end else if(!qualified) begin
            if(qualify_ticks_q>=period_i-1'b1) begin
                qualify_ticks_q<=0; qualify_periods_q<=qualify_periods_q+1'b1;
            end else qualify_ticks_q<=qualify_ticks_q+1'b1;
        end
    end
`ifndef SYNTHESIS
    initial if(PROGRAM_WORDS!=16 && PROGRAM_WORDS!=32 && PROGRAM_WORDS!=48 && PROGRAM_WORDS!=64) $fatal(1,"Prototype depth must be 16, 32, 48 or 64");
`endif
endmodule
