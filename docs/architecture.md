# Architecture direction after review

Revised 16 September 2026. This records the planning decisions and proof obligations.
The user has subsequently authorized local implementation. The first
[storage/SHIFT benchmark](development-notes/gpt-benchmark-handoff.md) is implemented and passes its
developer smoke tests; full-channel RTL, model, ISA, physical results and proofs
remain outstanding.
The [SAFE/drain guard handoff](development-notes/gpt-guard-handoff.md), added 17 September, supplies
an implemented event-level arbiter/watchdog component with passing developer tests.
It still requires complete channel integration and independent verification.
The [proposal](development-notes/protocol-emulator-proposal.md) owns scope, area comparisons and schedule.

24 September implementation extension: the [activation controller](development-notes/gpt-activation-handoff.md)
now orders bank promotion, one-cycle execution initialization, resident checks and
release after SAFE capture. Two-controller developer tests use the real program
store, queues and pin registers. Loader/CRC, banked configuration/metadata and the
execution engine are still missing; this is not yet complete-image activation.

The [local-reset extension](development-notes/gpt-local-reset-handoff.md) adds independent bank-pointer
and pending-write reset to the integrated store. Two-channel tests preserve peer
fetch, queues and drivers while one channel resets and reloads. Loader invalidation
is still supplied by the fixture; reset-source timing and runtime reset integration
remain obligations. The fixed storage-area benchmark remains unchanged.

The [runtime extension](development-notes/gpt-runtime-handoff.md) connects synchronous activation
initialization to DIV/CNT/SHIFT/EDGE and validates their common launch bundle.
It clears observable primitive state, re-primes held input history and preserves
pins/queues. Sequencer PC/entry initialization remains to implement.

The [loader extension](development-notes/gpt-loader-handoff.md) now implements per-channel transfer
progress/CRC and banked tag/validity, with actual reset invalidation. Its test
fixture loads and activates program-only images through the real store/controller.
An explicit development checksum envelope supports testing; complete-image
serialization and host framing remain deferred to the gated design phase.

The [channel assembly](development-notes/gpt-channel-handoff.md) connects the loader, activation,
runtime, queues and registered pins, with actual private storage shared between
two instances. Tests check peer transfer cadence during load/swap/reset. Execution
actions remain external test inputs; no sequencer decodes the loaded words yet.

25 September: [banked configuration and startup data](development-notes/gpt-config-image-handoff.md)
now accompany each program bank. A configured development fixture includes the
tail in the loader CRC, selects it with the same pointer as program storage and
uses loaded timing/format for real transfers. Startup data is captured during
initialization; executable PC/entry semantics and final image encoding remain open.

The [input-path extension](development-notes/gpt-input-handoff.md) adds optional two-stage sampling
of each channel's four external pins. In this mode, transfer launch waits for two
post-activation settling clocks while EDGE history is refreshed. RX samples the
same synchronized levels. This does not implement UART idle/start qualification,
lossless reception, host clock-domain crossing or physical CDC signoff.

The separate [UART RX demo](development-notes/gpt-uart-rx-handoff.md) now implements fixed 8N1
start/data/stop sampling and FIFO delivery using the generic primitives. Recovery
after reset/activation/errors requires a ten-bit idle gap; continuous unqualified
traffic may be discarded indefinitely. This is tested framing control, not a
program executed by the channel. The final receive program and integration remain open.

## 1. Baseline decisions

Implementation experiment, 25 September: the
[programmable UART prototype](development-notes/gpt-programmable-proto-handoff.md) now fetches and
executes stored words through the existing channel grants. Both 12-word UART TX
programs fit the candidate 16/32-word banks and pass live-replacement wire tests.
This is a provisional encoding/program-fit experiment, not a passed area gate or
frozen ISA. Entry remains fixed at PC zero; RX/SPI/I2C programs and complete
configuration/exception semantics remain open. Earlier "no sequencer" statements
above describe the preceding milestones rather than this new prototype.

26 September: the [programmable receive extension](development-notes/gpt-programmable-rx-handoff.md)
adds generic input waits/qualification, receive-only transfers, RX capture, bit
branches, right shift and FIFO delivery. A separate 12-word 8N1 program passes
wire tests with an idle gap between frames. Continuous/full-duplex receive and
SPI/I2C program fit remain open. Qualifier state and the receive datapath require
new full-top measurements; earlier TX-only area results do not cover this change.

