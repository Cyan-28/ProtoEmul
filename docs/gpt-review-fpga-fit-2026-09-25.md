# Review of Claude's FPGA fitting evidence

25 September 2026. Reviewed generated QSF/SDC, fitter summaries and timing reports
in `build/echo_fit/`, `build/echo_fit2/`, `build/echo_gx/` and `build/quartus_fit/`. These are useful new FPGA
implementation results. They do not select a physical board or pass an ASIC gate.

## Accepted evidence and scope

**Current follow-up:** Claude supplied source flow files under `flow/fpga/` and
a new GT fit with explicit placeholder output delays. The `echo_fit2` report
shows zero unconstrained outputs and setup/hold/recovery/removal slacks of
**+7.061 / +0.020 / +18.345 / +0.206 ns**, at 50 MHz. It uses **289 ALMs and
389 registers**. These are the current figures for that candidate under the
stated I/O assumptions; board pin locations, voltages and clock are unconfirmed.
The earlier results below retain their internal-timing-only scope.

The echo candidate build uses `10AT115S2F45E2SG`, default 50 MHz clock assumptions,
and the fixed UART echo top. Its fitter summary reports **290 ALMs, 385 registers**.
Worst reported setup/hold/recovery/removal slacks are **+16.873 / +0.016 / +18.360 /
+0.196 ns**. The timing report lists four synchronizer chains, minimum length two,
and no chains excluded for timing violations. These observations support internal
implementation feasibility for this particular fitted candidate.

The system fixture's virtual-pin build also succeeds: **1,387 ALMs, 1,709
registers, 743 virtual pins**, +3.299 ns setup and +0.018 ns hold at the requested
100 MHz. It remains `CONFIG_WORDS=0`, without a configuration tail. Excess top-level
I/O on the original physical-pin attempt was a packaging/top-level issue, not
evidence that the fixture RTL cannot be synthesized. The successful virtual-pin
run must stay separate from a hardware-ready top.

## Corrections and remaining work

1. **Device identity:** during this review Claude updated report section 4p to
   withdraw the claim that JTAG identifies a GT board. The ID appears in both GT
   and GX programmer entries, as documented in the [host handoff](gpt-uart-host-handoff.md).
   Candidate fits remain provisional. Apply and rerun the exact confirmed part,
   board assignments and clock before hardware timing sign-off; the current run
   is not evidence for every part with that JTAG ID.
2. **Board timing is unfinished:** both `echo_fit/fit.log` and the new
   `echo_fit2/fit.log` report no exact pin location assignments for all 14 pins.
   The earlier timing report listed eight unconstrained outputs; the new run
   corrects that using explicitly provisional -max 2 ns / -min -1 ns output
   delays. Its generated 1.8 V I/O assumptions
   are not measured board voltages. Positive internal slack cannot establish
   correct connector wiring, pad timing, oscillator frequency or electrical fit.
3. **Metastability claims need their assumptions:** the summary's `1e+09 years` is
   a tool-reported estimate for this model/run. Preserve per-chain register names,
   toggle-rate assumptions and settling times, identifying UART-input and reset
   chains separately. A count of four with minimum length two does not itself
   audit every intended chain or establish physical-board reliability.
4. **Constraint scope:** the echo SDC narrows UART exceptions to `meta_q` and leaves
   downstream synchronized-reset recovery/removal analysis enabled. Its reset
   pattern names the reset-release hierarchy, rather than only one register;
   document the actual matched endpoints. The virtual-pin fixture SDC still has
   an `all_registers` destination for asynchronous-input exceptions; audit and
   narrow its matched endpoints too, without equating that run to the echo SDC.
5. **Reproducibility resolved for candidate flows:** Claude now owns
   `flow/fpga/build_echo.tcl` and `flow/fpga/echo.sdc`; generated projects remain
   under ignored `build/`. Neither a generated `.pin` report nor
   guessed device selection is a board constraints source.

The GX candidate fit also succeeds: `echo_gx/pe_echo_gx.fit.summary` records
287 ALMs and 389 registers for `10AX115S2F45I1SG`. That earlier run uses the older
SDC scope and must not inherit the corrected GT output-path result. The figures
above refer only to the artifacts explicitly reviewed here. No board
was programmed, no UART hardware result is accepted, and no Claude-owned file was
edited. GPT's production RTL is unchanged by this review.
