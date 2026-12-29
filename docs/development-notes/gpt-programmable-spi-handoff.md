# Programmable SPI master prototype

26 September 2026. An uploaded **11-word program** now performs eight-bit,
full-duplex SPI master mode-0 transactions while the peer executes UART TX.
It uses the existing loader, private banks, guard, FIFOs and timer/shift runtime,
with a generic paired-phase transfer extension. No dedicated SPI framing state
machine was added. This is provisional program-fit and simulation evidence,
not final ISA selection or a physical feasibility verdict.

Follow-up: [two- and four-byte CS bursts](gpt-spi-burst-handoff.md) now pass using
the same RTL. The single-byte scope and results below describe this initial milestone.

## Program and wire contract

The [program](../../programs/spi_master_mode0_proto.asm) declares idle pins and SAFE,
pops a TX byte, asserts chip select, launches sixteen half-cycle events and waits.
It then releases chip select, reads the eight received bits, delivers the byte to
the RX FIFO and declares SAFE again. Each transaction carries one byte; chip select
returns high between bytes. A full RX FIFO blocks PUSH after chip-select release,
so the response is preserved and no new transaction starts until space is available.

| Local pin | Function | Direction |
|---|---|---|
| 0 | MOSI, transmitted data | Output |
| 1 | SCLK, serial clock | Output |
| 2 | MISO, received data | Input through existing synchronizer |
| 3 | Active-low chip select | Software-controlled output |