The subsequent [streaming RX extension](development-notes/gpt-streaming-rx-handoff.md) uses generic
TRYPUSH plus a changed software return path for back-to-back 8N1 frames. A full
FIFO drops a complete new byte and sets per-channel overflow status. Initial and
error recovery still require an idle gap; full-duplex and SPI/I2C fit remain open.

The [SPI experiment](development-notes/gpt-programmable-spi-handoff.md) adds an opt-in paired-phase
transfer mode to the same runtime. An 11-word program controls CS and performs
full-duplex eight-bit mode-0 transactions on local MOSI/SCLK/MISO/CS pins. The
new pin multiplexers and phase state require updated physical evidence. This
establishes a narrow SPI program fit. The subsequent
[burst programs](development-notes/gpt-spi-burst-handoff.md) hold CS across two or four bytes using
the same RTL, with program costs of 16 and 26 words. SCLK pauses low between
bytes; host starvation/backpressure can delay SAFE or exhaust a pending watchdog.
Responses arrive per byte and a failed transaction may have delivered a prefix.
The unrolled four-byte example does not fit the 16-word candidate. The subsequent
[bounded loop extension](development-notes/gpt-sequencer-loop-handoff.md) adds one private 8-bit
counter per sequencer and fits fixed 1..255-byte SPI bursts in 13 words.
SETLOOP/LOOP update only on retirement and clear on reset/activation; they do not
change the accumulator or SAFE state. The loop program pushes the final response
before releasing CS, so final-byte RX backpressure also holds CS low. This restores
program fit for the supplied four-byte use case without selecting a physical
branch. Other SPI modes and host-selected transaction lengths remain open;
I2C experiments follow below.

6 October: the [SPI peripheral experiment](development-notes/gpt-spi-peripheral-handoff.md) fits a
single-byte mode-0 device response in 31 words using the existing ISA and RTL.
It receives external MOSI, replies with an image constant, and reaches SAFE after
CS release or abort. Software-delayed MISO release and held outputs on ERROR
require external CS-qualified output gating on a shared bus. This is a limited
device personality, not yet an addressed register peripheral; timing, test scope
and remaining acceptance are recorded in the handoff.

The subsequent [two-register device](development-notes/gpt-spi-register-pair-handoff.md) also fits
31 words without RTL changes. It decodes command bit 0 and returns either an ID
or synthetic status in the next byte under the same CS. It uses open-drain MISO
and needs a pull-up; the direct push-pull expansion counts 34 words and does not
fit. It makes no FIFO accesses, and registers are read-only constants changed
by replacing the program image. Remaining command bits intentionally alias.

The [I2C probe extension](development-notes/gpt-i2c-probe-handoff.md) adds generic ODBIT pin writes
from an accumulator bit, with no new state or channel ports. A 31-word program
performs a single-controller write-address probe using the existing qualifier,
loop and receive-only transfer instructions. It waits for actual SCL high,
reports ACK/NACK and declares SAFE after STOP/bus-free. A response can precede
a failed STOP. This probe requires depth 32 and carries no payload/read bytes;
subsequent programs below add those operations and bounded bus clear.
The pin-selection logic needs target-process area/timing evidence.

The subsequent [I2C write extension](development-notes/gpt-i2c-write-handoff.md) adds generic SAMPLE:
wait for synchronized input readiness and copy one pin level into the accumulator.
It adds no state or channel ports. A separate 32-word program sends payload bytes
after host continuation tokens, reports each ACK/NACK, and automatically requests
STOP on NACK. Tokens must follow their preceding ACK; premature queued tokens can
be misinterpreted after NACK. Host starvation and RX-full hold the bus unsafe;
responses can precede STOP. The real host interface must expose lifecycle status.
This writer does not implement reads or repeated START; subsequent programs below
cover those operations. Depth/physical selection remains open.

The [single-byte read experiment](development-notes/gpt-i2c-read-handoff.md) adds SAMPLESHIFT to
append a synchronized input bit to the shifted accumulator. A 30-word program
reuses one nine-bit loop for address transmission and autonomous byte reception,
with final NACK and STOP. It adds no state or ports. The response consists of a
compact address-status header, then a data byte only after address ACK; neither
response establishes STOP completion. This intentionally revisits the initial
preference against per-bit receive instructions to handle actual SCL stretching.
Cost/fit and independent acceptance must be reviewed before freezing the ISA.
This program receives one byte; the subsequent experiments below extend its scope.

