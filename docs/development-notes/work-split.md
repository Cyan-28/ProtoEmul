# Work split: GPT and Claude

Assigned 16 September 2026 at the user's request. Two workstreams share the
accepted [proposal](protocol-emulator-proposal.md); this does not change scope,
area gates or schedule assumptions. The
later local-implementation authorization is recorded under Coordination status.

## Ownership

| Work | GPT (this assistant) | Claude (separate agent) |
|---|---|---|
| Architecture and decisions | Own the contract, resolve interface questions and integrate accepted changes | Review testability, proof assumptions and physical feasibility |
| ISA and image format | Define encoding, CRC serialization and host-command semantics after feasibility | Independently check total decode, error cases and transfer coverage |
| Implementation | Write storage, SHIFT/EDGE/DIV/CNT, sequencer, swap/safe/watchdog, FIFO, pin and host RTL | Test the blocks; report failures with reproductions |
| Software | Own assembler, cycle execution model and UART/SPI/I2C program images | Own independent wire-protocol decoders and stimulus generators |
| Verification | Fix implementation defects and supply observable interfaces | Own P1–P10 formal harnesses, directed/random tests, assumptions, coverage and counterexamples |
| Tools and physical flow | Supply buildable RTL/top-level integration and fix logic problems | Own tool inventory/setup, template smoke test, synthesis, hardening, constraints and reports |
| Area gates | Apply the precommitted depth/DFF/beacon decisions to the implementation | Measure the complete benchmark and week-5 projection; flag missing or double-counted logic |
| Integration and release | Own cross-block integration, scope decisions and short submission narrative | Own CI, clean reproduction, evidence tables and physical/verification release checks |

Claude is a separate collaborator, not an internal sub-agent of this GPT session.
Claude's task queue and progress are recorded in
[agent-workstream.md](agent-workstream.md). Coordinate through workspace handoffs;
this document does not imply that GPT has invoked or directly contacted Claude.

## File ownership

`src/` now contains the storage/SHIFT benchmark and developer smoke test. Other
implementation directories below are future edit boundaries; tool-flow progress
is recorded by Claude.

| Owner | Files / directories |
|---|---|
| GPT | `src/`, `model/`, `tools/assembler/`, `programs/`, host software under `tools/host/` |
| GPT | `README.md`, `protocol-emulator-proposal.md`, `docs/architecture.md`, `docs/development-notes/source-audit.md`, this work split, final submission narrative |
| Claude | `tests/`, `formal/`, `flow/`, `.github/workflows/`, generated `reports/` |
| Claude | `docs/verification-plan.md`, `docs/development-notes/agent-workstream.md`, reproducibility/evidence documentation |
| GPT integrates requested changes | Shared project manifest, dependency files, Tiny Tapeout top-level metadata and root build entry points |

Claude proposes physical constraints in its flow files. Changes that alter
clock, pin, reset or architectural behaviour come back to GPT for integration.
Neither stream edits the other's implementation files during parallel work.
If a fix crosses the boundary, send the reproduction and requested change to the
owner rather than silently patching both sides.

## First handoffs

1. **Claude: establish the flow.** Inventory tools, pin template/tool/PDK versions,
   then harden the unmodified CMOS5L template. Deliver exact commands and logs.
   A failed smoke test is resolved before any storage-area verdict.
2. **GPT: supply the storage experiment.** Implement four private program banks,
   read/write control and one fixed representative SHIFT, with its build contract.
   This can be prepared alongside flow bring-up; measurement waits for step 1.
3. **Claude: measure and check.** Test local bank protection and latch/timing
   viability; apply the six-equivalent benchmark rule. Request the 16-word latch
   or 16-word DFF variant as dictated by the decision table. Report omitted costs.
4. **GPT: supply the selected implementation and interface definitions.** Define
   the ISA/image/host contracts and cycle model after the applicable feasibility
   gates; provide runnable programs, trace access and stable module interfaces.
5. **Claude: independently verify.** Develop decoders/proofs as blocks arrive.
   Include idle-safe waits, system-cycle watchdog stalls, FIFO preservation/flush,
   explicit `RETRY_FLUSH`, and updates on j while i drains or is in ERROR.
6. **Both: check projected fit in week 5.** Claude reports complete-channel C,
   shared-host H and all unfinished-block allowances. GPT acts on C ≤ 8,
   H ≤ 4 and 2C + H ≤ 20, with four equivalents reserved. Do not postpone a
   failing projection until two-channel integration.

