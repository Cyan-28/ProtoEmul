# Arria 10 UART echo bring-up handoff

25 September 2026. The user reports an available Arria 10 board and unlocked
Quartus Prime. GPT reviewed Claude's synthesis artifacts and delivered a portable
two-port UART echo top. It passes open-source simulation/structural checks and
an additional Quartus Pro 23.3 synthesis run. **No board has been programmed and
no fitted/timed hardware result is claimed.**

## 1. Review of Claude's runs

The artifacts, rather than the older Markdown status summary, establish:

| Project | Top and scope | Result before fitting |
|---|---|---|
| `build/quartus/pe_lint` | `pe_channel`, `INPUT_SYNC=1`; external store | Synthesis successful; 480 combinational ALUTs, 333 registers |
| `build/quartus2/pe_sys` | `pe_system_fixture`, depth 16, DFF storage, `INPUT_SYNC=1`, default `CONFIG_WORDS=0` | Synthesis successful; 1,404 combinational ALUTs, 1,666 registers |

Both use Quartus Prime Pro 23.3.0 Build 104 and device `10AX115S2F45I1SG`.
The first QSF includes `USE_LATCHES=0`, which is not a parameter of `pe_channel`;
Quartus issues Critical Warning 19927. Remove that setting from this particular
project on the next Claude-owned flow revision. The second project legitimately
uses the parameter on the fixture, but has **no configuration tail**; its constant
configuration/startup outputs are expected for `CONFIG_WORDS=0`.

Both logs also flag FIFO pointer-expression narrowing at `pe_fifo.v:41/43`.
The existing wrap logic deliberately bounds the pointers; simulation covers
depths 1, 3 and 4. These warnings are recorded, not suppressed or represented as
a clean lint result. No shared production source was changed in this milestone.

These are FPGA synthesis results, not FPGA fitted ALM counts or CMOS5L ASIC
area/timing evidence. Neither project has a board pin/timing contract that makes
its successful synthesis a hardware-ready build. GPT did not edit either project.

## 2. Portable echo top

[`pe_uart_echo_top.v`](../../src/fpga/pe_uart_echo_top.v) instantiates two independent
fixed RX/TX demo pairs. Each received byte is forwarded from the RX FIFO to the
TX FIFO only when the transmitter accepts it. If TX is full, RX retains its head.
The bridge adds no payload register and commits both FIFO handshakes on one edge.

This uses the previously tested fixed UART framing controllers. It does not
instantiate the programmable channel, banks, loader, host SPI or final sequencer.
The duplicated TX/RX resources are suitable for FPGA bring-up, not a proposed
replacement for the ASIC's generic resource architecture or its area ledger.

| Port | Meaning |
|---|---|
| `clk_i` | External system clock; no PLL or generated clock in this top |
| `reset_n_i` | Global asynchronous reset request, active low |
| `channel_reset_n_i[1:0]` | Independent active-low local reset requests; tie unused requests high |
| `uart_rx_i[1:0]` | Two independently synchronized UART inputs |
| `uart_tx_o[1:0]` | Two push-pull echo outputs, idle high including reset |
| `ready_o[1:0]` | RX is armed for a fresh start; goes low while receiving/reacquiring |
| `activity_o[1:0]` | Toggles on each completed transmitted frame |
| `error_o[1:0]` | Sticky false-start/framing/overrun/lifecycle error, cleared by that port's reset |

[`pe_reset_release.v`](../../src/fpga/pe_reset_release.v) asserts each port's internal
reset asynchronously and releases it after two clock edges. A local reset does
not reset the peer. These registers carry preservation/synchronizer attributes;
the final Quartus flow must verify recognition and placement. There is no button
debouncer or board-specific clock/reset conditioning yet.

Default parameters are `CLOCK_HZ=50000000`, `BAUD_0=115200`, `BAUD_1=57600`,
and FIFO depth 4. Rounded division gives 434 and 868 clocks per bit. The clock
parameter must match the actual supplied clock before hardware use; 50 MHz here
is a **development default**, not a discovered board oscillator frequency.
Simulation rejects divisors outside 8..65535.

The RX recovery contract still requires ten idle bit periods after reset or a
framing error. The TX demo inserts two system clocks between frames, so an
unbounded back-to-back input stream at the same baud will eventually exceed the
echo path's throughput. Use paced traffic, such as send a byte and wait for its
echo, for initial hardware checks. The tests below use finite bursts with drain
intervals; no unlimited-throughput or flow-control claim follows.