30 September: the [multi-byte read program](development-notes/gpt-i2c-multiread-handoff.md) now
fits exactly 32 words with unchanged RTL/ISA. The host supplies an ACK-policy
token before each data byte: ACK/continue or NACK/finish. The program retains
that choice above the incoming byte in the accumulator, then branches on it
after delivering the data. An address NACK consumes no data token. Host/RX stalls
hold SCL low and remain unsafe; only final NACK, STOP and bus-free permit SAFE.
The separate [combined-transfer program](development-notes/gpt-i2c-combined1-handoff.md) also fits
32 words with unchanged RTL/ISA. It sends a host-selected write prefix, repeated
START and read address, then receives exactly one byte with final NACK. It shares
START/STOP timing code and returns two response bytes per transfer. The host must
explicitly send STOP after success or any target NACK; this program has no
automatic NACK-to-STOP path. Host/RX stalls may hold SCL high and remain unsafe.
STOP-token acceptance and response completion do not establish bus completion.
Combined multi-byte reads remain open.

27 December: the write, read, combined and probe programs above were lengthened to 37-43
words (banks now hold 48) so that SDA moves at least 300 ns after SCL falls. They need the
48-word banks; the 31/32/30-word figures above describe the earlier versions.

1 October: a separate [27-word bus-clear program](development-notes/gpt-i2c-bus-clear-handoff.md)
uses the existing ISA and watchdog. Host-controlled local reset abandons an unsafe
old transaction while leaving the target and peer untouched. The host bootstraps
recovery with execution disabled, stages the intended successor and commits it
with a deadline before enabling recovery. Initially high lines need no pulses;
stuck SDA gets nine complete clocks, followed by STOP if SDA releases. Final
idle qualification supplies SAFE for successor activation. An RX diagnostic of
1 is provisional; expected successor bank/valid state establishes completion.
Failed SDA recovery parks with SCL low and never declares SAFE. SCL stalls,
RX-full and execution disable all consume the pending system-clock budget.
T bounds drain from the successor commit, not host setup or image loading.
This adds no autonomous timeout when no update is pending, and no target
hardware-reset/power control. All recovery results remain simulation evidence.

- Two independent sequencers and datapaths, with fixed ownership of four protocol
  pins each: channel 0 owns `uio[3:0]`, channel 1 owns `uio[7:4]`.
- Four complete image banks: one active and one private staging bank per channel,
  targeting 32 × 16-bit program words plus configuration and startup metadata.
  Latch storage is the baseline; 16 words is a measured area/program-fit branch.
- One pending update per channel. A drain or ERROR on i does not block loading,
  committing or executing on j; there is no shared staging allocation.
- Four primitive classes: SHIFT, EDGE, DIV, CNT, orchestrated by the provisional
  instruction sequencer. UART and SPI use autonomous transfers. The I2C
  experiments additionally use bit-level ODBIT/SAMPLE/SAMPLESHIFT operations
  to follow target-stretched SCL; their final cost/ISA disposition remains open.
- `SAFE` remains an instruction, with a persistent flag.
- Host-only image loading, total instruction/configuration decoding and a streaming
  CRC-16. No stored-image SEAL scan or sequencer CFG writes.
- System-clock enables implement events; configurable routing never drives clocks.

For the area experiment, first inventory/install the toolchain and harden the unmodified
CMOS5L template. Only after it passes, measure all four private program banks,
read/write control and one representative SHIFT, before ISA design. Latch timing
and support are part of that experiment. Proposal §8.2 fixes a six-tile-equivalent
ceiling and the 32-word → 16-word → reduced-fallback decision rule.

## 2. Permanently private image banks

Channel i selects between its own two banks. Its address/selection logic cannot
refer to channel j's program or configuration storage. Required local invariants:

- Host writes target only the addressed channel's inactive, unlocked bank.
- An accepted commit freezes that bank and captures the target image/flush policy.
  Later commands cannot retarget or rewrite it.
- Successful activation changes the target channel's whole image selection once.
  Program, routing, settings, pin modes and startup metadata change together.
- Initialize local execution state; preserve host-visible FIFOs unless the host
  explicitly requested the activation-time flush in §5.1.
- No write or pointer/reset transition on i affects either of j's banks.
- The old local bank becomes writable only after successful activation; no old
  fetch or runtime reference may survive into its reuse.

