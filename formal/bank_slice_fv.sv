// pe_program_bank_slice gives exactly what the real bank gives, for any fixed read address.
// The clock and every write input are free, so transparency is covered as well.
module bank_slice_fv #(parameter integer DEPTH = 48, USE_LATCHES = 1) ();
    localparam AW = (DEPTH > 32) ? 6 : 5;
    (* gclk *) reg gclk;
    (* anyseq *) wire clk, enable;
    (* anyseq *) wire [AW-1:0] write_addr;
    (* anyseq *) wire [15:0] write_data;
    (* anyconst *) wire [AW-1:0] read_addr;
    wire [15:0] real_data, slice_data, real_2, slice_2;
    pe_program_bank #(.DEPTH(DEPTH), .USE_LATCHES(USE_LATCHES)) bank (.clk_i(clk), .write_enable_i(enable),
        .write_addr_i(write_addr), .write_data_i(write_data), .read_addr_i(read_addr), .read_data_o(real_data), .read_addr_2_i(read_addr), .read_data_2_o(real_2));
    pe_program_bank_slice #(.DEPTH(DEPTH), .USE_LATCHES(USE_LATCHES)) slice (.clk_i(clk), .write_enable_i(enable),
        .write_addr_i(write_addr), .write_data_i(write_data), .read_addr_i(read_addr), .read_data_o(slice_data), .read_addr_2_i(read_addr), .read_data_2_o(slice_2));
    // The memory starts with unknown contents, the same in both.
    reg past = 0;
    always @(posedge gclk) begin
        past <= 1;
        if (!past) assume (real_data == slice_data);
        exact: assert (real_data == slice_data);
        exact_2: assert (real_2 == slice_2);
        changes: cover (past && $changed(real_data) && read_addr == DEPTH - 1);
    end
endmodule
