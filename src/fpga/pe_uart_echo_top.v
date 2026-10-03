`timescale 1ns/1ps
// Portable FPGA bring-up top: two independent fixed UART RX->TX echo paths.
// No pin locations, clock source, voltage standard or board identity assumed.
module pe_uart_echo_top #(
    parameter integer CLOCK_HZ=50000000,
    parameter integer BAUD_0=115200, BAUD_1=57600,
    parameter integer FIFO_DEPTH=4
) (
    input wire clk_i, input wire reset_n_i,
    input wire [1:0] channel_reset_n_i,
    input wire [1:0] uart_rx_i,
    output wire [1:0] uart_tx_o,
    output wire [1:0] ready_o,
    output wire [1:0] activity_o,
    output wire [1:0] error_o
);
    localparam integer AW=(FIFO_DEPTH<=1)?1:$clog2(FIFO_DEPTH);
    genvar g;
    generate for(g=0;g<2;g=g+1) begin: channels
        localparam integer BAUD=(g==0)?BAUD_0:BAUD_1;
        // Wide constant arithmetic avoids truncating the clock/baud calculation.
        localparam [63:0] BIT_CLOCKS=(64'd1*CLOCK_HZ+BAUD/2)/((BAUD>0)?BAUD:1);
        wire live;
        wire [7:0] rx_data;
        wire [AW:0] rx_count;
        wire tx_accept,rx_accept,tx_pin,tx_oe,tx_done;
        wire false_start,bad_stop,overrun,rx_error,tx_error;
        reg activity_q,error_q;
        pe_reset_release reset_path (
            .clk_i(clk_i),.asynchronous_reset_n_i(reset_n_i && channel_reset_n_i[g]),.reset_n_o(live)
        );
        pe_uart_rx_demo #(.FIFO_DEPTH(FIFO_DEPTH)) receiver (
            .clk_i(clk_i),.reset_n_i(live),.execution_enable_i(1'b1),
            .asynchronous_rx_i(uart_rx_i[g]),.bit_clocks_i(BIT_CLOCKS[15:0]),
            // Pop iff the transmitter actually accepts the offered byte. The
            // FIFO has no empty bypass; receive and forwarding remain distinct.
            .host_pop_i(tx_accept),.host_data_o(rx_data),.host_accept_o(rx_accept),
            .host_retry_flush_o(),.host_would_block_o(),.rx_count_o(rx_count),
            .commit_i(1'b0),.image_ready_i(1'b0),.timeout_i(16'd1),.flush_rx_i(1'b0),
            .activation_complete_i(1'b0),.activation_failed_i(1'b0),
            .commit_accept_o(),.commit_reject_o(),.boundary_capture_o(),.held_o(),.error_o(rx_error),.safe_o(),.timeout_o(),
            .input_ready_o(),.armed_o(ready_o[g]),.frame_active_o(),.frame_start_o(),.frame_done_o(),.byte_accept_o(),
            .false_start_o(false_start),.framing_error_o(bad_stop),.overrun_o(overrun),.invalid_baud_o()
        );
        pe_uart_tx_demo #(.FIFO_DEPTH(FIFO_DEPTH)) transmitter (
            .clk_i(clk_i),.reset_n_i(live),.execution_enable_i(1'b1),.bit_clocks_i(BIT_CLOCKS[15:0]),
            .host_push_i(rx_count!=0),.host_data_i(rx_data),.host_accept_o(tx_accept),
            .host_retry_flush_o(),.host_would_block_o(),.tx_count_o(),
            .commit_i(1'b0),.image_ready_i(1'b0),.timeout_i(16'd1),.flush_tx_i(1'b0),
            .activation_complete_i(1'b0),.activation_failed_i(1'b0),
            .commit_accept_o(),.commit_reject_o(),.boundary_capture_o(),.held_o(),.error_o(tx_error),.safe_o(),
            .frame_start_o(),.frame_done_o(tx_done),.invalid_baud_o(),.tx_data_o(tx_pin),.tx_oe_o(tx_oe)
        );
        // Board-facing UART TX is push-pull and idles high, including reset.
        assign uart_tx_o[g]=tx_oe?tx_pin:1'b1;
        assign activity_o[g]=activity_q;
        assign error_o[g]=error_q;
        always @(posedge clk_i or negedge live) begin
            if(!live) begin activity_q<=0; error_q<=0; end
            else begin
                if(tx_done) activity_q<=!activity_q;
                if(false_start || bad_stop || overrun || rx_error || tx_error) error_q<=1;
            end
        end
`ifndef SYNTHESIS
        initial if(CLOCK_HZ<=0 || BAUD<=0 || BIT_CLOCKS<8 || BIT_CLOCKS>65535)
            $fatal(1,"FPGA echo clock/baud must yield 8..65535 system clocks per bit");
        // The bridge has no storage: both sides must commit the same byte.
        always @(posedge clk_i) if(live && tx_accept!==rx_accept)
            $fatal(1,"UART echo bridge committed only one side");
`endif
    end endgenerate
endmodule