Both channels may have an update pending. A stuck drain, timeout or sticky ERROR
on i neither locks j's staging bank nor blocks j's commit. Host SPI commands remain
serialized on the physical link; channel-local progress and locks must not create
an additional global dependency. Each channel retains its own transfer progress
and integrity state across host command interleaving.

Active instruction fetch is private and unstalled by host writes to either
staging bank. This restores a structural P1 boundary without a cross-channel slot
allocator or slot recycling.

On activation failure, expose the actual selected bank and image-valid/error
status: a failure before promotion leaves the old pointer; a failure after
promotion leaves the promoted pointer held and invalid. There is no implicit
rollback or further execution in ERROR. Writes stay locked until channel reset,
which invalidates that channel's images and clears its queues. The other channel
is unaffected. Reset/bootstrap is distinct from successful live activation.

## 3. Complete transfers, total decode and identity

The chosen direction is a fixed-size, in-order stream that fills the complete
addressed channel's staging image, including unused program words and every
configuration field.

The loader must track transfer progress as well as a CRC-16. Short, overlong,
out-of-order, interrupted or wrong-target streams cannot become committed images.
The host supplies the expected CRC, and commit requires a complete stream and
matching CRC. Protect the target/metadata association too; a payload checksum alone
does not establish that the right channel was addressed. Exact serialization,
polynomial, initialization, bit order and framing are deliberately deferred until
the gated design phase.

Each independently pending channel transfer needs 16 bits of CRC state; counters,
comparators, command state and CRC update logic also cost area. The CRC is computed over accepted writes and adds no stored-image
validation read port. It detects transfer-error classes, subject to collisions;
it does not detect every later storage upset or provide authentication. The proof
must connect CRC updates to writes actually accepted by the store.

Remove the earlier SEAL pass that checked selectors, branches and entry points.
Instead require:

- Program addresses and branch targets match the chosen depth: five bits at
  32 words, four at 16; unused encoding bits must not expose extra addresses.
- Defined behaviour for every instruction bit pattern, including reserved opcodes.
- Reserved selector values resolve to constant zero.
- Pin ownership cannot be escaped by any configuration.
- Invalid channel/bank selections and host commands are contained by control logic.

This is structural legality, not protocol correctness. Arbitrary programs can
omit SAFE, drive nonsensical wire sequences or falsely declare a boundary. The
watchdog and ownership protections still apply; protocol correctness requires
verified program images.

An image tag identifies the host's intended image. A matching tag is not an
independent proof of payload integrity. On activation, resident selection/tag
checks support the atomic-selection contract. A failed transfer is rejected before
drain; a failure after activation has begun enters held, sticky ERROR.

## 4. Persistent safety semantics

A one-cycle SAFE event is insufficient. The flag means: **a safe boundary has been
declared, and no operation invalidating that declaration has since been accepted**.

| Event | Required effect on safe flag |
|---|---|
| SAFE retires with autonomous work quiescent | Set |
| Blocked POP/PUSH, blocked WAITP | Preserve |
| Plain delay or effect-free control flow | Preserve |
| Successful FIFO pop/push | Clear |
| Effective pin data/enable operation or interrupt | Clear |
| Start/arm autonomous primitive work | Clear before that work can affect the interface |
| Autonomous work still pending | Cannot establish a usable safe declaration |
| Administrative HALT / state named IDLE | Does not independently grant safety |

Effects are assessed across the entire channel, not just the retiring instruction.
For example, a blocked wait does not preserve safety if an already-running engine
changes a pin in parallel. SAFE cannot mask pending work. A control-flow instruction
with an attached pin effect is not effect-free.

When a complete swap request and a valid safe flag coincide, the controller must
capture the boundary **before** accepting another FIFO transfer, pin update or
primitive start. The separate SAFE/drain guard handoff now defines the component's
cycle-level arbitration interface. A newly retired SAFE must receive equivalent
treatment without permitting an intervening next-transaction effect.

### Required idle cases

```text
SAFE → empty POP → swap request
SAFE → WAITP for RX start → swap request
```

Both must permit activation without a dummy byte or an external start event. If
a FIFO handshake or RX event becomes available on the request cycle, boundary
capture prevents admitting the old program's next effect. If that effect was
already accepted earlier, drain waits for the next declared boundary.