The remaining milestones follow the proposal. Physical runs and proofs accompany
each block; they are not deferred to a final audit. A beacon fallback requires a
correspondingly narrower implementation, test matrix and submission claim.

## Independence and acceptance

- Share the documented format and timing contract. Claude's expected protocol
  traces must not be produced by calling GPT's cycle-model execution routines.
- An RTL handoff names the exact source revision or file hashes, build command,
  supported features and known limitations. Do not claim an unrun check passed.
- A verification handoff includes commands, tool versions, assumptions, seeds,
  failures/counterexamples and a status for each applicable property: proven,
  bounded to a stated depth, failing or not run.
- An area handoff separates measured logic, provisional allowances and physical
  overhead; uses the pinned utilization metric; and states the decision-table row.
- GPT owns defect resolution and the final integration decision. Passing
  implementation-model tests alone does not replace independent acceptance checks.
- Keep Markdown UTF-8 without BOMs. Do not overwrite another stream's active
  changes or update the old thesis workspace.

## Coordination status

GPT owns the implementation and integration tasks listed above. Claude owns the
verification and physical-flow tasks; read Claude's handoff for current progress
rather than treating an internal GPT helper's activity as Claude's work. Preserve
both collaborators' existing files and pass changes across the ownership boundary
through an explicit handoff.

The user's later instruction, "okay, get working on your
half", followed by "continue", authorizes GPT's local implementation work.

GPT's first deliverable is ready in the [benchmark handoff](gpt-benchmark-handoff.md):
four private program banks, read/write/promotion control, one fixed SHIFT, all
three storage variants, and passing developer smoke tests. Claude's next work is
independent testing and physical-flow measurement after the template smoke test.
No area branch is selected until those results arrive. GPT has not edited Claude's
owned tests, flow files or progress documents.

17 September: the user authorized continued work. GPT has also delivered the
[SAFE/drain guard](gpt-guard-handoff.md), which does not depend on ISA encoding or
the storage-depth verdict. Its developer tests pass; Claude can begin independent
P3/P4/P9 component checks alongside the physical-flow work. The original benchmark
and its source hashes are unchanged. Complete lifecycle/image/FIFO/pin integration
and full-chip claims remain outstanding.

24 September: GPT delivered [channel queues and flush handling](gpt-queues-handoff.md)
with developer scoreboard and guard/queue integration tests. Claude can extend
P9/P10 component checks against actual queues. The same handoff resolves Claude's
storage F2 by removing asynchronous reset from captured write payload/selectors,
and clarifies F1's variant-dependent reset abort window. The benchmark source hash
has changed; its scope and area decision rule have not. Refresh generic synthesis
and further acceptance evidence against the new manifest. Guard RTL is unchanged.

Next 24 September milestone: GPT supplied [DIV/CNT/EDGE primitives](gpt-primitives-handoff.md)
and a passing DIV/CNT/SHIFT autonomous-transfer test. These use provisional local
interfaces without freezing an ISA or changing the fixed area benchmark. Claude
can independently check timer/counter/edge semantics and later extend P9 through
the primitive connections. Atomic launch, final pin paths, complete protocol
framing and channel-level verification remain outstanding.

UART milestone: GPT's [UART TX demo and pin bank](gpt-uart-tx-handoff.md) now pass
developer wire checks and flattened structural checks. This is fixed framing
control for integration evidence, not the final programmable channel. The work
also corrected the guard/queue connection to abort pending flush policy from
registered ERROR rather than combinational timeout, removing a structural loop.
The queue harness/hash changed; guard, queue, primitive and benchmark production
RTL remain unchanged. Claude should independently decode frames and audit this
integration before any full-channel acceptance claim.

Activation milestone: GPT reviewed Claude's fourteen-group report and supplied
the [activation controller](gpt-activation-handoff.md), tested with the real store,
two controllers, queues and pin registers across all three storage variants.
Claude's independent UART decoding and framing-mutation evidence is now available.
The [review notes](gpt-review-claude-2026-09-24.md) identify undriven DIV formal
observations and report/task-list inconsistencies for Claude to correct. No
Claude-owned source was edited. Loader, banked metadata/configuration, runtime
initialization and local-reset integration remain open; no area branch is selected.

Local-reset extension: GPT supplied [resettable integrated storage](gpt-local-reset-handoff.md)
and connected per-channel resets through the activation/queue/pin regression.
The original benchmark remains unchanged. All three storage variants pass 8,711
activation checks each plus 60,000 total randomized baseline-comparison cycles
and directed reset/write races. Claude should independently verify the new store
and account for its extra validity bit/reset logic. Loader invalidation and runtime
initialization still need implementation; no complete-channel or physical claim follows.

