`timescale 1ns/1ps
module tb_seq_proto;
    parameter integer DEPTH=16;
    reg clk=0,reset_n=0,initialize=0,valid=1,enable=1,allowed=1;
    reg [15:0] word_value=0;
    reg grant=0,busy=1;
    wire [4:0] address;
    wire safe,pop,pin,launch,retire,fault;
    wire [5:0] pc,count;
    wire [31:0] accumulator;
    integer checks=0,w;
    bit legal,internal_op;
    pe_seq_proto #(.PROGRAM_WORDS(DEPTH)) dut (
        .clk_i(clk),.reset_n_i(reset_n),.initialize_i(initialize),.active_valid_i(valid),.enable_i(enable),
        .execution_allowed_i(allowed),.instruction_i(word_value),.address_o(address),
        .safe_o(safe),.pop_o(pop),.pin_o(pin),.launch_o(launch),.pin_mask_o(),.pin_data_o(),.pin_oe_o(),
        .transfer_count_o(count),.accumulator_o(accumulator),.safe_accept_i(grant),.pop_accept_i(grant),
        .pin_accept_i(grant),.launch_accept_i(grant),.pop_data_i(8'ha5),.runtime_active_i(busy),
        .retire_o(retire),.fault_o(fault),.pc_o(pc),.push_o(),.receive_only_o(),
        .push_accept_i(grant),.input_ready_i(1'b0),.input_levels_i(4'b0),.receive_data_i(32'b0),.period_i(16'd32)
    );
    task check(input bit ok,input string message);
        begin checks++; if(!ok) $fatal(1,"seq_proto D=%0d word=%h: %s",DEPTH,word_value,message); end
    endtask
    task tick; begin #2;clk=1;#2;clk=0;#1;end endtask
    task restart; begin initialize=1;tick;initialize=0;#1;end endtask
    initial begin
        tick;reset_n=1;
        for(w=0;w<65536;w++) begin
            word_value=w;restart;
            legal=(w==0 || (w>=16'h0800 && w<=16'h087f) || w==16'h2000 || w==16'h3000 || w==16'h8000 ||
                (w>=16'h1000 && w<=16'h1fff) || (w>=16'h4000 && w<=16'h5fff) ||
                (w>=16'h6000 && w<=16'h601f) || (w>=16'h7000 && w<=16'h703f) ||
                (w>=16'h7040 && w<=16'h707e && (w & 1)==0) ||
                (w>=16'h9000 && w<16'h9000+DEPTH) || (w>=16'ha000 && w<=16'ha03f) ||
                w==16'hb000 || (w>=16'hb100 && w<=16'hb10b) || (w>=16'hb110 && w<=16'hb113) || (w>=16'hb408 && w<=16'hb7ff) ||
                w==16'hc000 || w==16'hc001 || (w>=16'hd000 && w<=16'hd7ff && (w & 31)<DEPTH) || (w>=16'he000 && w<=16'he01f) ||
                (w>=16'hf101 && w<=16'hf1ff) || (w>=16'hf200 && w<16'hf200+DEPTH));
            internal_op=legal && (w==0 || (w>=16'h4000 && w<=16'h601f) ||
                (w>=16'h9000 && w<=16'h901f) || w==16'hc001 || (w>=16'hd000 && w<=16'he01f) || w>=16'hf100);
            check(retire==internal_op,"total decode and blocked action retirement");
            check({pin,safe,pop,launch} === (!legal ? 4'b0 :
                (w>=16'h1000 && w<=16'h1fff) || (w>=16'h0800 && w<=16'h087f) ? 4'b1000 : w==16'h2000 ? 4'b0100 : w==16'h3000 ? 4'b0010 :
                (w>=16'h7000 && w<=16'h707f) || (w>=16'ha000 && w<=16'ha03f) ? 4'b0001 : 4'b0),"only legal action offered");
            tick;check(fault==!legal,"illegal encoding enters local trap");
        end
        restart;grant=1;word_value=16'h3000;tick;check(accumulator==8'ha5,"POP captures acknowledged byte");
        word_value=16'h6001;tick;word_value=16'h5200;tick;check(accumulator==16'h34a,"generic operations form UART frame");
        enable=0;word_value=16'h4000;#1;check(!retire,"CE blocks ALU retirement");tick;check(accumulator==16'h34a,"CE freezes accumulator");enable=1;
        allowed=0;word_value=16'h2000;#1;check(safe && !retire,"offer visible but capture vetoes retirement");tick;allowed=1;
        word_value=16'h9000 | (DEPTH-1);tick;check(pc==DEPTH-1,"branch to final address");
        word_value=16'h0000;tick;check(pc==DEPTH && address==DEPTH[4:0],"fall-through retains out-of-range PC without wrap");
        word_value=16'h1111;#1;check(!pin && !retire,"out-of-range PC cannot produce pin effect");tick;check(fault,"PC bounds trap");
        word_value=0;tick;check(fault && !retire,"trap sticky without initialization");restart;check(!fault && pc==0 && accumulator==0,"activation initializes execution state");
        grant=0;word_value=16'h3000;tick;check(pc==0,"blocked POP preserves PC");grant=1;tick;check(pc==1,"accepted POP advances once");
        busy=1;word_value=16'h8000;tick;check(pc==1,"WAIT blocks while active");busy=0;tick;check(pc==2,"WAIT advances after completion");
        valid=0;word_value=16'h1111;#1;check(!pin && !retire,"inactive image cannot execute");
        $display("PASS seq_proto DEPTH=%0d encodings=65536 checks=%0d",DEPTH,checks);$finish;
    end
endmodule
