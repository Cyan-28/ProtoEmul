# Verification plan

Planned 16 September 2026, before any hardware existed. What has been done since is summarised
here, as of 31 December 2026. The plan itself follows unchanged, except for section 6. It predates the
58-word banks, the packet line engine and the 8x4-tile target.

**Done**

- *Proven without a time limit, at the chip's 58 words:* the program store with its latches, instruction fetch, and the basic
  instructions.
- *Proven without a time limit, at a reduced size:* the swap guard (3-bit deadline), image loader (4 words), long programs (16
  words), packet queue (4 bytes), and one assembled channel (one-word program, 2-byte queues, 3-bit timers). The bit
  timer, pin driver, input path and activation controller are proven too.
- *Checked for 10 clocks from reset only:* the full instruction set.
- *Do the proofs notice bugs?* `python formal/prove.py --faults` plants 40 faults in the hardware, and a proof fails for each.
  Before 29 December the guard's proof did not say that a swap needs a `SAFE`, and the loader's did not check how the CRC
  is worked out. Both do now.
- *Simulation:* swap of one channel with unchanged pin timing on the other, a real Python client on
  the SPI pins with injected faults, and independent decoders for UART, SPI, I2C, USB, Ethernet and
  the [other protocols](surprise-protocols.md). Random programs, packets, resets and swaps run on the whole chip.
- *Other people's decoders:* sigrok, logic analyser software written by others, decodes 20 recordings of the pins, and
  `tests/decode.py` compares them with what the tests sent. It covers every protocol here except Ethernet, for which it has no
  decoder. There our own code turns the wire into bytes, and Wireshark judges ten frames that the chip sent, six that it accepted, and damaged copies. It also matches the two pings of `tests/chip/demo_network.py`, one to the chip and one through it, with their replies. For PS/2 it follows only the keyboard's side, and for DMX512 only the first frame.
- *What the swap guard prevents:* measured at 40 moments in an I2C write, with and without it
  (`tests/chip/demo_unguarded_swap.py`).
- *Do the checks notice bugs?* Faults planted in the hardware, programs and test peers are detected. Four
  independent reviews found bugs that the checks had missed; see the [findings](review-findings.md).

**Not done**

- No property P1 to P10 is proven for the whole chip. In particular there is no proof that the two
  complete channels are isolated, only proofs of the storage and simulation of the rest.
- The packet sender and receiver are proven for any settings, and so is their handshake with the program. The timing of the receiver's samples and its Manchester clock recovery rest on simulation.
- The DShot600 (both newer programs), LIN commander, TM1637, N64, USB Power Delivery and CAN node tests each swap at one chosen moment.
  On 1 January 2027 they were also run with `SWAP_LATE=n`, which asks for each swap n host commands (about 19 us each) later: 8 moments each, or 5 for
  the N64 controller, whose reply is soon over. All passed. That sweep is not part of the GitHub run.
- Most safe-flag and swap-offset cases in sections 3 and 4 were run for some programs, not all.
- The simulations of the source use flip-flops in place of the latch store. Only the gate-level tests
  use the latches: without delays, and with them in four tests at each corner. Setup and hold rest on layout analysis.
- Nothing has run on a board or with a real device.

Every proof, with what it claims, is listed by `python formal/prove.py --list`, and GitHub runs them on each push. Reports from before
December describe an earlier chip and are in the [archive](../archive/README.md).

Tools are constrained to open-source and free alternatives; the selection and the
authoring rules it forces are in the
[verification toolchain](verification-toolchain.md). Note especially that the
open-source Yosys frontend has no concurrent-SVA support, so every property below
is written as an immediate assertion using `$past`, not as an SVA property.

The objective is a reproducible package showing both a successful safe swap and
the failure prevented by the guard. Verification and hardening evidence are
submission deliverables; the plan does not depend on pre-judging competition silicon.

## 1. Prove isolation by composition

A two-copy full-chip memory miter is not the default P1 proof. Decompose it:

1. **Channel boundary:** enumerate every external influence on channel j: its pin
   inputs, host data/control interface, and system clock/global reset. Its two
   private image banks and fetch/selection logic belong inside the channel boundary.
   Verify the mapped netlist has no path into them from the other channel.