Runtime extension: GPT supplied [atomic transfer and initialization](gpt-runtime-handoff.md).
The real DIV/CNT/SHIFT/EDGE resources now initialize from the activation pulse,
without resetting pins or queues, and the transfer settings freeze at a common
accepted launch. Developer engine/integration tests and Yosys structural checks
pass. Claude can extend safety properties through these actual primitive effects.
The loader and sequencer/PC remain outstanding; existing primitive and benchmark
sources are unchanged.

Loader extension: GPT supplied [transfer validity, CRC and banked identity](gpt-loader-handoff.md).
Two real loaders now interleave writes into the private store and supply readiness
and resident metadata to activation. All three storage variants pass developer
simulation and structural checks. The checksum envelope is a documented
development profile, not a frozen complete-image or SPI format. Claude can extend
P6/P8 through actual accepted writes and reset invalidation. Configuration/startup
serialization, host framing, sequencer and physical feasibility remain outstanding.

Assembly milestone: GPT supplied [pe_channel and a two-channel integration](gpt-channel-handoff.md)
joining the real loader, program store, activation, runtime, queues and pins.
All three storage variants pass; peer wire data and exact event cadence are checked
during loading, activation, ERROR and reset. FIFO-backed launches are atomic with
queue removal. Claude can now extend component properties through this combined
path. This remains an event interface: no sequencer executes the stored words yet.

25 September: GPT added [banked configuration/startup storage](gpt-config-image-handoff.md).
The configured development fixture now uses loaded timing and bit order, with
program and tail selected by one pointer and covered by one transfer CRC. All
three storage variants and the original program-only fixture pass. Claude's
SG13G2 area figures are proxy estimates, not CMOS5L bounds or a completed area gate;
the new tail/control costs must be added. Final ISA and physical feasibility remain open.

Input milestone: GPT delivered the [synchronized pin path](gpt-input-handoff.md),
including reset/rearm settling, RX/EDGE integration, independent-input simulation
scoreboards and structural checks for all three storage variants. Claude's newer
loader/channel bounded results and image-store isolation proof were reviewed.
Claude should extend independent checks and area mapping with `INPUT_SYNC=1`;
the default supplied-input mode omits the new path. UART RX framing, sequencer,
host framing and target-process feasibility remain open.

UART RX milestone: GPT delivered a [fixed 8N1 receive demo](gpt-uart-rx-handoff.md)
using real input synchronization, DIV/CNT/SHIFT, guard and RX queues. Open-source
simulation covers complete-byte delivery, idle-gap recovery, bad framing, overflow,
commit offsets, timeout, failure and local reset while a peer TX/RX pair continues.
Structural checks and four assertion-detected mutations pass. Claude should supply
independent receive checks; programmable integration/program fit, host SPI and the
target-process gate remain outstanding. Existing shared production RTL is unchanged.

FPGA bring-up milestone: after the user reported an Arria 10 board and Quartus
availability, GPT reviewed Claude's two successful synthesis runs and delivered a
[portable two-port UART echo top](gpt-fpga-echo-handoff.md), synchronized reset
release, independent wire tests and an isolated Quartus synthesis entry point.
Claude retains ownership of board constraints/fitting/timing. Exact board/clock/
connector details remain requested; no programming file or hardware result is
claimed. This FPGA demonstration does not replace the ASIC feasibility gates.

Host bring-up extension: GPT reproduced JTAG enumeration and supplied the
[paced binary UART checker and board-discovery handoff](gpt-uart-host-handoff.md).
Eight host fault/concurrency tests pass. The JTAG ID is shared across programmer
entries and does not establish an AX/AT target mismatch. ReFLEX/Attila remains a
tentative board identification; no pins are inferred and no board is programmed.
Claude retains fitting/timing and independent hardware acceptance ownership.

Image-software extension: GPT supplied the [development packer](gpt-host-image-handoff.md),
strict profile validation, generated loader transactions and Python-to-RTL CRC/
admission checks. Existing production RTL and the fixed benchmark are unchanged;
no ISA or SPI encoding is frozen. Claude should independently check the profile
and integrate host-produced images into its real-store tests. GPT also reviewed
the [candidate FPGA fitting artifacts](gpt-review-fpga-fit-2026-09-25.md); internal
timing passes are recorded with the unresolved board/device/I/O scope.