For a receive program, starting timed capture is itself an invalidating action;
merely observing the idle input through a synchronizer is not. The proof must
cover cancellation of pending waits and prevent stale events leaking into the
replacement image. A start bit arriving once boundary capture wins, including
RECONFIG/READY, can be missed; the associated frame may be discarded without a
per-frame loss notification. This receiver is not lossless across activation.
The host must coordinate the sender for a lossless handover; the replacement must
re-synchronize to a fresh frame rather than treat an in-progress frame as new.

### Required unsafe case

```text
START → successful POP → send byte → empty POP → swap request
```

The channel is still within an I2C transaction. Empty FIFO status does not set
the safe flag. The old program may consume further host data to reach STOP, then
SAFE. If it never does, the independent watchdog leads to ERROR.

A local stop alone cannot launder an unsafe program into swappability. Initial
loading after reset is a separately stated bootstrap case with quiescent hardware
and known high-impedance pins, not a general escape around SAFE.

## 5. Lifecycle and pin behaviour

Retain the six lifecycle names, but derive their behaviour for wire protocols:

| State | Contract |
|---|---|
| IDLE | Execution stopped; valid safe state or reset/bootstrap still required for activation |
| BUSY | Execute normally; flag can remain set during idle waits |
| DRAIN | Capture any valid persistent safe boundary; otherwise continue current work under deadline |
| RECONFIG | Freeze registered output data and enables, select complete image, initialize execution |
| READY | Keep drivers held while checking selection/tag and preparing release |
| ERROR | Stop local execution, hold both driver registers, retain sticky error until reset |

There is no blanket queue-operation ban during unsafe drain. Conversely, once the
safe boundary is captured, all old-program effects stop. The submitted image stays
locked until activation resolves or explicit recovery takes place.

The watchdog counts every **system-clock cycle**, independently of instruction
retirement, channel clock enables, blocked queues and autonomous waits. For a
configured T ≥ 1, commit acceptance is edge 0. Capture an already-valid boundary
there, or allow a boundary on edges 1 through T. If none is valid on edge T, the
commit's KEEP bit decides: without it, enter ERROR on that edge; with it, drop the
update, unlock the spare bank with its image still ready, and let the old program
continue with no effect refused. Boundary capture wins over simultaneous expiry. The timer is
not gated by sequencer progress. Reset explicitly aborts the request; the bound
assumes the system clock keeps running. Counter width is deferred, its units and
counting rule are not.

Preserve the last driver state through RECONFIG and READY. Releasing execution
must not itself mux a new combinational value onto a pad. Open-drain pins use
data=0 with output enable controlling pull-low versus release, so holding data
alone is insufficient. Cycle-level stability and physical glitch freedom are
separate verification obligations.

ERROR may hold SCL/SDA low. No claim of automatic bus recovery or a completed
transaction applies to timeout. Local reset must affect only its channel and
preserve bank isolation; global reset is outside the seamless-swap guarantee.

### 5.1 FIFO contents and explicit flush

TX and RX queues are host-visible channel state, not image state. Default
activation preserves their contents and order; expose at least nonempty/full bits
for each queue. Execution-state initialization does not clear acknowledged data.
A POP suppressed by activation leaves its byte queued. The new image may consume
it, so the host must manage protocol compatibility rather than assume a fresh FIFO.

An explicit per-channel FLUSH command in the image transaction selects TX, RX or
both. It records a request for successful-activation completion, not an immediate
flush during unsafe drain. Freeze the policy with commit and apply it exactly
once after the resident checks pass, before the first new-program instruction.
Report completion. Rejected transfers, drain timeouts and activation failures do
not apply the requested flush. Local reset explicitly clears local queues.

All entries present when the flush is applied are discarded, including entries
accepted after commit. The host should quiesce relevant queue traffic when it
needs a precise discard set. A same-edge host access to an affected queue returns
`RETRY_FLUSH`, an explicit negative acknowledgement meaning no enqueue/dequeue
occurred; read payload is invalid. The host can retry after flush completion. Reads acknowledged before the
flush remain valid. Host access to unaffected queues and channel j is independent.
Without FLUSH, accepted host accesses operate normally across activation.

