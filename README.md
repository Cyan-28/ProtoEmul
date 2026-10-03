# Protocol emulator ASIC

A programmable protocol engine whose intended contribution is safe, observable
live replacement of one channel while the other keeps running.

## Current direction — 2 October 2026

- **Two independent channels, 6×4 tiles.**
- **Four private 32-word image banks:** active/staging pair per channel.
- Latch-based program storage to measure first; autonomous bit movement.
- Persistent SAFE flag, including idle FIFO and input waits.
- Preserved FIFOs with explicit flush; independent system-clock watchdogs.
- Compositional isolation proofs and strong checks on the swapping channel.

The programmable prototype executes UART TX/RX, mode-0 SPI and host-paced
multi-byte I2C writes/reads and combined write-prefix / one-byte reads with
repeated START, plus bounded I2C bus clear, in developer simulation. UART and SPI programs fit both candidate
depths; the supplied I2C programs require 32 words. A
[first pin-level SPI host](docs/gpt-spi-host-handoff.md) now connects loading,
activation, reset/enable, status and queues in developer simulation. The
[lifecycle extension](docs/gpt-spi-host-lifecycle-handoff.md) adds RX/tag/status
reporting, atomic commit-and-enable, a transport-independent host client and
SPI-driven I2C bus recovery. Remaining adapter/protocol integration,
combined multi-byte I2C reads, target reset/power control, final
ISA, target-process area/timing, complete independent proofs and physical-board
demonstration remain open.

The [judge-readiness checkpoint](docs/gpt-judge-readiness.md) prioritizes CMOS5L
physical closure, a real host-client demonstration and one programmable device-side
personality. It names the checked formal properties and their limits. A Tiny Tapeout
6x4 wrapper now passes integration simulation and maps to 202,874 square micrometres
in the actual CMOS5L nominal library; that number alone is not routed fit or timing.

The [Python client-to-RTL demonstration](docs/gpt-spi-client-rtl-handoff.md) now
passes through real simulated SPI pins: seven image uploads, 26 decoded UART
frames, a live baud-rate replacement, and an unchanged peer stream through swap,
timeout and local-reset recovery. Source hashes are checked across the run.
A physical SPI adapter and board demonstration remain open.

See the [GPT benchmark handoff](docs/gpt-benchmark-handoff.md) for source hashes,
interfaces, build commands, validation and Claude's next tasks.

The [SAFE/drain guard](docs/gpt-guard-handoff.md), added 17 September, also passes
developer simulation: persistent SAFE, effect arbitration, a system-cycle watchdog,
held activation and sticky ERROR. Later channel/prototype milestones integrate it;
it remains separate from the fixed area benchmark.

The [channel queue handoff](docs/gpt-queues-handoff.md), added 24 September, supplies
TX/RX FIFOs, frozen activation-time flush policy, explicit host retry outcomes and
passing guard/queue integration tests. It also records the storage reset correction
from Claude's review. The newer SPI host profile supplies provisional response
framing and command-correlated flush retry responses.

The [DIV/CNT/EDGE handoff](docs/gpt-primitives-handoff.md) adds shared timing,
event-counting and synchronized-input observation primitives. Developer tests
exercise autonomous SHIFT transfers with pauses, backpressure and final-bit
completion. The [UART TX demonstration](docs/gpt-uart-tx-handoff.md) now transmits
FIFO-fed 8N1 frames through a registered pin and passes 1,071 decoded frames in
developer simulation. That demo uses fixed framing control; the newer programmable
UART TX prototype and the fixed UART RX demonstration are linked below.