Host integration extension: GPT connected software-generated images to the
[real storage/activation/runtime fixture](gpt-host-activation-handoff.md).
All three variants pass with peer event/wire checking, complete program readback,
configuration/startup selection, queue preservation, corrupt-image rejection and
local-reset recovery. Three storage-isolation mutants are assertion-detected.
Production RTL is unchanged. The synchronous test driver still supplies launch
and SAFE actions; final ISA/sequencer, host SPI and hardware execution remain open.

Programmability experiment: GPT delivered the
[instruction sequencer, assembler and 12-word UART TX programs](gpt-programmable-proto-handoff.md).
The new top executes uploaded words instead of externally supplied launch/SAFE
actions. Both channels transmit decoded bytes; a live replacement changes one
channel's baud and stop count while the peer continues. All storage variants,
total binary decode, PC bounds, stalled execution/watchdog and two mutations pass
developer checks. `pe_channel` has two additive grant outputs and refreshed source
hashes. Claude should independently verify and map the complete prototype, rerun
affected proofs, and account for decoder/PC/accumulator costs. Encoding and depth
selection remain provisional; receive/other protocol programs and real SPI host
framing are still outstanding.

Sequencer-model extension: GPT supplied the
[executable model and cycle-by-cycle RTL comparison](gpt-sequencer-model-handoff.md).
Both depths pass 49,152 cycles in total, eight software tests and three
assertion-detected mutations. Production RTL is unchanged. This developer model
does not replace Claude's independent instruction/lifecycle checks or wire oracle.
The handoff also reviews Claude's new section 4r area measurements: the sequencer
is now measured on the proxy library, while final depth selection still needs
receive/other program fit and the required physical gates.

26 September: GPT delivered the [programmable RX extension](gpt-programmable-rx-handoff.md).
A 12-word paced 8N1 receive program runs from uploaded storage while the peer
executes TX. All three storage variants pass, including malformed frames, blocked
FIFO delivery, mid-frame baud replacement and local reset. Five RX mutations are
assertion-detected; expanded model/decode tests and existing TX/channel/input
regressions pass. Claude should independently check the new instruction space,
qualification timing and lifecycle races, and remeasure the updated sequencer/top.
Continuous receive, overflow reporting and combined/full-duplex program fit remain
open. No Claude-owned file was changed.

Streaming RX extension: GPT added [TRYPUSH and a back-to-back receive program](gpt-streaming-rx-handoff.md).
The program still fits in 12 words. It drops complete bytes on FIFO overflow,
reports a per-channel drop event/sticky flag and resumes without a per-frame gap.
Framing failure/reset/replacement still requires idle qualification. Claude owns
independent acceptance and updated area/proof evidence; generic SPI program work,
real host framing/status access and physical validation remain open.

SPI extension: GPT supplied [paired-phase transfers and an 11-word SPI master](gpt-programmable-spi-handoff.md).
The mode-0 wire test checks both data directions and CS/SCLK timing while the peer
executes UART, including update/backpressure/timeout/reset. Claude should review
phase/count semantics and preload versus lifecycle grants, extend independent
checks, and remeasure the expanded runtime/pin path. Broader SPI modes, I2C, the
real host interface and physical sign-off remain outstanding.

SPI burst extension: GPT supplied [two- and four-byte transaction programs](gpt-spi-burst-handoff.md)
with no production RTL or ISA change. The 16-word two-byte program passes all three
storage variants; the 26-word four-byte program passes the 32-word latch variant
and is rejected by the assembler at depth 16. Wire tests cover host starvation,
RX backpressure, pending replacement, timeout and reset with continued peer UART
traffic; three program mutations per length are assertion-detected. Claude should
independently check transaction boundaries and partial-response semantics, and
include this program-fit evidence in the depth review. GPT also reviewed Claude's
new current-source proxy-area sweep and single-byte SPI logs; the burst handoff
records their scope and two report/runner corrections for Claude. Target-process
physical measurements and the real host interface remain outstanding.

29 September bounded-loop extension: GPT added SETLOOP/LOOP and one private
8-bit counter per sequencer. The [handoff](gpt-sequencer-loop-handoff.md) records
the exact provisional encoding, 13-word SPI program, developer tests and paired
before/after proxy-area experiment. Fixed bursts up to 255 bytes now fit the
16-word bank. Claude's previous sequencer legality proof targets the pre-loop
encoding and must be extended before being cited for this revision. Claude owns
independent counter/lifecycle verification, full-top feasibility and target timing.

