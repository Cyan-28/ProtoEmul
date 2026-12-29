`timescale 1ns/1ps
// The next few bytes of a queue whose store is slow, ready to be taken at once.
module pe_queue_front (
    input wire clk_i, input wire reset_n_i,
    input wire clear_i,               // forget everything, including bytes on their way
    input wire asked_i,               // a read for this queue was sent to the memory's input registers
    input wire [7:0] data_i,          // arrives three clocks after that
    input wire take_i, output wire [7:0] head_o,
    output wire [2:0] count_o,        // bytes ready
    output wire room_o                // another read may be asked for
`ifdef FORMAL
    , output wire [40:0] state_o      // for formal/long_queues_fv.sv only
`endif
);
    reg [7:0] bytes [0:3];
    reg [2:0] write_q, read_q;
    reg [2:0] coming_q;
`ifdef FORMAL
    assign state_o = {bytes[3], bytes[2], bytes[1], bytes[0], write_q, read_q, coming_q};
`endif
    assign count_o = write_q - read_q;
    assign head_o = bytes[read_q[1:0]];
    wire [2:0] taken = count_o + {2'b0, coming_q[0]} + {2'b0, coming_q[1]} + {2'b0, coming_q[2]};
    assign room_o = !taken[2];
    always @(posedge clk_i) if (coming_q[2]) bytes[write_q[1:0]] <= data_i;
    always @(posedge clk_i or negedge reset_n_i) begin
        if (!reset_n_i) begin write_q <= 0; read_q <= 0; coming_q <= 0; end
        else if (clear_i) begin write_q <= 0; read_q <= 0; coming_q <= 0; end
        else begin
            coming_q <= {coming_q[1:0], asked_i};
            write_q <= write_q + {2'b0, coming_q[2]};
            read_q <= read_q + {2'b0, take_i};
        end
    end
endmodule
