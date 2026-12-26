`timescale 1ns/1ps
// Interactive test transport: simulation advances during X/W commands only.
// This is a pin-level harness, not a model of host command responses.
module tb_spi_client_bridge;
    parameter integer DEPTH=32, USE_LATCHES=1;
    reg clk=0, reset_n=0, cs=1, sck=0, mosi=0;
    wire miso, miso_oe;
    wire [7:0] data, oe;
    reg [7:0] external_data=0, external_mask=0;
    wire [7:0] pads=(data & oe) | (external_data & external_mask & ~oe) | (~oe & ~external_mask);
    always @(posedge clk) if(reset_n && ((oe & external_mask)!=0))
        $fatal(1,"external controller and device both drive a pad");
    integer uart_period[0:1];
    always #5 clk=~clk;
    pe_spi_programmable_proto #(.DEPTH(DEPTH),.USE_LATCHES(USE_LATCHES)) dut (
        .clk_i(clk),.reset_n_i(reset_n),.host_cs_n_i(cs),.host_sck_i(sck),.host_mosi_i(mosi),
        .host_miso_o(miso),.host_miso_oe_o(miso_oe),.asynchronous_pins_i(pads),
        .pin_data_o(data),.pin_oe_o(oe)
    );
    task automatic decode_uart(input integer channel, input integer period_clocks);
        reg [7:0] value;
        integer bit_index;
        time started;
        begin
            started=$time;
            #(period_clocks*5);
            if(pads[channel*4]!==0) $fatal(1,"UART channel %0d false start at %0d",channel,started);
            for(bit_index=0;bit_index<8;bit_index=bit_index+1) begin
                #(period_clocks*10);
                if(pads[channel*4]!==0 && pads[channel*4]!==1) $fatal(1,"UART channel %0d unknown data",channel);
                value[bit_index]=pads[channel*4];
            end
            #(period_clocks*10);
            if(pads[channel*4]!==1) $fatal(1,"UART channel %0d bad stop",channel);
            $display("UART %0d %02x %0d %0d",channel,value,period_clocks,started); $fflush();
        end
    endtask
    always @(negedge pads[0]) if(reset_n && uart_period[0]>0) decode_uart(0,uart_period[0]);
    always @(negedge pads[4]) if(reset_n && uart_period[1]>0) decode_uart(1,uart_period[1]);
    reg [7:0] command;
    reg [135:0] sent, received;
    integer status, i, cycles, channel, period;
    initial begin
        uart_period[0]=0; uart_period[1]=0;
        #40; reset_n=1; #80;
        $display("READY %0d %0d",DEPTH,USE_LATCHES); $fflush();
        forever begin
            status=$fscanf(32'h80000000,"%s",command);
            if(status!=1) $finish;
            case(command)
                "D": begin
                    status=$fscanf(32'h80000000,"%h %h",external_data,external_mask);
                    if(status!=2) $fatal(1,"bad external pad drive");
                    #1; $display("DRIVE"); $fflush();
                end
                "P": begin $display("PINS %02x %02x %02x",pads,data,oe); $fflush(); end
                "X": begin
                    status=$fscanf(32'h80000000,"%h",sent);
                    if(status!=1) $fatal(1,"bad exchange input");
                    received=0; cs=0; #40;
                    for(i=135;i>=0;i=i-1) begin
                        mosi=sent[i]; #40; sck=1; #1;
                        if(!miso_oe || (miso!==0 && miso!==1)) $fatal(1,"invalid selected MISO");
                        received={received[134:0],miso}; #39; sck=0;
                    end
                    #40; cs=1; #1;
                    if(miso_oe) $fatal(1,"MISO remained enabled after CS");
                    #59; $display("SPI %034x",received); $fflush();
                end
                "W": begin
                    status=$fscanf(32'h80000000,"%d",cycles);
                    if(status!=1 || cycles<1 || cycles>1000000) $fatal(1,"bad wait input");
                    repeat(cycles) @(negedge clk);
                    $display("WAIT"); $fflush();
                end
                "U": begin
                    status=$fscanf(32'h80000000,"%d %d",channel,period);
                    if(status!=2 || channel<0 || channel>1 || period<0 || period>65535) $fatal(1,"bad UART monitor input");
                    uart_period[channel]=period; $display("MONITOR"); $fflush();
                end
                "Q": begin $display("BYE"); $fflush(); $finish; end
                "T": begin $display("TIME %0d",$time); $fflush(); end
                default: $fatal(1,"unknown bridge command");
            endcase
        end
    end
endmodule