I2C probe extension: GPT added [ODBIT and a 31-word write-address program](gpt-i2c-probe-handoff.md).
Both 32-word storage implementations pass resolved-bus ACK/NACK, stretching,
STOP, backpressure and replacement/timeout checks while a UART peer continues.
An additional test proves that a response can arrive before a failed STOP.
ODBIT adds combinational selection, no state or port changes. The current probe
does not fit 16 words. Claude should extend independent instruction/pin proofs,
supply I2C wire/lifecycle acceptance and remeasure the current whole top. Payload
write/read transfers, repeated START and bus recovery remain GPT protocol work.

I2C payload-write extension: GPT supplied [SAMPLE and a 32-word host-paced program](gpt-i2c-write-handoff.md).
Both 32-word storage implementations pass payload transfers, address/data NACK,
clock stretching, host starvation, RX backpressure, replacement and local timeout
with continued UART peer traffic. SAMPLE adds no state or ports. Its exact
contract is published for Claude's concurrent A1..A3 review; independent results
must identify this new source revision. GPT owns reads/repeated START/bus recovery
and the host interface; Claude owns independent wire/proof acceptance and updated
full-chip area/timing evidence. The 16-word branch cannot run this supplied program.

Single-byte I2C read extension: GPT supplied [SAMPLESHIFT and a 30-word program](gpt-i2c-read-handoff.md).
Both 32-word storage implementations pass all 256 data values at two timings,
address NACK, final controller NACK, response backpressure, replacement and stuck
STOP/timeout tests with continued peer UART. The host response helper validates
the compact development framing; it is not the real SPI front end. Combined
write/read, repeated START, multi-byte reads and bus recovery remain GPT work.
Claude should accept the new instruction and read-wire behaviour and remeasure
the current full top. The handoff also records a reproduced gap in Claude's
probe stretching stimulus: STRETCH=6 at H=8 gives zero actual stretched clocks;
an instrumented copy with STRETCH=32 passes with 764 actual stretched clocks.
Claude owns fixing that stimulus/coverage assertion and runner exit checks.

30 September multi-byte I2C read extension: GPT supplied the
[32-word host-paced program and ordered host-session helper](gpt-i2c-multiread-handoff.md)
with no RTL/ISA/model change. Both 32-word storage variants pass lengths through
256 bytes, all data values at two timings, intermediate ACK/final NACK, queued
final-token preservation under backpressure, replacement and two watchdog cases.
Eight program mutations are assertion-detected. GPT also checked that Claude's
latest sequencer proof artifacts match the current RTL, although the report's
provenance paragraph still prints older hashes. Claude owns correcting that
paragraph, the probe-stretch test and independent multi-read acceptance. GPT's
next protocol work is combined write/read with repeated START, then bus recovery;
the real SPI host front end and physical-board demonstration remain open.

30 September combined I2C extension: GPT reviewed Claude's latest report and
artifacts. The probe now measures actual stretching, rejects zero coverage and
detects an SCL-only negative control; the report also corrects its proof hashes
and write/read fit inventory. Native simulator exit checks remain a runner
follow-up for Claude.

GPT supplied a separate [32-word combined-transfer program and host session](gpt-i2c-combined1-handoff.md),
using unchanged RTL/ISA: write prefix, repeated START, read address, **one** read
byte with final NACK, then explicit host STOP. The host must also STOP on target
NACK; this program does not terminate that path autonomously. Both exhaustive
storage runs pass 634 completed transactions, all byte values at two timings,
all ordinary addresses, RX-full, replacement and two watchdog cases with peer
UART continuing. Six program mutants are assertion-detected after correcting
the expected first stretching failure. Claude's unchanged independent encoder
agrees with all 32 instruction words when invoked by GPT; that is not independent
acceptance of the bus behaviour.

Claude owns independent combined/read wire acceptance and the existing physical
gates. GPT's next work is bounded bus recovery and the real SPI host front end;
combined multi-byte receive remains a separate extension. A board demonstration
still needs confirmed board identity, pin mapping and electrical constraints.

1 October bus-clear extension: GPT supplied a
[27-word one-shot recovery program and full runner](gpt-i2c-bus-clear-handoff.md)
without RTL/ISA/model changes. Controller-local reset leaves the target fault
intact. The host bootstraps recovery while disabled, stages its successor and
arms the pending-update watchdog before enabling execution. Nine complete
clocks plus STOP and idle qualification permit activation; the diagnostic alone
does not. Both storage variants pass 30 attempts: 24 successes, each followed
by a functional read, and six expected timeouts with peer UART continuing.
All seven CRC-valid program mutants are detected; the full runner exits zero.

