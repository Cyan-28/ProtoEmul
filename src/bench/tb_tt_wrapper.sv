`timescale 1ns/1ps
module tb_tt_wrapper;
    reg clk=0, rst_n=0, ena=1;
    reg [7:0] ui=1, pads=8'hff;
    wire [7:0] out, data, oe;
    reg [63:0] response;
    integer checks=0;
    always #5 clk=~clk;
    tt_um_hsyad_protocol_emulator dut (
        .ui_in(ui),.uo_out(out),.uio_in(pads),.uio_out(data),.uio_oe(oe),
        .ena(ena),.clk(clk),.rst_n(rst_n)
    );
    task check(input bit ok,input string label_text);
        begin checks=checks+1; if(!ok) $fatal(1,"%s",label_text); end
    endtask
    task serial_bit(input bit value,output bit received);
        begin ui[2]=value; #40; ui[1]=1; #1; received=out[0]; #39; ui[1]=0; end
    endtask
    task exchange(input [63:0] request);
        bit received;
        integer i;
        begin
            ui[0]=0; #40;
            check(out[1],"dedicated MISO enable output selected");
            for(i=63;i>=0;i=i-1) serial_bit(request[i],received);
            for(i=0;i<8;i=i+1) serial_bit(0,received);
            response=0;
            for(i=0;i<64;i=i+1) begin serial_bit(0,received); response={response[62:0],received}; end
            #40; ui[0]=1; #1;
            check(!out[1],"MISO enable falls with raw CS");
            check(out[7:2]==0,"unused dedicated outputs tied low");
            check(response[63:32]=={8'h5a,request[55:48],8'h00,request[47:40]},"wrapper SPI response framing");
            #59;
        end
    endtask
    initial begin
        #40; check(oe==0 && out[1]==0,"reset releases pads");
        rst_n=1; #80;
        exchange(64'ha501000000000001);
        check(response[31:0]==0,"channel zero starts reset");
        exchange(64'ha502010100000001);
        exchange(64'ha503000100000001);
        check(response[31:0]==32'h00400000,"channel one release routed correctly");
        exchange(64'ha504000000000001);
        check(response[31:0]==0,"channel zero unaffected");
        // Pad gating is an integration contract, separate from engine behavior.
        force dut.channel_oe=8'ha5;
        #1; check(oe==8'ha5,"pad enable bit ordering");
        ena=0; #1; check(oe==0 && out[1]==0,"deselected design releases pads");
        ena=1; #1; check(oe==8'ha5,"ena does not reset channel state");
        rst_n=0; #1; check(oe==0,"reset overrides pad enable");
        release dut.channel_oe;
        $display("PASS tt_wrapper checks=%0d exchanges=4",checks); $finish;
    end
    initial begin #1000000; $fatal(1,"wrapper test timeout"); end
endmodule