## 3. Reproduce the checks

Source list: [fpga-echo.f](../../archive/fpga-echo.f).
Hashes: [fpga-echo-sources.sha256](../../archive/docs/fpga-echo-sources.sha256).

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File ./run-fpga-echo-smoke.ps1 `
  -IcarusBin .local-tools/iverilog/ucrt64/bin -RuntimeBin C:/msys64/ucrt64/bin
```

Icarus Verilog 13.0, `-g2012 -Wall`, no compiler warnings:

| FIFO depth | Checks | Decoded echoes, ports 0 / 1 | Result |
|---|---:|---:|---|
| 1 | 2,335 | 259 / 321 | PASS |
| 3 | 2,333 | 259 / 321 | PASS |
| 4 | 2,333 | 259 / 321 | PASS |

The bench drives independent external UART waveforms and independently decodes
both TX pins. Both ports echo all 256 payload values. Burst lengths scale with
FIFO depth to exercise TX backpressure. Other cases cover an input frame aborted
by a sub-clock local reset, continued peer reception, bad framing, sticky status,
fresh traffic after recovery, and exact two-clock reset release. The test periods
are 8 and 13 clocks per bit; Quartus synthesis uses the default 434/868 periods.

Four temporary mutants are rejected: complemented echo payload; RX pop without
TX acceptance; coupling both local resets together; and asynchronous reset
deassertion. The partial-bridge mutant initially exposed insufficient pressure in
the test bursts; the final depth-scaled bursts detect it. A detected mutation
requires successful compilation and an explicit assertion failure, not a tool
crash. Generated copies/logs are under `build/fpga-echo/mutations/`.

Yosys 0.69+150 checks the flattened top at FIFO depths 1, 3 and 4 with `proc;
flatten; opt; check -assert; select -assert-none t:$dlatch t:$adlatch; scc -expect 0`.
All pass with no inferred latches or combinational loops. In particular, the
data-on-accepted-pop bridge creates no readiness feedback loop.

For the additional vendor synthesis check:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File ./run-quartus-echo-synth.ps1 `
  -QuartusBin C:/intelFPGA_pro/23.3/quartus/bin64
```

This creates only `build/fpga-echo/quartus/pe_echo`. The device matches Claude's
project as a synthesis reference; it does not establish the physical board's part.
The script uses relative source paths because Tcl `file normalize` mishandled
this machine's OneDrive path. The process-local environment selects the requested
Pro installation and restores the previous environment afterward; another installed
Lite version is not used. `SYNTHESIS=1` excludes developer assertions explicitly.

The final Quartus run succeeds: **471 combinational ALUTs, 368 registers, six input
and eight output pins**, before fitting. There are no synthesis errors. The log
still contains the two inherited FIFO narrowing warnings and the hierarchy-sweep
warning; unused halves of the demo resources are optimized out. The tool's final
one-line warning count does not replace inspection of those detailed messages.
Reports are under `build/fpga-echo/quartus/`.

## 4. Remaining board work and Claude handoff

Follow-up: [JTAG discovery and paced host checker](gpt-uart-host-handoff.md).
JTAG enumeration now succeeds locally. The user tentatively identifies ReFLEX;
the exact variant, reference design and clock/pin mapping are still unconfirmed.

The exact board model/revision, oscillator pin/frequency, UART connector pins and
I/O voltage standard have been requested and are not yet supplied. The existing
device selection alone is insufficient to infer them. The synthesis project has
no pin, I/O-standard or board timing assignments, and generates no programming
file. It must not be treated as a finished board project.

Once those details are known, Claude owns the board constraints/fitting/timing
flow, with GPT integrating any required top-level clock/reset/pin adaptation.
Verify synchronizer preservation/placement, reset recovery/removal, and clock and
I/O timing with explicit asynchronous-input exceptions; do not replace timing
analysis with broad path exclusions. Then supply the fitted report and concrete
programming artifact for the first physical paced-echo experiment on both ports.

The open-source regressions remain the functional verification path. Quartus adds
FPGA implementation evidence; it does not satisfy the separate Tiny Tapeout
template, ASIC storage, latch/timing or full-chip feasibility gates. Final ISA,
program fit, programmable UART integration and host SPI remain outstanding.