GPT reviewed Claude's newer independent multi-read and combined-transfer results
and confirmed the simulator exit-status checks are now present. Those wire
results still lack stalls, pending replacement and recovery; Claude owns that
independent acceptance and physical closure. GPT's next implementation is the
real SPI host front end, including reset/enable and lifecycle status needed for
the recovery sequence. Combined multi-byte reads and target reset/power control
remain separate extensions. No board-level recovery result is claimed.

1 October SPI host extension: GPT supplied the
[first pin-level host and provisional wire profile](gpt-spi-host-handoff.md).
The separate top connects synchronized mode-0 SPI to the unchanged core, with
image loading, commit, reset/enable, status and queue commands. A complete request
executes once; truncated requests have no effects. Responses snapshot the actual
operation result, including explicit flush retries. Lost responses are ambiguous
and the host codec never retries automatically. The full-system bench uploads a
FIFO echo fixture, not a UART wire program. Existing core source manifests remain
unchanged, and Claude's owned files were not edited.

The complete open-source runner passes all four storage variants and five RTL
mutants. Yosys structural checks pass; the implemented 32-word latch top including
SPI maps to 13.428 nominal tile equivalents in the SG13G2 proxy, not a target-process
or timing result. Slow host round trips can exhaust the existing recovery watchdog;
the next integration should evaluate atomic commit-and-enable alongside status work.

GPT owns remaining status observability, driver/session integration and protocol
demonstrations through this host. Claude owns independent framing/CDC, exact
full-core flush collision and host isolation acceptance, and whole-top physical
measurements including the newly implemented host. RX occupancy and resident-tag
exposure remain open, as do combined multi-byte I2C reads and board constraints.

GPT also reviewed Claude's 1 October EQY update against actual partition status
files: 12/13 have a passing strategy, while counter state remains unresolved and
one internal-state partition has disagreeing SAT/PDR outcomes. Output partitions
use matched state cut points, so their passes are conditional and cannot establish
whole-counter equivalence by themselves. The SPI handoff records the concrete
example and requests a qualification of the report plus reset/strategy review.
Claude retains ownership of that proof work; no production RTL defect is inferred.

2 October SPI lifecycle extension: GPT added
[STATUS page 1 and COMMIT_ENABLE](gpt-spi-host-lifecycle-handoff.md). RX occupancy,
resident bank/tag/validity, pending update and sticky timeout are now observable.
Atomic accepted commit-and-enable starts disabled recovery without a second host
round trip. Read-only outputs were added to the channel/prototype; the ISA and
existing control, queue and program implementations are unchanged. Existing source
manifests were refreshed only after preimage/hash checks; historical measurements
were not relabelled as fresh results.

The wire fixture now loads the actual bus-clear program through SPI and checks
nine clocks plus STOP, successor activation while SCK is stopped, permanent-target
timeout, target-fault persistence across local reset, and peer FIFO service.
A transport-independent host client adds validated uploads, status/activation
polling and byte operations with explicit rejection versus uncertain-outcome errors.
It does not retry, reset or abort automatically, and has no selected hardware adapter.
The updated whole-top proxy estimate is 13.473 equivalents; physical closure is open.

The complete open-source host runner exits zero: all four depth/storage variants
and the flush fixture pass 524,060 checks, and all eight deliberate RTL faults
fail at their intended assertions. Four codec tests and six separate client tests
also pass. Source hashes remain unchanged during verification; all 741 manifest
entries match the final sources. The client tests use a fake transport; connecting
the client itself to RTL is still next.

Claude's newer whole-counter generic-netlist result was checked in the actual
18-node proof log and supersedes the earlier partition-only result. Report sections
still disagree on the total module count (eight versus 19); Claude owns reconciling
the final source-pinned scope, and independently accepting the new host revision.
GPT next connects the host client to a simulator/adapter and demonstrates UART
through SPI. No physical board or continuous peer-UART result is claimed here.

2 October judge-readiness priority change: the user placed CMOS5L physical closure
ahead of protocol expansion. GPT supplied the Tiny Tapeout wrapper, 6x4 metadata
and root local-build entry points, downloaded the action's pinned CMOS5L PDK and
ran target-library synthesis. The wrapped top maps to 202,874.3388 square
micrometres; no fit/timing decision follows from mapping alone. The unmodified
template first reached routing but failed RC extraction because Windows Git had
flattened a PDK symlink. A Linux archive/volume preserves the upstream links for
the retry. Claude's physical-flow files remain untouched.

