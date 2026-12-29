/*
 * Copyright (c) 2026 Tiny Tapeout B.V.
 * SPDX-License-Identifier: Apache-2.0
 */

`default_nettype none

// Black-box declaration of the IHP SRAM macro, for synthesis and linting.
// The layout comes from the PDK (MACROS in src/config.json). Simulation uses
// the IHP behavioural model in test/sram_model instead, so this file is skipped
// when SIM is defined.
// Taken from github.com/TinyTapeout/ttihp-cmos5l-sram-example with the size changed.
`ifndef SIM
`ifndef PE_SIM_FLOP_STORE
/* verilator lint_off UNDRIVEN */
/* verilator lint_off UNUSEDSIGNAL */
(* blackbox *)
module RM_IHPSG13_1P_4096x8_c3_bm_bist (
    input  wire        A_CLK,
    input  wire        A_MEN,
    input  wire        A_WEN,
    input  wire        A_REN,
    input  wire [11:0] A_ADDR,
    input  wire [7:0]  A_DIN,
    input  wire        A_DLY,
    output wire [7:0]  A_DOUT,
    input  wire [7:0]  A_BM,
    input  wire        A_BIST_CLK,
    input  wire        A_BIST_EN,
    input  wire        A_BIST_MEN,
    input  wire        A_BIST_WEN,
    input  wire        A_BIST_REN,
    input  wire [11:0] A_BIST_ADDR,
    input  wire [7:0]  A_BIST_DIN,
    input  wire [7:0]  A_BIST_BM
);
endmodule
/* verilator lint_on UNUSEDSIGNAL */
/* verilator lint_on UNDRIVEN */
`endif
`endif
