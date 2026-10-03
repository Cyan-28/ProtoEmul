`timescale 1ns/1ps
// Observe PC and accumulator, not the internal loop register.
module tb_seq_loop;
    parameter integer DEPTH=16;
    reg clk=0,reset_n=0,initialize=0,valid=1,enable=1,allowed=1;
    reg [15:0] instruction=0;
    wire [5:0] pc;
    wire [31:0] accumulator;
    wire retire,fault,safe,pop,pin,launch,push;
    integer checks=0,n,left,gate;
    pe_seq_proto #(.PROGRAM_WORDS(DEPTH)) dut (
        .clk_i(clk),.reset_n_i(reset_n),.initialize_i(initialize),.active_valid_i(valid),.enable_i(enable),
        .execution_allowed_i(allowed),.instruction_i(instruction),.address_o(),
        .safe_o(safe),.pop_o(pop),.pin_o(pin),.launch_o(launch),.push_o(push),
        .receive_only_o(),.paired_o(),.pin_mask_o(),.pin_data_o(),.pin_oe_o(),
        .transfer_count_o(),.accumulator_o(accumulator),.safe_accept_i(1'b0),.pop_accept_i(1'b0),
        .pin_accept_i(1'b0),.launch_accept_i(1'b0),.pop_data_i(8'b0),.runtime_active_i(1'b1),
        .push_accept_i(1'b0),.input_ready_i(1'b0),.input_levels_i(4'b0),.receive_data_i(32'b0),.period_i(16'b0),
        .retire_o(retire),.fault_o(fault),.push_drop_o(),.push_overflow_o(),.pc_o(pc)
    );
    task check(input bit ok,input string message);
        begin checks++;if(!ok)$fatal(1,"seq_loop D=%0d n=%0d left=%0d: %s",DEPTH,n,left,message);end
    endtask
    task tick;begin #2;clk=1;#2;clk=0;#1;end endtask
    task restart;begin initialize=1;tick;initialize=0;end endtask
    initial begin
        tick;reset_n=1;
        for(n=1;n<=255;n++) begin
            restart;instruction=16'h4a59;tick;instruction=16'hf100|n;
            allowed=0;tick;check(pc==1,"vetoed SETLOOP holds PC");allowed=1;
            enable=0;tick;check(pc==1,"disabled SETLOOP holds PC");enable=1;
            valid=0;tick;check(pc==1,"invalid SETLOOP holds PC");valid=1;
            tick;instruction=16'hf202;
            for(left=n;left>=1;left--) begin
                allowed=0;tick;check(pc==2 && !retire,"capture veto preserves loop progress");allowed=1;
                enable=0;tick;check(pc==2 && !retire,"disabled loop preserves progress");enable=1;
                valid=0;tick;check(pc==2 && !retire,"invalid image preserves loop progress");valid=1;
                #1;check(retire && !(safe || pop || pin || launch || push),"loop retires without a resource action");
                tick;check(pc==(left>1?2:3),"exact bounded iteration count");
                check(accumulator==32'ha59 && !fault,"loop preserves data accumulator");
            end
            instruction=16'hf200;tick;check(pc==4,"exhausted loop falls through");
            tick;check(pc==5,"zero never wraps to a long loop");
        end
        for(gate=0;gate<3;gate++) begin
            restart;instruction=16'hf102;tick;instruction=16'hf1ff;
            if(gate==0) allowed=0;
            if(gate==1) enable=0;
            if(gate==2) valid=0;
            tick;allowed=1;enable=1;valid=1;
            instruction=16'hf201;tick;check(pc==1,"blocked SETLOOP cannot replace the old counter");
            tick;check(pc==2,"old count still terminates after a blocked SETLOOP");
        end
        restart;instruction=16'hf1ff;tick;instruction=16'hf102;tick;
        instruction=16'hf202;tick;check(pc==2,"SETLOOP replaces prior count");
        tick;check(pc==3,"replacement count ends after two LOOP visits");
        instruction=16'hf1ff;tick;
        enable=0;allowed=0;valid=0;restart;enable=1;allowed=1;valid=1;
        instruction=16'hf200;tick;check(pc==1,"activation clears loop even when disabled and vetoed");
        instruction=16'hf1ff;tick;reset_n=0;#1;reset_n=1;
        instruction=16'hf200;tick;check(pc==1,"asynchronous reset pulse clears loop without a clock");
        $display("PASS seq_loop DEPTH=%0d counts=255 checks=%0d",DEPTH,checks);$finish;
    end
endmodule