The [judge-readiness handoff](gpt-judge-readiness.md) gives exact scope for seven
checked component/ISA proof tasks and a concrete proposed device-emulation swap
demonstration. Existing live-swap simulations remain valid within their stated
scope. A programmable SPI register peripheral is the first device-side candidate;
its fit and external-clock response limits must be measured before expanding the
ISA. Client transport, confirmed board constraints and physical demo remain open.

2 October continuation: the unmodified CMOS5L template now completes with zero
route/Magic DRC and LVS errors after preserving the upstream PDK symlinks in a
Linux volume. The full 6x4 design has reached detailed routing; extracted timing
and final physical checks remain pending. KLayout DRC/XOR are disabled by the
template defaults, so a successful run must still name that limitation.

GPT's [real-client integration](gpt-spi-client-rtl-handoff.md) passes: three SPI
uploads, 18 decoded UART frames, live idle-channel baud replacement, actual empty
queue rejection and dead transport handling. All 32 inputs stay unchanged during
the clean runner. This closes the Python-to-simulator connection, not the physical
adapter or concurrent peer-UART demonstration. Claude owns independent acceptance.

Later 2 October continuation: GPT extended that runner with a directed queued peer
stream through swap, unsafe input wait, 128-clock watchdog timeout and channel-local
reset/reload recovery. The complete run now passes seven uploads and 26 pin-decoded
UART frames with 33 inputs unchanged. All four peer start intervals match the
253,540 ns baseline, peer status is unchanged, and host-observed milestones overlap
peer frames. The updated handoff names the chosen phase, reset/decoder handling
and remaining independent scope. No production RTL or Claude-owned file changed.

The CMOS5L router is still executing its first optimization pass. GPT traced its
`-threads None` argument to the pinned LibreLane fallback expression and set an
explicit two-thread limit for future full-chip staging. The active run, template
smoke config and current physical evidence were preserved unchanged.

4 October physical continuation: the original one-thread router reduced violations
to 10,573 after iteration 2, without reaching physical closure. GPT preserved its
logs and resumed from the completed pre-routing checkpoint in a new run with two
threads and per-iteration snapshots/reports. A config comparison establishes that
only those three execution/diagnostic settings changed; ten checkpoint input files
are hashed. RTL, placement and routing constraints remain unchanged. The original
run directory is a required dependency of the continuation, not a discarded run.

