`timescale 1ns/1ps
// Experimental instruction encoding, not the final ISA. No protocol FSM here.
module pe_seq_proto #(
    parameter integer PROGRAM_WORDS=16
) (
    input wire clk_i, reset_n_i, initialize_i, active_valid_i, enable_i,
    input wire execution_allowed_i,
    input wire [15:0] instruction_i,
    output wire [4:0] address_o,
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
    output wire [5:0] pc_o
);
    reg [5:0] pc_q;
    reg [31:0] accumulator_q;
    reg [7:0] loop_remaining_q;
    reg fault_q;
    reg [15:0] qualify_ticks_q;
    reg [6:0] qualify_periods_q;
    reg legal;
    wire [3:0] opcode=instruction_i[15:12];
    wire odbit=(instruction_i[15:7]==9'h010);
    wire [3:0] bit_pin=4'b0001 << instruction_i[1:0];
    // Offers do NOT depend on execution_allowed_i: the guard needs to see them
    // to decide whether an old-program effect or a captured boundary wins.
    wire offer=reset_n_i && active_valid_i && enable_i && !initialize_i && !fault_q;
    assign address_o=(pc_q<PROGRAM_WORDS)?pc_q[4:0]:5'b0;
    assign pc_o=pc_q;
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
    wire qualify=(instruction_i[15:10]==6'b101101);
    wire sample_pin=(instruction_i[15:2]==14'h2c42);
    wire sample_shift=(instruction_i[15:2]==14'h2c44);
    wire level_match=input_ready_i && (input_levels_i[instruction_i[1:0]]==instruction_i[2]);
    wire qualified=(period_i!=0 && qualify_periods_q>=instruction_i[9:3]);
    wire branch_taken=(opcode==4'h9) ||
        (opcode==4'hd && accumulator_q[instruction_i[10:6]]==instruction_i[5]) ||
        (instruction_i[15:5]==11'h790 && loop_remaining_q>8'd1);
    always @* begin
        legal=0; safe_o=0; pop_o=0; pin_o=0; launch_o=0; push_o=0; retire_o=0;
        if(pc_q<PROGRAM_WORDS) case(opcode)
            4'h0: legal=(instruction_i==0 || odbit);
            4'h2,4'h3,4'h8: legal=(instruction_i[11:0]==0);
            4'hc: legal=(instruction_i[11:1]==0);
            4'h1,4'h4,4'h5: legal=1;
            4'h6,4'he: legal=(instruction_i[11:5]==0);
            4'h7: legal=(instruction_i[11:7]==0 && (!instruction_i[6] || !instruction_i[0]));
            4'ha: legal=(instruction_i[11:6]==0);
            4'h9: legal=(instruction_i[11:5]==0 && instruction_i[4:0]<PROGRAM_WORDS);
            4'hb: legal=(instruction_i==16'hb000 || sample_pin || sample_shift || instruction_i[11:3]==9'h020 ||
                        (qualify && instruction_i[9:3]!=0));
            4'hd: legal=(!instruction_i[11] && instruction_i[4:0]<PROGRAM_WORDS);
            4'hf: legal=(instruction_i[11:8]==4'h1 && instruction_i[7:0]!=0) ||
                        (instruction_i[11:5]==7'h10 && instruction_i[4:0]<PROGRAM_WORDS);
            default: legal=0;
        endcase
        if(offer && legal) begin
            case(opcode)
                4'h0: pin_o=odbit;
                4'h1: pin_o=1;
                4'h2: safe_o=1;
                4'h3: pop_o=1;
                4'h7,4'ha: launch_o=1;
                4'hc: push_o=1;
                default: begin end
            endcase
            if(execution_allowed_i) case(opcode)
                4'h0: retire_o=odbit ? pin_accept_i : 1'b1;
                4'h1: retire_o=pin_accept_i;
                4'h2: retire_o=safe_accept_i;
                4'h3: retire_o=pop_accept_i;
                4'h7,4'ha: retire_o=launch_accept_i;
                4'h8: retire_o=!runtime_active_i;
                4'hb: retire_o=(instruction_i==16'hb000) ? !runtime_active_i :
                    (sample_pin || sample_shift) ? input_ready_i :
                    (level_match && (!qualify || qualified));
                4'hc: retire_o=instruction_i[0] || push_accept_i;
                default: retire_o=1;
            endcase
        end
    end
    always @(posedge clk_i or negedge reset_n_i) begin
        if(!reset_n_i) begin pc_q<=0; accumulator_q<=0; fault_q<=0; loop_remaining_q<=0; end
        else if(initialize_i) begin pc_q<=0; accumulator_q<=0; fault_q<=0; loop_remaining_q<=0; end
        else if(offer && execution_allowed_i && !legal) fault_q<=1;
        else if(retire_o) begin
            pc_q<=branch_taken?{1'b0,instruction_i[4:0]}:(pc_q+6'd1);
            case(opcode)
                4'h3: accumulator_q<={24'b0,pop_data_i};
                4'h4: accumulator_q<={20'b0,instruction_i[11:0]};
                4'h5: accumulator_q<=accumulator_q | {20'b0,instruction_i[11:0]};
                4'h6: accumulator_q<=accumulator_q << instruction_i[4:0];
                4'hb: if(instruction_i==16'hb000) accumulator_q<=receive_data_i;
                      else if(sample_pin) accumulator_q<={31'b0,input_levels_i[instruction_i[1:0]]};
                      else if(sample_shift) accumulator_q<={accumulator_q[30:0],input_levels_i[instruction_i[1:0]]};
                4'he: accumulator_q<=accumulator_q >> instruction_i[4:0];
                // SETLOOP replaces the one counter. LOOP saturates at zero;
                // only a retired LOOP consumes an iteration, never a veto.
                4'hf: if(instruction_i[8]) loop_remaining_q<=instruction_i[7:0];
                      else if(loop_remaining_q!=0) loop_remaining_q<=loop_remaining_q-1'b1;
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
        else if(!offer || !legal || !qualify || !level_match || period_i==0) begin
            qualify_ticks_q<=0; qualify_periods_q<=0;
        end else if(!qualified) begin
            if(qualify_ticks_q>=period_i-1'b1) begin
                qualify_ticks_q<=0; qualify_periods_q<=qualify_periods_q+1'b1;
            end else qualify_ticks_q<=qualify_ticks_q+1'b1;
        end
    end
`ifndef SYNTHESIS
    initial if(PROGRAM_WORDS!=16 && PROGRAM_WORDS!=32) $fatal(1,"Prototype depth must be 16 or 32");
`endif
endmodule
