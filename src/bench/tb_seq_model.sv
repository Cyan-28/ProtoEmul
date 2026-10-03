`timescale 1ns/1ps
// Consume software-model inputs and expected observations before/after each edge.
// Grants/runtime state are supplied stimuli; this does not instantiate a guard.
module tb_seq_model;
    parameter integer DEPTH=16, STEPS=8192;
    reg clk=0,reset_n=1,initialize=0,valid=0,enable=0,allowed=0;
    reg safe_grant=0,pop_grant=0,pin_grant=0,launch_grant=0,busy=0;
    reg [15:0] word_value=0;
    reg [7:0] pop_data=0;
    reg push_grant=0,input_ready=0;
    reg [3:0] input_levels=0;
    reg [31:0] receive_data=0;
    reg [15:0] period=32;
    wire push,receive_only;
    wire push_drop,push_overflow,paired;
    wire [4:0] address;
    wire safe,pop,pin,launch,retire,fault;
    wire [5:0] pc,count;
    wire [3:0] mask,data,oe;
    wire [31:0] accumulator;
    wire [71:0] observation={pc,address,accumulator,fault,retire,safe,pop,pin,launch,mask,data,oe,count,push,receive_only,push_drop,push_overflow,paired};
    reg [95:0] vectors[0:3*STEPS];
    integer cycle,checks=0;
    string vector_path;
    pe_seq_proto #(.PROGRAM_WORDS(DEPTH)) dut (
        .clk_i(clk),.reset_n_i(reset_n),.initialize_i(initialize),.active_valid_i(valid),.enable_i(enable),
        .execution_allowed_i(allowed),.instruction_i(word_value),.address_o(address),
        .safe_o(safe),.pop_o(pop),.pin_o(pin),.launch_o(launch),.pin_mask_o(mask),.pin_data_o(data),.pin_oe_o(oe),
        .transfer_count_o(count),.accumulator_o(accumulator),.safe_accept_i(safe_grant),.pop_accept_i(pop_grant),
        .pin_accept_i(pin_grant),.launch_accept_i(launch_grant),.pop_data_i(pop_data),.runtime_active_i(busy),
        .retire_o(retire),.fault_o(fault),.pc_o(pc),.push_o(push),.receive_only_o(receive_only),
        .push_accept_i(push_grant),.input_ready_i(input_ready),.input_levels_i(input_levels),
        .receive_data_i(receive_data),.period_i(period),
        .push_drop_o(push_drop),.push_overflow_o(push_overflow),.paired_o(paired)
    );
    task compare(input integer offset,input string phase);
        begin
            checks++;
            if({24'b0,observation} !== vectors[offset])
                $fatal(1,"seq_model D=%0d cycle=%0d %s word=%h expected=%h actual=%h",DEPTH,cycle,phase,word_value,vectors[offset],observation);
        end
    endtask
    initial begin
        if(!$value$plusargs("vectors=%s",vector_path)) $fatal(1,"missing model vectors");
        $readmemh(vector_path,vectors);
        if(vectors[0][31:0] !== STEPS || vectors[0][63:32] !== DEPTH || vectors[0][95:64] !== 0)
            $fatal(1,"trace header does not match bench parameters");
        for(cycle=0;cycle<STEPS;cycle++) begin
            {reset_n,initialize,valid,enable,allowed,safe_grant,pop_grant,pin_grant,launch_grant,busy,pop_data,word_value,
             push_grant,input_ready,input_levels,receive_data,period}=vectors[3*cycle+1][87:0];
            #2;compare(3*cycle+2,"before");
            clk=1;#2;compare(3*cycle+3,"after");
            clk=0;#1;
        end
        $display("PASS seq_model DEPTH=%0d cycles=%0d checks=%0d",DEPTH,STEPS,checks);$finish;
    end
endmodule