2. **Host control:** prove that commands addressed to i cannot create a j write,
   reset, start, FIFO transfer or interrupt-clear. Image loading must not introduce
   j execution/fetch stalls or block j data service, image loading or commit.
3. **Private banks:** prove each channel's active/locked-bank write protection
   and atomic local image selection. Check that host addressing cannot cross bank
   ownership, even during local reset, failure or interleaved image transfers.
4. **Channel behaviour:** identical local state, image reads and inputs give identical
   next state and output-data/output-enable values.
5. Compose these invariants to conclude cycle-by-cycle P1, and recheck dependency
   cones after synthesis. Shared constants or global clock trees are not failures;
   an unaccounted controllable cross-channel dependency is.

The shared-slot allocator has been removed. P1 now composes the structural channel
boundary with the host front-end proof and each local bank's properties. Any
memory abstraction still needs a refinement argument connecting it to the actual
store. Do not assume away host decode errors, write enables or stalls being tested.
Prove that image locks and transfer progress are local: a stalled or failed i
update must not block a legal j update.

An unbounded conclusion requires inductive component invariants and a sound
composition argument. Record assumptions, proof engines and results. A passing
bounded check establishes only its reported depth. Use small two-copy checks as
diagnostics if useful; do not claim that inspection has already proved the design.

### Environment contract

Compare runs with the same system clock/global reset, j's external pin samples
and offered j data traffic. Demonstrate that i-only commands do not change j's
acceptance/service timing internally. The host SPI wire is serialized: time spent
transmitting different commands is not an architectural guarantee of identical
external host scheduling.

External wiring from i to j can change j's observed inputs and is outside P1.
Global reset, a changed system clock or different host data supplied to j are also
outside that equivalence premise. Cover tests must show these assumptions still
allow active traffic and actual swaps.

## 2. Property inventory

| ID | Property | Main corner cases |
|---|---|---|
| P1 | Other-channel data/enables and execution are unaffected; update progress is independent | i stuck in DRAIN/ERROR while j loads/commits, local resets, concurrent pending requests and uninterrupted fetch/data service |
| P2 | Swapping channel holds driver data/enables through RECONFIG/READY/ERROR; release itself creates no pin change | Opposite new pin modes/values, stale primitive state, activation failure |
| P3 | Every accepted drain reaches safety or ERROR by T system-clock cycles after acceptance | No instruction retirement, disabled channel execution enable, indefinite stretch, T=1, boundary/deadline coincidence |
| P4 | ERROR remains sticky until the specified reset | Commands, new transfers and arbitrary image bits cannot escape it |
| P5 | Only the addressed channel's inactive, unlocked bank is writable | Simultaneous commit/write, wrong channel/bank, local reset and other-channel ERROR |
| P6 | Program/config/metadata selection changes atomically for the target only | One local flip per request, fixed ownership, actual pointer/valid status on failure, no stale local fetch |
| P7 | Fixed ownership/open-drain rules hold for all image bit patterns | Reserved opcodes/selectors, invalid host/channel/bank indices, reset and error |
| P8 | Only a complete CRC-accepted frozen transfer can activate; selected tag agrees | Short/extra/reordered writes, wrong target/tag, bad CRC, write after commit |
| P9 | Activation uses a persistent valid safe declaration with no accepted invalidating old-program operation since it | Idle POP/WAITP/delay, successful FIFO effects, primitive launch/completion, interrupts, same-cycle races |
| P10 | FIFO order/content survives default swaps; only an explicit successful-activation flush discards entries | POP losing arbitration, TX/RX preservation, requested flush, explicit RETRY_FLUSH and host retry, CRC/timeout/activation failure |

P8 is not a universal corruption-detection claim: CRC collisions and storage faults
after loading are outside streaming CRC coverage. Prove consistency between CRC
updates and actual accepted storage writes for each independent channel transfer.
Bootstrap from reset is an explicit
exception in P9, with quiescent state; HALT/IDLE must not create a general bypass.