Mode 0 means idle-low clock, sampling on the rising edge and preparing data on
the falling edge. The independent peripheral model follows that convention.
[Microchip SPI transfer modes](https://onlinedocs.microchip.com/oxy/GUID-A299F4E7-F38C-4DF5-96C0-A87B9F519156-en-US-4/GUID-8A5B8750-B99E-4176-834E-E44E98F4A098.html).

Configuration is width 8, MSB first, count 16, first delay H and period H. The
supplied tests exercise H=4 and H=7 system clocks, giving an SCLK period of 2H.
Launch preloads the first MOSI bit and low SCLK; the first rising edge comes H
clocks later. MOSI remains stable throughout each high phase. CS is asserted
before launch and released by software after the final falling edge.

MISO uses the two-stage input synchronizer, not a direct pad sample at SCLK.
The simulation peripheral changes MISO on each falling edge and meets the tested
half-period budget. H>=4 is the provisional program contract, not board timing
sign-off or a maximum SPI-rate claim. Pad delays, peripheral clock-to-output,
setup/hold and metastability still need a real device/board timing budget.

Supported evidence is mode 0, eight bits, MSB first, one byte per CS assertion.
Modes 1/2/3, peripheral/slave operation, multi-byte CS bursts and wider SPI words
have not been verified. Both channels can run the same RTL, but this wire test
uses channel 0 for SPI and channel 1 for UART; a two-SPI-channel test is still open.

## Generic paired transfer

`PXFER count` occupies even encodings **7040..707e**. Bits 5:0 encode an even
half-cycle count; zero selects the image's configured count. Odd encoded counts
trap, and the assembler rejects them. The runtime rejects zero or odd effective
counts without partial launch. Thus the six-bit count currently supports at most
62 half-cycles / 31 sampled bits; a 32-bit paired transfer needs a future count
extension. Existing XFER encodings and timing remain unchanged.

At an accepted launch, the runtime captures paired mode and starts phase zero.
Each accepted timer event toggles phase. On phase zero it samples RX and advances
TX once; the channel raises SCLK while retaining its already-presented MOSI bit.
On phase one, the channel lowers SCLK and presents the next TX bit, while SHIFT
holds. An even count ensures the last event returns SCLK low. Event vetoes hold
phase, count and shift state together. Clock transitions remain registered pin
data on the system clock; they do not create a generated RTL clock domain.

`pe_transfer_engine` and `pe_channel` add `ALLOW_PAIRED` (default 0) and a launch
mode input. The engine exposes captured `paired_o` / `phase_o`; the channel uses
them for local routing. With the default parameter, the added input is ignored.
GPT's legacy runtime/channel fixtures tie it low. The programmable top opts in,
and the sequencer's new `paired_o` selects PXFER. The decoder cannot select both
paired and receive-only mode; direct event-interface callers must likewise keep
these modes mutually exclusive. Direct PIN instructions remain available, so a
program must avoid interfering with its own active transfer.

The selected mode persists until the next launch or initialization. Normal UART
launches capture paired=false and restore their existing local-pin-0 serial route.
No new configuration-tail word or host-command format was introduced. The CLI now
also accepts `--width` and `--msb-first`; old defaults remain width 16 / LSB first.

## Lifecycle behavior

Accepted paired transfers progress autonomously while execution enable is low.
The clock reaches idle, but CS stays asserted until the program can execute its
release instruction. That is an unsafe replacement point. An accepted commit
with execution still disabled expires on the configured system-clock deadline;
ERROR holds CS/SCLK and other pin state. Local reset releases local outputs,
abandons the incomplete transaction and queued local bytes, and permits reload.
The peer continues throughout these events.

With normal execution, a mid-byte commit drains the old transaction, releases CS,
delivers its RX response and captures at SAFE. A new image then changes H while
the peer keeps transmitting. There is no rollback or automatic CS release on
timeout, and this software program does not force SAFE while waiting on a full
RX FIFO. Host backpressure can therefore make a pending update time out.

## Reproduction and evidence

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File ./run-programmable-spi.ps1 -Mutations
powershell -NoProfile -ExecutionPolicy Bypass -File ./run-programmable-proto.ps1 -Mutations
powershell -NoProfile -ExecutionPolicy Bypass -File ./run-seq-model.ps1 -Mutations
powershell -NoProfile -ExecutionPolicy Bypass -File ./run-programmable-rx.ps1 -Stream -Mutations
powershell -NoProfile -ExecutionPolicy Bypass -File ./run-runtime-smoke.ps1 `
  -IcarusBin .local-tools/iverilog/ucrt64/bin -RuntimeBin C:/msys64/ucrt64/bin

# With a Python interpreter on PATH:
python tools/assembler/proto_asm.py programs/spi_master_mode0_proto.asm `
  --out-dir build/programmable-spi/example --depth 16 --channel 0 --bank 1 `
  --tag 0x301 --period 4 --count 16 --width 8 --msb-first
```

The SPI runner uses Python image generation, Icarus simulation and Yosys structural
checks. Sources are pinned in [programmable-spi-sources.sha256](../../archive/docs/programmable-spi-sources.sha256).
Logs and generated commands/images are in `build/programmable-spi/`.

All three storage variants pass **557 full-duplex exchanges** and decode **419
peer UART frames** each. The test covers all TX byte values, independently varied
MISO replies, exact high/low clock cadence, MOSI stability, CS setup/hold and edge
counts, RX FIFO backpressure, live H=4-to-H=7 replacement, disabled execution,
the exact 32-system-clock timeout, and independent local-reset recovery.

| Storage | Checks | Full-duplex SPI bytes | Peer UART frames |
|---|---:|---:|---:|
| 32-word latch | 192,114 | 557 | 419 |
| 16-word latch | 191,938 | 557 | 419 |
| 16-word DFF | 191,938 | 557 | 419 |

The peripheral derives expected MOSI from acknowledged host bytes and generates
MISO from a transaction-index pattern. It observes only CS/SCLK/MOSI wires for
protocol decoding; it does not consult internal SHIFT data or GPT's model to
derive expected bytes. The host response scoreboard checks the actual RX FIFO.
Three scratch mutants are assertion-detected: wrong SHIFT phase, wrong first-bit
preload, and releasing CS before WAIT completes. Tool errors cannot count as
mutation detection.

The runtime unit test passes **22,284 checks**, including every six-bit paired
count, captured mode, backpressured events and initialization. Existing runtime
activation, channel and synchronized-input/configured-image tests pass. Six
assembler tests and exhaustive 16-bit decode tests at both depths pass, as do
the previous programmable UART TX tests and their two mutants. The sequencer
model matches 49,152 cycles / 98,304 output comparisons, with eleven software
tests and three detected mutations; every trace retires all nineteen operation
classes. Trace schema 4 now has 88 input bits and 72 output bits.

Streaming UART RX also passes all three variants and its three overflow mutants:
566 received bytes and 1,531 peer UART frames per variant, with five expected drops.

Yosys hierarchy/connectivity, zero-combinational-loop and latch-expectation checks
pass for 32-word latch, 16-word latch and 16-word DFF variants. This is not mapped
area, latch timing, independent acceptance, FPGA fitting or a board SPI result.

## Claude handoff and remaining work

Changed production blocks: transfer engine, channel, prototype sequencer and
programmable top. Added ports are opt-in/default-off for legacy event-interface
instances. Source manifests have been refreshed; dependent proofs and physical
measurements must be rerun against these hashes. Claude-owned tests, reports and
flow files have not been edited.

Please independently check SPI mode-0 timing and full-duplex bit order, first-bit
preload, even-count rejection, captured mode, pin ownership and lifecycle races.
Include capture/timeout versus launch pin preload in the proof obligations, plus
returning a channel from paired transfers to ordinary UART. Charge the new mode/
phase state, serial-input selection and launch/event pin multiplexers in the full
top measurement. The 11-word SPI result complements separate 12-word UART programs;
it does not prove all required protocols or select a 16-word physical branch.

Remaining protocol work includes broader SPI modes/transactions and I2C open-drain,
ACK/NACK, stretching and recovery. Real host SPI framing/status access, the target
process gate, exact board constraints and hardware measurements are still open.
