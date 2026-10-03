`timescale 1ns/1ps
module tb_input_sync;
    parameter integer PINS=4;
    reg clk=0;
    reg [1:0] reset_n=3,rearm=3;
    reg [PINS-1:0] raw[0:1];
    wire [PINS-1:0] levels[0:1],rising[0:1],falling[0:1];
    wire [1:0] ready;
    reg [PINS-1:0] sampled[0:1][0:2];
    integer age[0:1],checks=0,edge_count[0:1];
    reg [31:0] random_state=32'h139dcafe;
    genvar g;
    generate for(g=0;g<2;g=g+1) begin: pair
        pe_input_sync #(.PINS(PINS)) dut (
            .clk_i(clk),.reset_n_i(reset_n[g]),.asynchronous_i(raw[g]),
            .rearm_i(rearm[g]),.levels_o(levels[g]),.ready_o(ready[g])
        );
        pe_edge #(.PINS(PINS)) observer (
            .clk_i(clk),.reset_n_i(reset_n[g]),.sample_enable_i(1'b1),
            .rearm_i(!ready[g]),.levels_i(levels[g]),
            .rising_o(rising[g]),.falling_o(falling[g]),.history_valid_o()
        );
    end endgenerate
    task check(input bit ok,input string message);
        begin checks++; if(!ok) $fatal(1,"input_sync PINS=%0d: %s at %0t",PINS,message,$time); end
    endtask
    task clear_model(input integer ch);
        begin age[ch]=0; for(integer a=0;a<3;a++) sampled[ch][a]=0; end
    endtask
    task observe;
        reg expected_ready;
        begin for(integer ch=0;ch<2;ch++) begin
            if(!reset_n[ch]) clear_model(ch);
            expected_ready=reset_n[ch] && !rearm[ch] && age[ch]>=2;
            check(ready[ch]===expected_ready,"ready requires two post-rearm clock edges");
            check(levels[ch]===sampled[ch][1],"levels contain second-stage samples only");
            check(rising[ch]===(expected_ready?(sampled[ch][1]&~sampled[ch][2]):{PINS{1'b0}}),"qualified rising edge");
            check(falling[ch]===(expected_ready?(~sampled[ch][1]&sampled[ch][2]):{PINS{1'b0}}),"qualified falling edge");
        end end
    endtask
    task tick;
        begin
            #2; observe;
            for(integer ch=0;ch<2;ch++) if(|rising[ch] || |falling[ch]) edge_count[ch]++;
            clk=1; #1;
            for(integer ch=0;ch<2;ch++) begin
                if(!reset_n[ch]) clear_model(ch);
                else begin
                    sampled[ch][2]=sampled[ch][1]; sampled[ch][1]=sampled[ch][0]; sampled[ch][0]=raw[ch];
                    if(rearm[ch]) age[ch]=0;
                    else if(age[ch]<2) age[ch]++;
                end
            end
            observe; clk=0; #1;
        end
    endtask
    initial begin
        for(integer ch=0;ch<2;ch++) begin raw[ch]=0; clear_model(ch); edge_count[ch]=0; end
        #1; reset_n=0;
        tick; reset_n=3;
        // The channel remains invalid/rearmed through bootstrap, establishing
        // its initial pin levels before observations become eligible.
        raw[0]={PINS{1'b1}};
        repeat(4) begin tick; check(rising[0]==0 && falling[0]==0,"startup level suppressed while invalid"); end
        rearm=0;
        repeat(4) begin tick; check(rising[0]==0 && falling[0]==0,"startup high baseline produces no edge on release"); end
        // A complete pulse between sample clocks is intentionally not captured.
        raw[0]=0; #1; raw[0]={PINS{1'b1}}; tick;
        check(levels[0]=={PINS{1'b1}} && rising[0]==0 && falling[0]==0,"sub-cycle pulse may be missed");
        // Place a transition at each position around the last held edge. A raw
        // change sampled only while held must not reappear as a fresh edge.
        for(integer offset=0;offset<4;offset++) begin
            rearm[0]=1; raw[0]=0; repeat(4) tick;
            for(integer phase=0;phase<4;phase++) begin
                if(phase==offset) raw[0]={PINS{1'b1}};
                raw[1]=~raw[1]; tick;
            end
            rearm[0]=0;
            repeat(4) begin tick; check(rising[0]==0 && falling[0]==0,"held transition discarded after rearm"); end
            // First new sample after release must remain observable.
            raw[0]=0; tick; check(falling[0]==0,"new input cannot bypass first stage");
            tick; check(falling[0]=={PINS{1'b1}},"fresh transition reaches edge detector after synchronization");
            tick; check(falling[0]==0,"fresh transition counted once");
        end
        // Reset pulse entirely between clocks: its pipeline cannot revive on
        // deassertion, and the peer's sampled state must not change.
        for(integer target=0;target<2;target++) begin
            reset_n[target]=0; #1; clear_model(target); observe;
            reset_n[target]=1; #1; observe; repeat(3) tick;
        end
        // Independent pin activity, short local reset pulses and short rearm
        // holds, with deterministic phase offsets away from sampling edges.
        for(integer n=0;n<5000;n++) begin
            random_state={random_state[30:0],random_state[31]^random_state[21]^random_state[1]^random_state[0]};
            #1; raw[0]=random_state; raw[1]=random_state>>9;
            rearm[0]=(random_state[13:10]==0); rearm[1]=(random_state[17:14]==0);
            if(n%97==0) begin
                reset_n[n%2]=0; #1; clear_model(n%2); observe;
                reset_n[n%2]=1;
            end
            tick;
        end
        check(edge_count[0]>100 && edge_count[1]>100,"both channels observe real transitions");
        $display("PASS input_sync PINS=%0d checks=%0d edges=%0d/%0d",PINS,checks,edge_count[0],edge_count[1]);
        $finish;
    end
endmodule