For P9, prove both directions needed for utility: invalidating effects clear the
flag, and effect-free stalled/delay cycles preserve it. SAFE cannot establish
safety while autonomous effects remain pending. If commit captures a valid flag,
no competing old-program effect may be accepted on that edge. Requested activation
flushes are explicit host effects after boundary capture, not old-program execution.

Total decode permits proofs over arbitrary configuration words. It does not imply
every image is protocol-correct or eventually reaches SAFE. Watchdog properties
must hold even for programs that do neither.

For P3, commit acceptance is edge 0; a boundary can be captured then or on system
edges 1 through T. On edge T, capture wins if a valid boundary exists; otherwise
enter ERROR. The counter runs independently of the instruction clock enable and
retirement. Assume a running system clock and no intervening reset. Do not assume
that a blocked program makes progress.

## 3. Mandatory safe-flag regression cases

1. SAFE then empty POP forever: commit succeeds without injecting data.
2. SAFE then WAITP for a start edge that never arrives: commit succeeds.
3. SAFE then a long plain delay: commit uses the preserved declaration.
4. Commit coincides with a now-successful POP/PUSH, receive trigger, pin write,
   interrupt or primitive launch: captured safety prevents that old effect.
5. The same effect succeeds one cycle before commit: the old transaction must
   drain to a new declaration.
6. Empty FIFO inside I2C after START but before STOP: stalled is still unsafe.
   Supplying necessary bytes may complete drain; starving it must time out.
7. SAFE attempted while an autonomous shifter is active: no false activation;
   complete pending work before establishing usable safety.
8. Boundary and deadline coincide; repeated commit; reset during transfer/drain/
   promotion; halt without a safe declaration; stale wait/input events after swap.
9. Leave channel 0 in unsafe empty-POP drain indefinitely and load/commit channel 1
   before 0 times out; repeat with 0 in ERROR. Check private images, CRC progress
   and host service. Repeat symmetrically and with simultaneous pending commits.
10. Assert no sequencer retirements and hold its execution enable low through T
    system clocks: the watchdog must still enter ERROR on time.
11. At activation failure before and after pointer promotion, check pointer/valid
    readback, held ERROR, bank locks, and independence of the other channel.

These cases specifically distinguish a persistent flag from a SAFE pulse.

### FIFO preservation and flush tests

- Queue distinct TX/RX sentinel sequences, swap with default policy and compare
  ordered contents against accepted host/program operations, including a POP that
  loses the swap race. The unpopped byte must be available to the replacement.
- Check nonempty/full status before/after swap. Pending configuration must not
  silently clear either queue.
- Request TX-only, RX-only and both-queue flushes. They take effect once, at
  successful activation completion, before the first new instruction; unaffected
  queues retain their data.
- Queue more data after commit: entries still present at the flush edge are
  intentionally discarded under the explicit policy. Completion/status must agree.
- A host access to a queue on its flush edge returns the command-correlated
  `RETRY_FLUSH` negative acknowledgement, with no enqueue/dequeue and invalid read
  payload. Retry after completion and require exactly one eventual successful
  operation. Verify earlier acknowledged reads and other-channel access.
- Drive the real SPI front end for these races. Distinguish success, RETRY_FLUSH
  and malformed-command errors; no silent rejection or premature success. Check
  response ordering under back-to-back commands and that response state is included
  in the shared-host projection. Numeric framing is deferred.
- Bad CRC, incomplete transfers, drain timeout and failed identity/activation checks
  do not execute a pending flush. Local reset explicitly clears only local queues.
- A flush pending during unsafe I2C drain must not remove the bytes needed to reach
  STOP. FIFO preservation never grants permission to ignore old-protocol payload
  compatibility; the host owns that transition.

## 4. Protocol evidence

Use independent trace decoders that consume output data, output enables and
resolved input levels. They must not call the sequencer's execution routines.

- **UART:** all byte values, start/data/stop durations, back-to-back frames, TX idle
  waits and RX start/midpoint cases. Sweep commit at every cycle offset. Inject
  starts during RECONFIG/READY and on a request edge won by activation: loss of
  those frames is permitted without a per-frame loss notification. Require clean
  resynchronization to a subsequent fresh frame, not lossless swap reception.