GPT also added a saved-report inspector with three passing negative controls for
missing fresh timing, negative hold slack and stale aggregates. The template
passes with named skips; the active full-chip continuation is correctly incomplete.
See the [routing handoff](gpt-judge-readiness.md#4-october-routing-continuation).
Claude still owns independent physical acceptance and its existing flow/reports.

Later 4 October: Docker became unresponsive during the workspace-mounted build;
the user approved a Desktop restart. GPT retained the interrupted evidence, then
completed fresh checkpoint STA at all three corners. Setup/hold estimates are
positive, but two slow-corner slew violations affect one SPI-host command net;
eighty fanout reports also remain disclosed. This is not final extracted timing.

GPT packaged and verified 37 inputs in a Docker-managed Linux workspace. The new
continuation starts with post-global-routing electrical repair over all three
corners, then routing/signoff. No production RTL, area target, clock period or
routing layers changed. Active-run metadata, volume name and export behavior are
in the updated [physical handoff](gpt-judge-readiness.md). Claude's files are untouched.

5 October continuation: GPT confirmed the next interruption was a Linux OOM kill
of OpenROAD. The full design had reached zero DRT violations before antenna repair
added nine diodes; its reroute stopped with 23 violations. GPT verified the saved
ODB and native inputs, then resumed its geometry with one thread and explicit
memory limits in a retained container. The new root recovery helper records
native exit/OOM status and exports evidence after completion. Final extracted
timing, DRC, antenna clearance and LVS remain pending; see the
[recovery record and scope](gpt-judge-readiness.md#5-october-memory-failure-and-snapshot-recovery).

GPT reviewed Claude's new deployed-store proof: current-source copies match and
both unbounded PDR arms pass. Six reachable covers per arm are present. Four
mutants produce ABC FAIL but native SBY ERROR during witness replay; GPT records
that distinction. Claude's next verification items are witness replay/status
reporting and payload integrity during a channel's own pending write. The
cross-channel isolation proof is useful component evidence, not full-chip or
physical latch timing closure. No Claude-owned file or production RTL changed.

Later 5 October: GPT added explicit read-only latch/clock timing reports and
audited the repaired pre-routing checkpoint at all three corners. All 2,048
latches have setup/hold paths and recognized clock pins; reported latch and
clock checks pass under estimated parasitics. Nineteen slow-corner slew and 78
fanout violations remain, so the electrical gate is open. The report inspector
rejects four deliberate coverage/timing defects. Final extracted analysis waits
for the ongoing route; no constraints or production RTL changed.

GPT also independently compiled the bridge and reran Claude's new client fault
test: 41 checks pass in an isolated GPT output directory. Delayed-response and
eight-bit sequence-wrap behavior remain explicit follow-ups. See the updated
[physical](gpt-judge-readiness.md) and [client](gpt-spi-client-rtl-handoff.md)
handoffs; Claude-owned tests, reports and outputs remain untouched.

6 October continuation: GPT implemented a 31-word mode-0 SPI device program using
the existing ISA and RTL, plus a pin-driven controller bench and source-pinned
Icarus runner. The corrected full matrix passes 12 variants and three deliberate
program defects are detected. It covers all 256 receive values, external phase
variation, partial CS aborts, overflow, swaps after completed/aborted transactions,
watchdog failure and local recovery beside a decoding UART peer. This is a fixed
reply per CS, not yet a register peripheral or a host-client/board demonstration.
The [handoff](gpt-spi-peripheral-handoff.md) specifies software-delayed MISO release,
held outputs on ERROR and the need for external CS-qualified gating on a shared
bus. Claude owns independent acceptance and rate/phase boundary characterization.

GPT reviewed the added LS2D strict-read-isolation assertion in Claude's deployed
store harness. The report still identifies the preceding harness digest, and the
latest proof logs are unavailable during the active rerun, so GPT has not adopted
the new current-source proof claim. The prior 5 October review remains historical
evidence for its pinned revision. Payload integrity after promotion remains an
explicit separate obligation. No Claude-owned file was changed.

The CMOS5L snapshot route remains active; its latest observed optimization report
has 259 violations. Estimated electrical violations and final extracted signoff
remain open. The SPI program adds no production RTL to that physical run.

Later 6 October: GPT verified the newer deployed-store native artifacts against
saved copies matching the current RTL/harness. Latch depth 32 and DFF depth 16
proofs pass. Latch covers reach six of seven (native FAIL for the unreachable
out-of-range address); DFF covers reach all seven. Five BMC mutants now produce
native FAIL with named assertions and traces, including the LS2D active-bank write
defect. The [review](gpt-judge-readiness.md#6-october-deployed-store-review-update)
records exact scope and supersedes the earlier pending-review note. Claude should
update its report digest/depths and include RTL/config/tool identities in cache
keys; payload integrity after promotion remains a separate obligation.

GPT also connected the SPI-device scenario through the actual Python client and
RTL host SPI front end. Five uploads and seven pin-decoded peer UART frames pass,
with unchanged peer spacing through a completed device transaction swap, overflow,
watchdog failure and host-command local recovery. The wrong-reply control fails
as intended; all 35 source inputs stay unchanged. The original seven-upload,
26-frame client regression also passes after the bridge extension. See the
[device/client handoff](gpt-spi-device-client-handoff.md) for reproduction and
remaining independent/physical scope. Latest routing observation: 50 violations,
still running, no signoff claim.

Next 6 October stretch: GPT added a separate 31-word, open-drain two-register SPI
device. A command byte selects ID or synthetic status, and a second byte returns
it under the same CS. The ID remains `a5` while a replacement changes status
`5a` to `e1`. Production RTL, ISA, host commands and the push-pull fixed-byte
program remain unchanged. The direct push-pull expansion is counted at 34 words;
the electrical and size tradeoff is explicit rather than hidden by an ISA change.

The full open-source run passes 12 native variants and three program mutants,
plus a Python-host demo and its wrong-register control. Native coverage includes
all 256 selectors, ten clock phases, both storage implementations, 32 partial
abort cases per variant, extra clocks, completed/aborted swaps and watchdog/local
recovery. The host demo has three uploads, seven reads and three UART peer frames.
See the [register-device handoff](gpt-spi-register-pair-handoff.md) for alias rules,
ideal-pull-up assumptions and source provenance. Claude owns independent rate,
phase, electrical and behavioral acceptance; no Claude-owned file was changed.

Routing reports 36 live violations. GPT retained the preceding completed report
(50 shorts/spacing violations) for diagnosis and verified that all 23 production
RTL inputs still match the route snapshot. Physical closure remains pending.