The [activation controller](docs/gpt-activation-handoff.md) now connects SAFE capture
to real bank promotion, initialization and resident-tag checks. Developer tests
pass with two controllers, real queues/pins and all three storage variants.
Subsequent milestones below add loading, banked configuration and prototype execution.
The [local-reset extension](docs/gpt-local-reset-handoff.md) now tests resetting
either channel through every activation phase while its peer keeps serving queues
and changing images. The fixed area benchmark is unchanged; the integrated store's
extra reset control must be included in the complete-design area projection.
The [runtime initialization handoff](docs/gpt-runtime-handoff.md) adds atomic
DIV/CNT/SHIFT launch, captured transfer settings and synchronous activation-time
clearing/rearming. Two-channel tests preserve queues and pins while the peer keeps
transferring. The newer prototype also initializes its PC and accumulator.
The [loader handoff](docs/gpt-loader-handoff.md) now implements transfer progress,
streaming CRC and per-bank tag/validity, including actual local-reset invalidation.
Its program-only development images load into real storage and activate through
the controller. Later milestones add banked configuration and provisional SPI
host framing; final profile acceptance remains open.
The [assembled channel](docs/gpt-channel-handoff.md) now joins that loader to the
real runtime, queues and pins. Two-channel tests check exact peer bit timing during
loading, activation and reset, plus atomic FIFO-backed launches. Its event interface
now also supports the instruction sequencer in the prototype below.
The [banked configuration extension](docs/gpt-config-image-handoff.md) now loads
timing/format and startup data alongside program words under the same CRC and bank
selector. Its development profile changes actual transfer behavior at activation;
final routing/configuration fields remain to implement.
The [synchronized input path](docs/gpt-input-handoff.md) now feeds RX and EDGE
from external pins, with reset/activation settling and passing two-channel tests.
The [UART RX demonstration](docs/gpt-uart-rx-handoff.md) now validates 8N1 frames,
delivers bytes through the RX FIFO and reacquires after an explicit idle gap.
Tests include back-to-back traffic, errors, FIFO overflow and concurrent peer
reception during commits/reset. Those two demos use fixed framing control;
the newer prototype executes uploaded TX and RX programs.
The [FPGA echo bring-up top](docs/gpt-fpga-echo-handoff.md) connects two independent
UART RX/TX pairs. Open-source wire tests and an Arria 10 Quartus synthesis check
pass. Candidate FPGA fits also pass under stated assumptions. Board-specific
constraints, implementation sign-off and programming await exact board details.
The [paced UART host checker](tools/host/README.md) is ready for the hardware
experiment; its developer fault tests pass. JTAG connectivity is confirmed, but
the exact ReFLEX board variant and UART wiring remain unconfirmed.
The [development image packer](docs/gpt-host-image-handoff.md) now generates
loader transaction plans and configuration tails, with checksums verified against
the RTL. [Claude's new candidate FPGA fits](docs/gpt-review-fpga-fit-2026-09-25.md)
provide internal timing evidence; physical-board constraints remain outstanding.
The [host-to-activation integration](docs/gpt-host-activation-handoff.md) also
passes across all three storage variants, checking loaded configuration and
program readback while the peer continues transferring.
The [instruction-driven UART prototype](docs/gpt-programmable-proto-handoff.md)
now executes uploaded 12-word TX programs on both channels. Wire tests pass for
live baud/stop-bit replacement with continued peer traffic. The instruction
format remains provisional; full-duplex UART and additional protocol modes remain open.
The [executable sequencer model](docs/gpt-sequencer-model-handoff.md) now matches
the RTL over 49,152 cycles at both program depths, including stalled instructions,
traps and initialization. Independent acceptance remains Claude's workstream.
The [programmable RX extension](docs/gpt-programmable-rx-handoff.md) now executes
a 12-word 8N1 receive program. All three storage variants pass byte, framing,
FIFO-stall and live-replacement tests with continued peer TX traffic. This receive
program requires an idle gap between frames. The newer
[streaming RX program](docs/gpt-streaming-rx-handoff.md) accepts back-to-back 8N1
frames, with explicit FIFO-overflow reporting and idle-gap recovery after errors.
An [11-word SPI master program](docs/gpt-programmable-spi-handoff.md) now passes
mode-0 full-duplex byte tests in all three storage variants, including live clock
rate replacement while the peer UART runs. [Two- and four-byte CS bursts](docs/gpt-spi-burst-handoff.md)
also pass host-stall, live-replacement and timeout tests using the same RTL.
The original programs use 16 and 26 words respectively. A subsequent
[bounded loop extension](docs/gpt-sequencer-loop-handoff.md) fits fixed bursts of
1..255 bytes in 13 words, reopening the 16-word program-fit option. Other SPI
modes and host-selected transaction lengths remain open. A subsequent
[31-word I2C write-address probe](docs/gpt-i2c-probe-handoff.md) passes ACK/NACK,
clock-stretching, STOP and update tests at depth 32. A
[32-word host-paced I2C write program](docs/gpt-i2c-write-handoff.md) now adds
payload bytes, host-selected STOP and automatic STOP on address/data NACK. Both
32-word storage implementations pass. A subsequent
[30-word direct-read program](docs/gpt-i2c-read-handoff.md) receives one byte using
the generic SAMPLESHIFT extension and sends final NACK/STOP. The subsequent
[32-word host-paced read program](docs/gpt-i2c-multiread-handoff.md) receives
multiple bytes within one transaction, using existing instructions. Both 32-word
storage variants pass lengths through 256 bytes, host/RX stalls and update/timeout
tests while peer UART continues. A separate
[32-word combined-transfer program](docs/gpt-i2c-combined1-handoff.md) adds a
write prefix, repeated START and a one-byte read without changing the ISA or RTL.
Its host must explicitly send STOP after success or target NACK. A separate
[27-word bus-clear program](docs/gpt-i2c-bus-clear-handoff.md) now attempts nine
clocks and STOP with the target fault preserved through controller reset.
The host arms the existing successor-update watchdog before enabling recovery.
Both storage variants pass successful recovery followed by real reads, and
bounded failure while UART continues. Combined multi-byte reads and physical
target reset/power control remain open. These results are simulation evidence.
Claude's independent UART decoder also passes; see the
[GPT review of Claude's evidence](docs/gpt-review-claude-2026-09-24.md) for scope and
remaining verification-harness issues.

## Documents

- [Revised proposal and conditional schedule](protocol-emulator-proposal.md)
- [Architecture direction and proof obligations](docs/architecture.md)
- [Verification plan](docs/verification-plan.md)
- [Source audit and review resolution](docs/source-audit.md)
- [GPT/Claude work split and handoff](docs/work-split.md)

The user has authorized local implementation. Claude's flow
work first hardens the unmodified CMOS5L template. After that passes, measure the
four private program banks plus one SHIFT against the proposal's **six nominal
tile-equivalent** ceiling.

Exceeding that ceiling with viable latches triggers a 16-word latch trial;
unsupported or untimeable latches trigger **16-word DFFs** even if area passed.
Both require measured full-block area/timing and actual program fit.

Week 5 hardens one functional channel and projects the complete design: **C ≤ 8,
H ≤ 4, 2C + H ≤ 20 tile equivalents**, with four reserved for integration/routing.
Count unfinished blocks explicitly. A failed projection starts the fixed UART TX
beacon fallback evaluation then, rather than waiting for week-11 integration.
Repeat the check at each milestone. No baseline or fallback fit is assumed.

SPI flush conflicts return explicit `RETRY_FLUSH` responses with no queue effect.
Week 16 produces a short, demonstration-led submission summary linking the full
working plan and evidence. Markdown sources use UTF-8 without BOMs.

The official brief requires an open-source submission by 18 January 2027 and
currently permits 6×4 tiles. An 8×4 allocation is tentative.
[Competition brief](https://blog.janestreet.com/protocol-emulator-asic-competition/)

## Prior thesis material

Resolved local paths:

```text
C:\Users\hsyad\OneDrive\Year 4 - ADIC\MSC_PROJECT\local_git\prj_gp3
C:\Users\hsyad\OneDrive\Year 4 - ADIC\MSC_PROJECT\actualWriteup\experiemental\thesis_final.pdf
```

The source audit used Chapters 4, 6, 8 and 9 in TeX and the original controller/socket
RTL. The final PDF was located but not rendered or checked against those sources.