- **SPI:** mode-0 full-duplex TX/RX patterns, first/last bits, CS timing, input
  synchronization delay and every commit offset. Broader modes require separate
  evidence before being claimed.
- **I2C:** write/read, ACK/NACK, repeated START, stretching during data/ACK, delayed
  rise and stuck lines. Check data stability while SCL high except START/STOP,
  decode bytes independently and require SAFE only after completed STOP/bus-free.
- With a sufficiently long deadline, sweep all commit offsets in each finite I2C
  transaction and show completion before replacement. Separately force deadline
  expiry in every phase and check held ERROR, without claiming the bus becomes idle.
- Drive continuous UART on j while i loads and swaps I2C/SPI images. Compare full
  driver traces under the stated identical-input conditions.
- Disable the guard only in a verification harness and require a decoder-detected
  failure. Preserve both guarded and unguarded waveforms; omit the bypass from
  the production design.

Randomize payloads, dividers, host timing, transfer faults and external stretching;
retain seeds and minimized failing traces. Deterministic decoding must check timing
and framing as well as payload values.

The thesis precedent is Ch. 6.5's adversarial guard experiment, with reconfiguration
simulated per Ch. 6.4. Its unguarded failure is a lost result/stalled core.
Ch. 8.3 summarizes it. Do not describe it as an unguarded physical-bitstream test.

## 5. Flow bring-up, decision gates and implementation

Follow the [proposal schedule](development-notes/protocol-emulator-proposal.md):

- Week 1A: inventory the actual tools/WSL environment, install what is missing, pin
  template/tool/PDK versions, and harden the unmodified CMOS5L template. Preserve
  the logs. Do not attribute a failing smoke test to memory size.
- Week 1B, after 1A passes: map all four private program banks, their read/write
  control and one fixed representative SHIFT. Test local write protection/latch
  timing. Apply proposal §8.2's **six nominal tile-equivalent ceiling** using mapped
  cell area divided by the preselected placement utilization and 30,000 µm².
- If viable 32-word latches exceed six, measure 16-word latches. If latches are
  unsupported or untimeable at either depth, retry **16-word DFF storage** even
  when latch area passed. Map the complete block: the 3.2-equivalent program-only
  estimate does not establish a pass. Keep 16 only if measured area/timing passes
  and required programs demonstrate fit; otherwise evaluate the beacon fallback.
  Keep SHIFT, libraries, utilization, clock and accounting fixed across trials.
  Check each decision-table branch, including area-pass/latch-fail, without
  treating a missing synthesis/timing result as an area pass.
- Weeks 2–4: total decode, model/decoder independence, actual program-size evidence
  at the selected depth, then single-channel UART. Program fit remains a separate
  gate from storage area.
- Week 5: harden the single-channel emulator and apply proposal §8.5's projected
  full-chip gate: C ≤ 8 complete-channel equivalents, H ≤ 4 shared-host equivalents,
  and 2C + H ≤ 20, with four reserved for integration/routing. Include metadata,
  FIFO/flush, lifecycle, CRC and host response/retry costs, even if unfinished.
  Mark measured versus provisional allowances and count each block once. Use the
  larger of the fixed-utilization estimate and hardening footprint as specified.
  Exceeding any limit triggers beacon evaluation now; an unjustified ledger is
  unresolved. Repeat at every functional milestone, not only final integration.
- Weeks 6–7: SPI/I2C datapath/timing and program-size checks.
- Weeks 8–9: lifecycle P2/P3/P4/P6/P9 plus FIFO P10 alongside their implementation.
- Weeks 10–11: host and two private-bank channels; close P1/P5/P7/P8/P10 and
  end-to-end concurrent-update regressions.
- Weeks 12–13: finish obligations, counterexample review and feature freeze.
- Weeks 14–17: physical checks, documentation, clean reruns and buffer. Week 16
  produces a separate demonstration-led 1–2-page submission summary (target ≤800
  words), linking traces, property results and area/timing reports; use the actual
  fallback scope if selected. Check all released Markdown is UTF-8 without BOMs.