The SPI front end must expose a command-correlated result: successful queue
operations report success, flush conflicts report `RETRY_FLUSH`, and malformed
commands report a distinguishable error. Resolve the queue operation before
reporting success. A flush conflict must not appear as missing response or timeout.
Retry only after that explicit rejection; a successful write must not be repeated.
The [first SPI host profile](development-notes/gpt-spi-host-handoff.md) now supplies provisional
numeric encodings and a 17-byte request/turnaround/response exchange. It resolves
each command once after the complete request and snapshots that operation's
result. A lost response is ambiguous; identifier echo is not deduplication.
The [lifecycle extension](development-notes/gpt-spi-host-lifecycle-handoff.md) exposes RX occupancy,
resident bank/tag/validity, pending updates and sticky watchdog status in a second
atomic status page. COMMIT_ENABLE enables execution only on accepted admission,
allowing disabled recovery to start without another host round trip. Include
response state, serialization and retry/status control in host area and verification;
this developer profile does not close independent or physical acceptance.

P9 blocks old-program FIFO effects once the safe boundary is captured. A
host-requested, reported flush is a separate activation effect, never a reason
to resume the old program. No automatic flush occurs on swap success or error.

## 6. Division of protocol work

SHIFT supplies serialization/sampling; DIV and CNT provide timing and progress;
EDGE observes synchronized pins. The sequencer launches operations and manages
protocol phases. All baseline protocols must use those same generic resources,
rather than select between hardwired UART/SPI/I2C blocks.

| Protocol | Main-sequencer work | Autonomous work / open feasibility point |
|---|---|---|
| UART | Start/stop framing, queue admission, SAFE after stop; wait for RX start | Serialize/sample bits at configured periods; establish receive midpoint timing |
| SPI | CS setup/hold, launch transfer, finish after final clock, SAFE | Generate correct edge timing and full-duplex sample/shift ordering |
| I2C | START/STOP, ACK/NACK, byte setup, repeated START, stretch handling | Shift/sample only on permitted observed clock phases; establish pause/resume controls |

The earlier detailed SEQ phase table is withdrawn. Whether these programs fit
the selected 32- or 16-word depth, including waits and error handling, is an
explicit feasibility gate.
At 50 MHz there are nominally 62.5 clocks per 400 kHz half-period, but actual I2C
timing needs asymmetric minimum periods, synchronization and pad delays accounted
for. Encoded programs and measured program-fit results are documented in the
prototype milestones above. The separate
[UART TX integration demo](development-notes/gpt-uart-tx-handoff.md) uses fixed framing control;
its passing traces are distinct from the programmable-channel evidence.

## 7. Area fallback

Proposal §8.2 fixes the early benchmark ceiling at six nominal tile equivalents,
using mapped cell area divided by the pinned placement-utilization target and
30,000 µm² per equivalent. Flow smoke-test failure is diagnosed before this gate.
A viable 32-word latch implementation exceeding the area gate triggers a 16-word
latch trial. Unsupported or untimeable latches at either depth trigger a **16-word
DFF** trial even if area passed. Remeasure the full benchmark against six; the
program-only 3.2 DFF equivalent estimate is not a benchmark pass. Reduced depth
requires actual program-fit evidence. Do not restore shared staging.

Week 5 adds the full-chip projection in proposal §8.5: complete channel C ≤ 8,
shared host H ≤ 4, and 2C + H ≤ 20 equivalents, leaving four for integration and
routing contingency. Include nonzero allowances for unfinished blocks. Exceeding
any limit starts fallback evaluation in week 5; an incomplete ledger is unresolved.
Recheck at each milestone, including host response/retry cost.

If either gate or full two-channel implementation cannot close, evaluate one
programmable channel with its own two banks plus an independent fixed UART TX
beacon on disjoint pins. Keep the beacon's pin sequence independent of all loading,
drain, error and local-reset activity in the programmable channel. This supports
a narrower pin-level isolation demonstration, not two programmable swap channels.

Remeasure the reduced design, verify supported program sizes, and state the
reduced scope in every result. If even it fails full area/timing or protocol-fit
requirements, report the failure and re-plan; no fallback fit is assumed.

## 8. Deferred work and evidence limits

After the applicable feasibility gate: choose the exact instruction/image layout,
CRC convention, FIFO depths, host clock-domain crossing, pin mapping for host
access, and the implementation of the stated safe-flag/watchdog priorities.
The benchmark fixes one representative 32-bit TX/RX SHIFT for fair area comparison;
it does not settle the complete primitive/event interface or sequencer. Its
cycle-level storage contract and omissions are in the benchmark handoff.

The [verification plan](verification-plan.md) covers private-bank isolation,
arbitrary image decoding, FIFO preservation/flush, safe-flag races and compositional
isolation. The
[source audit](development-notes/source-audit.md) distinguishes measured thesis results, projections
and unverified assumptions.
