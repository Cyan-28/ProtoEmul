`timescale 1ns/1ps
// Generic autonomous DIV/CNT/SHIFT bundle, with atomic launch and synchronous
// activation initialization. No protocol framing, instruction decoder or pad mux.
module pe_transfer_engine #(
    parameter integer DIV_WIDTH=16,
    parameter integer CNT_WIDTH=6,
    parameter integer PINS=4,
    parameter integer ALLOW_PAIRED=0, STEADY_CONFIG=0
) (
    input wire clk_i, input wire reset_n_i,
    input wire initialize_i,
    input wire stop_i,                // end a running transfer early; takes effect one clock later
    // Registered lifecycle hold only, NOT combinational capture/timeout.
    input wire hold_i, input wire timer_enable_i,
    input wire launch_i, input wire instruction_allow_i,
    input wire [DIV_WIDTH-1:0] first_delay_i, input wire [DIV_WIDTH-1:0] period_i,
    input wire [CNT_WIDTH-1:0] count_i,
    input wire [1:0] width_i, input wire lsb_first_i,
    input wire [31:0] tx_data_i, input wire serial_i,
    output wire launch_ready_o, output wire launch_effect_o,
    output wire launch_accept_o, output wire launch_invalid_o,
    output wire event_effect_o, input wire autonomous_allow_i,
    output wire event_accept_o, output wire done_o,
    output wire quiescent_o, output wire active_o,
    output wire serial_o, output wire [31:0] tx_data_o, output wire [31:0] rx_data_o,
    output wire [DIV_WIDTH-1:0] delay_remaining_o,
    output wire [CNT_WIDTH-1:0] count_remaining_o,
    // Already synchronized levels. Observations are not permission to launch.
    input wire [PINS-1:0] levels_i,
    output wire [PINS-1:0] rising_o, output wire [PINS-1:0] falling_o,
    input wire paired_i,
    output wire paired_o, phase_o
);
    reg [1:0] width_q;
    reg lsb_first_q;
    reg paired_q,phase_q;
    // Registered, so a program's stop never feeds back into the event it races with.
    reg stop_q;
    always @(posedge clk_i or negedge reset_n_i)
        if (!reset_n_i) stop_q <= 0; else stop_q <= stop_i && active_o;
    wire paired_request=(ALLOW_PAIRED!=0) ? paired_i : 1'b0;
    wire div_active, cnt_active, timer_valid;
    // With STEADY_CONFIG the delay and period last changed at least a clock before any launch, as
    // in the chip, where they come from the program's bank. Then their tests can be a clock old.
    wire delays_set = (first_delay_i != 0) && (period_i != 0);
    reg delays_set_q;
    always @(posedge clk_i or negedge reset_n_i)
        if (!reset_n_i) delays_set_q <= 0; else delays_set_q <= delays_set;
    wire legal = (STEADY_CONFIG != 0 ? delays_set_q : delays_set) &&
                 (count_i != 0) && (width_i != 2'b11) && (!paired_request || !count_i[0]);
    wire [PINS-1:0] rising, falling;
    assign active_o = div_active || cnt_active;
    assign quiescent_o = !active_o;
    // Readiness is independent of final safety grants; the guard must see an
    // offered effect before deciding whether capture wins this edge.
    assign launch_ready_o = !initialize_i && !active_o && legal &&
                            !stop_q;  // a late stop must not cancel a new transfer
    assign launch_effect_o = launch_i && launch_ready_o;
    assign launch_invalid_o = reset_n_i && launch_i && !legal;
    assign launch_accept_o = launch_effect_o && instruction_allow_i && !hold_i;
    assign event_effect_o = timer_valid && cnt_active;
    assign done_o = event_accept_o && (count_remaining_o == 1);
    assign paired_o=paired_q;
    assign phase_o=phase_q;
    wire shift_event=event_accept_o && (!paired_q || !phase_q);
    always @(posedge clk_i or negedge reset_n_i) begin
        if(!reset_n_i) begin paired_q<=0;phase_q<=0;end
        else if(initialize_i) begin paired_q<=0;phase_q<=0;end
        else if(launch_accept_o) begin paired_q<=paired_request;phase_q<=0;end
        else if(event_accept_o && paired_q) phase_q<=!phase_q;
    end

    always @(posedge clk_i or negedge reset_n_i) begin
        if (!reset_n_i) begin width_q <= 0; lsb_first_q <= 0; end
        else if (initialize_i) begin width_q <= 0; lsb_first_q <= 0; end
        else if (launch_accept_o) begin width_q <= width_i; lsb_first_q <= lsb_first_i; end
    end

    // In the chip the period comes from the running bank's settings, and banks change only when
    // no transfer is running, so the timer need not keep a copy.
    pe_div #(.WIDTH(DIV_WIDTH), .KEEP_PERIOD(STEADY_CONFIG != 0 ? 0 : 1)) divider (
        .clk_i(clk_i), .reset_n_i(reset_n_i), .start_i(launch_accept_o),
        .stop_i(initialize_i || stop_q), .first_delay_i(first_delay_i), .period_i(period_i),
        .periodic_i(1'b1), .enable_i(timer_enable_i && !hold_i),
        .event_ready_i(autonomous_allow_i && cnt_active && !hold_i),
        .last_event_i(count_remaining_o == 1), .start_accept_o(), .start_reject_o(),
        .event_valid_o(timer_valid), .event_accept_o(event_accept_o),
        .active_o(div_active), .remaining_o(delay_remaining_o)
    );
    pe_cnt #(.WIDTH(CNT_WIDTH)) counter (
        .clk_i(clk_i), .reset_n_i(reset_n_i), .start_i(launch_accept_o),
        .stop_i(initialize_i || stop_q), .count_i(count_i), .event_i(event_accept_o),
        .start_accept_o(), .start_reject_o(), .event_accept_o(), .done_o(),
        .active_o(cnt_active), .remaining_o(count_remaining_o)
    );
    pe_shift shift (
        .clk_i(clk_i), .reset_n_i(reset_n_i),
        // Clearing TX must work even if old width was reserved or changed. An
        // initialization is a synchronous zero load at a known valid width.
        .width_i(initialize_i ? 2'b10 : (launch_accept_o ? width_i : width_q)),
        .lsb_first_i(launch_accept_o ? lsb_first_i : lsb_first_q),
        .tx_load_i(initialize_i || launch_accept_o), .tx_data_i(initialize_i ? 32'b0 : tx_data_i),
        .tx_advance_i(shift_event), .rx_clear_i(initialize_i || launch_accept_o),
        .rx_sample_i(shift_event), .serial_i(serial_i), .serial_o(serial_o),
        .tx_data_o(tx_data_o), .rx_data_o(rx_data_o)
    );
    pe_edge #(.PINS(PINS)) edges (
        .clk_i(clk_i), .reset_n_i(reset_n_i), .sample_enable_i(1'b1),
        // Re-prime every held edge, including the release edge. An input change
        // during held initialization cannot become the new image's stale edge.
        .rearm_i(initialize_i || hold_i), .levels_i(levels_i),
        .rising_o(rising), .falling_o(falling), .history_valid_o()
    );
    assign rising_o = rising;
    assign falling_o = falling;
endmodule