If bring-up consumes week 1, move subsequent milestones explicitly. No area result
is valid without the successful smoke test and no full-chip fit follows from the
six-equivalent sub-block gate.

### Reduced fallback evidence

When the week-5 projection or actual two-channel 24-tile/timing gate fails,
evaluate one programmable
channel plus a fixed, independently running UART TX beacon on disjoint pins.
Compare the beacon's complete trace under arbitrary permitted image updates,
drain, timeout/error and local resets of the programmable channel. Its clock/global
reset assumptions must be stated.

P1 then covers pin-level isolation of that fixed beacon; it no longer claims two
programmable/swappable channels. P2–P10 apply to the remaining programmable engine
as appropriate. Rerun area, timing and protocol-fit checks. If the fallback also
fails, report no viable ASIC result and re-plan instead of silently relaxing scope
or thresholds.

## 6. Required artifacts and claims

Retain source/tool/PDK revisions, invocation scripts, image sizes, seeds,
waveforms, decoder results, property statements, assumptions and proof logs.
For each property report proven, bounded-to-N, failing or not run. The current state is
summarised at the top of this page.

Report host transfer, CRC completion, commit-to-boundary wait, pointer selection,
initialization/release and first replacement-service latency separately. The old
channel continues working during unsafe drain; pad hold begins at boundary capture.
Never compare only a pointer flip with the thesis's full blocking transfer.

Record storage and complete-channel mapped area, latch/clock constraints, routed
area, timing margins and physical checks. A cycle assertion cannot prove physical
glitch freedom: inspect registered pad paths and verify implementation timing,
including latch and reset behaviour.

## 7. Environment inventory

**Superseded.** The table below records the 16 September read-only inventory. Tools
have since been installed and run locally; see
[reports/claude-verification-status.md](../archive/reports/claude-verification-status.md)
for the current toolchain, versions, licences and Windows failures.

Re-inspected 16 September 2026 by the verification/physical-flow agent. Read-only
observation: nothing was installed, cloned, configured or executed beyond version
queries. This supersedes the earlier partial record.

| Component | Observed | Consequence for week 1A |
|---|---|---|
| WSL distributions | **None installed** (`wsl -l -v` reports no distributions) | The earlier note that WSL "may provide a separate toolchain" is withdrawn. There is no Linux userspace to inherit tools from |
| Docker | Client 29.6.2 present; **daemon not reachable** (`npipe:////./pipe/docker_engine` absent) | Docker Desktop has not been initialized. On Windows its backend would itself need a WSL distribution |
| Python | **3.11.9, executes successfully** | Corrects the earlier record of a non-executing WindowsApps alias. The cycle model and assembler have a working interpreter |
| Git | Present (`mingw64`) | Usable |
| Network | `git ls-remote` to the template repository succeeds | CI-based flow is reachable |
| Disk | 117 GB free on C: | Sufficient for either local or CI-based flow |
| yosys, iverilog, verilator, klayout, magic, netgen, openlane, make | Absent on PATH | No local ASIC flow exists today |

### Flow route: CI hardening is the documented default

The Tiny Tapeout IHP template hardens through **GitHub Actions running LibreLane**;
its documentation states the action "will automatically build the ASIC files using
LibreLane," with local building offered only as an optional alternative. The
week-1A smoke test therefore does not require installing a local ASIC toolchain,
and the missing WSL/Docker environment is not on the critical path for it.

Two consequences the lead should weigh before week 1A:

1. **The default flow publishes.** Hardening through the template's action means
   pushing to a GitHub repository. For the unmodified template that is harmless.
   From week 1B onward it means this project's own RTL leaves the machine.
2. **A local flow is still worth having for iteration**, since CI turnaround and
   minutes bound how often the storage benchmark and week-5 ledger can be re-run.
   Standing one up requires installing a WSL distribution or initializing Docker
   Desktop, neither of which exists yet. Budget that setup explicitly rather than
   assuming an inherited toolchain.

Nothing above changes an architectural decision, an area gate or a property.
Tool and PDK revisions remain unpinned; pinning happens during week 1A itself.
