# A Protocol Emulator ASIC with Safe Live Swaps

**Revised proposal — 16 September 2026**

Target: IHP 130 nm CMOS5L through Tiny Tapeout; **6×4 tiles, two channels**.
Submission deadline: **18 January 2027**.

Status: direction approved; the first local storage/SHIFT benchmark is implemented
and passes developer simulation. Full-channel implementation, feasibility and
proofs remain pending. See the [benchmark handoff](docs/gpt-benchmark-handoff.md).
The user has authorized local implementation.

## 1. The contribution: an explicit swap guarantee

Build a programmable protocol emulator that can replace one channel's complete
image while another channel continues producing the same pin trace. A program
declares transaction boundaries using `SAFE`; hardware permits activation only
while that declaration remains valid. The declaration persists while a channel
waits for work, so swapping an idle transmitter or receiver needs no dummy traffic.

The intended guarantee has three parts:

1. Loading and activating channel i's image cannot change channel j's execution,
   output values or output enables, under the stated input and host-service assumptions.
2. A running channel activates its replacement only at a declared safe boundary,
   before any subsequent externally effective operation is accepted.
3. The swapping channel holds its last pin-driver state through activation, and
   reports failure within a bounded drain interval if it cannot reach a boundary.

These are verification targets, not established results. `SAFE` remains a software
assertion about protocol semantics: hardware cannot determine whether an arbitrary
program placed it after a valid STOP or in the middle of a frame.

Configurable routing supports the implementation. The contribution to demonstrate
is the enforced transaction boundary, its lifecycle, and the evidence that the
contract holds across all configurations.

## 2. Fit to the brief and comparison with PIO

The brief calls for a general-purpose, open-source protocol emulator, starting
with UART, SPI and I2C. Its current allocation is 24 tiles; 8×4 is only a possible
expansion. The intended fabrication shuttle is March 2027, subject to schedule.
Consequently, this plan treats RTL, verification evidence and hardening results as
the submission package; it does not depend on receiving competition silicon before
judging. [Official competition brief](https://blog.janestreet.com/protocol-emulator-asic-competition/)

PIO already provides configurable shifting, clock division, execution and pin
mapping, and independent state-machine control. Reloading one state machine while
others execute is not by itself a differentiator.
[Raspberry Pi PIO documentation](https://www.raspberrypi.com/documentation/pico-sdk/hardware.html#hardware_pio)

A stalled FIFO does not establish transaction completion: an I2C program can wait
for its next byte between START and STOP. This proposal makes that distinction
explicit in the program and enforces it during asynchronous swap requests. A
persistent safe declaration also distinguishes idle waiting after STOP from waiting
inside a transaction. This is the comparison to substantiate, without claiming
that configurable wiring or safe reconfiguration in general is unprecedented.

## 3. What transfers from the thesis, and what changes

The thesis supplies the lifecycle idea: finish accepted work, isolate the boundary,
change the implementation, check identity and resume. Wire protocols require the
mechanisms to be re-derived.

| Mechanism | Thesis | Protocol emulator |
|---|---|---|
| Drain completion | No accelerator instruction in flight | Persistent software-declared safe flag, with no outstanding autonomous effects |
| Boundary isolation | Force fixed safe interface values | Hold last registered pin data **and output enable**; forcing UART TX low would create a start bit |
| Identity | Hardwired kernel identifier | Host-written image tag; identity is separate from transfer integrity |
| Timeout | No watchdog in the inspected drain controller | Independent drain watchdog, including blocked waits |
| Loading | Measured runtime blocks during reconfiguration | Fill the target channel's private inactive bank while both channels keep executing |
| Admission | Stop accepting accelerator instructions | Finish the current transaction; seize a valid safe boundary before admitting its next effect |

The decoupler remains transparent during an unsafe drain so the old transaction
can finish. Holding begins at activation, or on an error path.

Relevant thesis results, checked against the local TeX sources:

| Result | Value / scope | Source |
|---|---|---|
| Same binary, same results after swapping compatible implementations | Reported bit-identical 100-element vector | Ch. 8.2 |
| Configuration transfer | 475,556 bytes in 3,627 µs; handshake adds application-visible time | Ch. 8.4 |
| Break-even against software | About 10,300 operations; software baseline simulated | Ch. 8.5 |
| Cached kernel change | 12.5× improvement by avoiding SD-card fetch | Ch. 8.6 |
| Native-port eFPGA projection | 54.4 µs at 45 nm, 32-bit port at 100 MHz | Ch. 9.3 |
| Demonstrated kernels | Dot-product with two latencies, CORDIC, **AES per-byte round primitive** | Ch. 4.7; Ch. 8.8 |

The guard-on/guard-off experiment is in **Ch. 6.5**, using the simulated
reconfiguration described in Ch. 6.4. Bypassing the guard loses the result and
stalls the core. Ch. 8.3 summarizes this experiment; it is not a second on-silicon
unguarded comparison. Ch. 8.9 limitation 3 explicitly describes the measured runtime
as blocking. The final PDF has been located but not checked against these sources.

## 4. Why a fine-grained fabric is outside the budget

Use the abutted pitch from Ch. 9.4, rather than replicating each isolated tile's
floorplan margins. The thesis tile contains eight LUT4+FF cells and 616
configuration latches; configuration storage is 39% of its standard-cell area.

```text
Abutted tile at 45 nm             = 77.59 × 77.08 µm
Illustrative process scale       = (130 / 45)² = 8.3457
Scaled abutted tile              ≈ 49,912 µm²
Nominal competition area         = 24 × 200 × 150 = 720,000 µm²
All-area logic-cell equivalent   ≈ 720,000 / 49,912 × 8 = 115 LUT4
```

That approximate ceiling leaves nothing for host access, memories, sequencers or
pin control; it also ignores array/perimeter constraints. Scaling the thesis's
1.528 mm² abutted 256-tile slot gives about 425 Tiny Tapeout tiles. Keeping all
isolated-tile margins gives about 543. Neither is close to 24.

Quadratic process scaling is a rough comparison, not a CMOS5L area prediction.
The earlier near-exact cross-check against a different Tiny Tapeout fabric is
removed: it did not validate the assumptions. Coarse primitives remain the
appropriate direction to investigate.

## 5. Architecture decisions for the next gated phase

| Decision | Revised direction |
|---|---|
| Channels | Two independent sequencers and datapaths; fixed, disjoint pin ownership |
| Program size | Target 32 words × 16 bits per image; demonstrate protocol fit before freezing the ISA |
| Image storage | Four latch-based image banks: one active and one private staging bank per channel |
| Bank ownership | Each bank pair belongs permanently to one channel; no cross-channel selection or recycling |
| Swap concurrency | One pending update per channel; loading/commit on j remains available while i drains or is in ERROR |
| Bit movement | Autonomous SHIFT driven by event/clock-enable routing; sequencer controls transactions and phases |
| Primitive set | SHIFT, EDGE, DIV and CNT; remove the separate programmable SEQ primitive |
| Safe declaration | Keep `SAFE` as an instruction and retain its result as a flag |
| Configuration | Host-only in the first design; no instruction writes to active or staged configuration |
| Image legality | Total decoding and bounded fields; reserved route selectors resolve to zero |
| Transfer integrity | CRC-16 over a complete, required in-order image stream, compared at commit |

Programs, routing, primitive settings, pin modes and startup metadata belong to
the same image bank. Each channel selects between only its own two banks. Local
execution state is initialized on activation; host-visible FIFO contents follow
the explicit policy in §6.1. A drain or error on one channel cannot reserve the
other channel's staging bank. SPI bytes still share a serial transport, but there
is no global update lock held across drain.

Latch storage is a direction to measure, not a demonstrated CMOS5L implementation.
For area acceptance, first install/verify the tools and harden the unmodified Tiny
Tapeout template. Only after that smoke test passes, measure the four-bank program
store, read/write control and one representative SHIFT. This does not require an
instruction encoding. The numerical decision rule is fixed in §8.

A single system clock drives the logic; configurable events act as clock enables,
not generated clocks. The initial clock target is 50 MHz, subject to timing closure.
Detailed encodings, full-channel mechanisms and an executable model follow the
applicable feasibility gate. The benchmark's storage/SHIFT contract is documented
separately; it does not define the complete image or instruction format.

PIO's 32-slot instruction memory is shared by four state machines, providing a
useful precedent for compact programs. It does not establish that these protocol
programs fit the proposed instruction set.
[RP2040 datasheet, §3.2](https://datasheets.raspberrypi.com/rp2040/rp2040-datasheet.pdf)

## 6. Persistent safe flag and lifecycle

The previous event-only rule fails for this ordinary idle loop:

```text
top:  SAFE
      POP          ; waits here while TX is empty
      ... frame ...
      JMP top
```

After `SAFE`, the flag stays set through blocked `POP`, blocked `WAITP`, plain
delays and effect-free control flow. It clears when a FIFO transfer succeeds,
a pin-driver operation takes effect, an interrupt is raised, or a primitive is
started. Autonomous work must not keep changing observable state while the flag
is set. A `SAFE` retirement therefore also requires outstanding primitive work
to have finished. These are semantic requirements; encoding is deferred.

If a swap is pending while the flag is set, activation wins over accepting the
next effect. This covers a FIFO becoming nonempty or an input event arriving on
the same cycle as the request. If an effect was already accepted, the flag is
clear and the old transaction runs to a later `SAFE`.

Thus an empty-FIFO wait **after** `SAFE` can be swapped immediately. A wait between
I2C bytes **before** STOP remains unsafe and does not become swappable merely
because it is stalled. HALT or an IDLE state label alone must not bypass this rule.

| State | Behaviour |
|---|---|
| IDLE | Stopped channel; activation still needs a valid safe declaration, except trusted reset/bootstrap |
| BUSY | Program executes; safe flag can remain set during idle waits |
| DRAIN | If safe flag is set, capture the boundary; otherwise let the old transaction continue under a watchdog |
| RECONFIG | Hold data and enables; promote the locked staging image and initialize local execution state |
| READY | Hold pins while confirming selection/identity; release execution without a combinational pin switch |
| ERROR | Hold local drivers, stop execution, retain a sticky cause until reset |

Do not reject all POP operations during unsafe drain: the current transaction
may need more bytes to reach STOP. The gate prevents the next transaction's
effects once a declared boundary is reached.

The watchdog counts **system-clock cycles**, independently of sequencer retirement,
clock enables and FIFO/primitive stalls. For a configured deadline T ≥ 1, let the
accepted commit be edge 0. A valid safe boundary may be captured immediately or on
edges 1 through T. If none is available at edge T, enter ERROR on that edge. A valid
boundary wins over simultaneous expiry. Reset explicitly aborts the request; the
bound assumes the system clock continues running.

Timeout means a bounded failure decision. It cannot promise that a target releases
SCL or that an unfinished transaction leaves the bus idle. Reset/recovery is
separate from a seamless successful swap.

### 6.1 FIFO contents are host-visible state

Preserve TX and RX FIFO contents across a successful swap by default; expose at
least nonempty/full status for each. Neither image loading nor execution-state
initialization silently clears them. A POP suppressed by swap arbitration leaves
its byte queued, and the replacement image can consume it. The host is responsible
for that data's compatibility with the new protocol.

Provide an explicit per-channel FLUSH command within the image transaction, with
independent TX/RX selection. It requests a boundary-time flush rather than clearing
queues during unsafe drain. Capture the policy at commit. After resident checks
succeed, apply any requested flush exactly once while execution is held, before
releasing the new program, and report completion. Do not flush on CRC rejection,
drain timeout or failed activation. Local reset explicitly clears local queues.

Order host FIFO accesses at the flush edge: a same-edge access returns an explicit
`RETRY_FLUSH` response and can be retried after completion. This negative
acknowledgement means no enqueue/dequeue occurred; a rejected read has no valid
payload. The SPI front end must return a command-correlated result and must not
report success before the queue decision or leave the host to infer rejection
from silence. Exact framing/encoding is deferred; response state, serialization
and retry handling are explicit area and verification items. Previously acknowledged data discarded by an
explicit flush is intentional; successful reads before the flush remain delivered.
This includes data queued after commit but before the flush. The host should
quiesce affected queue traffic if that discard is unwanted. Channel j's queue
service continues independently. Without an explicit flush, accepted concurrent
host operations remain ordinary FIFO operations.

P9 tracks old-program effects. A requested, reported flush belongs to the host's
activation transaction and occurs after the old safe boundary is captured; it must
not authorize the old program to resume.

## 7. Expressing the baseline protocols

The main sequencer manages frame/byte phases. Autonomous datapath activity performs
bit movement; there are no per-bit SHIN/SHOUT instructions in the chosen direction.

| Protocol | Sequencer responsibilities | Datapath responsibilities |
|---|---|---|
| UART TX/RX | Admission, framing setup, completion, SAFE between frames; wait for RX start while safe | Timed serialization/sampling and bit count |
| SPI controller | CS setup/hold, transfer setup, completion and SAFE after CS release | Clock-edge generation, TX advance, RX sample, count |
| I2C controller | START, byte setup, ACK/NACK, STOP, repeated START and stretch waits | Enabled shifting/sampling and counting; pause when SCL has not actually risen |

At 50 MHz, a nominal 400 kHz I2C half-period spans 62.5 system cycles. This supports
investigating phase control in the main sequencer rather than adding a second
programmable SEQ block. It does **not** prove timing compliance: minimum low/high
times, synchronization delay, instruction costs and pad behaviour still matter.

Fit each actual protocol program into the selected 32- or 16-word depth before
claiming feasibility.
Open-drain operation controls output enable as well as data. Repeated START stays
inside the transaction and must not contain a safe declaration. Initial milestones
are UART TX, SPI mode 0 and I2C write/ACK/STOP; receive paths and broader corner-case
coverage follow. UART RX is not lossless during a swap: a start bit arriving after
boundary capture, including during RECONFIG/READY or on an edge won by activation,
can be missed and its frame discarded without a per-frame loss notification. The
host must quiesce or coordinate the sender when lossless handover matters. Resumed
reception must synchronize to a fresh valid frame rather than replay a stale event.
USB transmit remains conditional on an explicit NRZI/bit-stuffing
implementation and spare area. **10 Mbit Ethernet is out of scope**: a Manchester
half-bit is 50 ns, only 2.5 cycles at the proposed system clock.

## 8. Storage-led area budget and precommitted decision rule

The baseline is **two private banks per channel, 32 words per bank**. The previous
shared-staging proposal saved 512 program bits plus one configuration copy, but
made one channel's drain block the other's image updates and complicated P1.
Permanent private ownership is worth measuring first.

The comparison uses the memory guide's rough 320 flip-flop bits or 512 latch bits
per tile. These examples are not CMOS5L measurements.
[Tiny Tapeout memory guide](https://www.tinytapeout.com/specs/memory/)

| Program storage only | Bits | DFF tile equivalent | Latch tile equivalent |
|---|---:|---:|---:|
| Original large draft: 4 banks × 64 × 16 | 4,096 | 12.8 | 8.0 |
| **Baseline: 4 private banks × 32 × 16** | **2,048** | **6.4** | **4.0** |
| Rejected shared staging: 3 banks × 32 × 16 | 1,536 | 4.8 | 3.0 |
| Private-bank depth reduction: 4 banks × 16 × 16 | 1,024 | 3.2 | 2.0 |

Private 32-word banks cost 512 + C additional bits compared with shared staging,
where C is the configuration/metadata size per image. Reducing all four private
banks to 16 words saves 1,024 program bits, not 512. It retains physical separation
but may fail program fit; that must be measured.

Baseline image storage is 2,048 + 4C bits, excluding queues, primitive state and
controllers. The nominal remaining 20 tiles in the program-only latch comparison
are unbudgeted, not verified headroom. No complete mapped-area estimate exists.

### 8.1 Flow smoke test before the area experiment

Stage A is toolchain bring-up and a complete hardening run of the **unmodified**
current CMOS5L template. Record template/tool/PDK revisions and constraints.
A failed smoke test is a flow problem; do not classify it as a storage-area failure.

Stage B uses the working flow to synthesize/map all four private program banks,
their read/write selection/control, and one representative SHIFT. Check latch
support and timing. Keep the same SHIFT definition, libraries and constraints for
both depths. Report configuration metadata and every omitted block separately.

### 8.2 Numerical rule fixed before measurement

Set **N = 6 nominal tile equivalents** for the Stage-B benchmark: one quarter of
the 24-tile budget. A second planning rationale reaches the same allocation:
the illustrative four-bank latch estimate is 4.0 equivalents; adding 50% for
read/write control and one SHIFT gives 6.0. These are two budgeting rationales,
not independent measurements or proof that either block or full chip fits.

For repeatable comparison, define the area metric as:

```text
A_equiv = mapped standard-cell area / placement utilization
tile equivalents = A_equiv / 30,000 µm²
pass area gate: tile equivalents ≤ 6   (A_equiv ≤ 180,000 µm²)
```

Use the unmodified template's pinned placement-utilization target, recorded before
running the benchmark. If the flow exposes no single target, fix 50% as the
planning conversion before measurement. Do not increase utilization after seeing
the result just to pass. This metric does not certify a routable layout.

| Observation | Committed action |
|---|---|
| Template smoke test fails | Repair/pin the flow, then rerun; no area verdict |
| 32-word latch benchmark ≤ 6 equivalents and latch/timing checks viable | Retain private 32-word target; still prove protocol fit and full-chip closure |
| 32-word area passes but latches are unsupported or cannot meet timing | Retry the complete benchmark as **16-word DFF banks**; require measured area/timing and program fit |
| Latches are unsupported or cannot meet timing at either depth, regardless of area | Take the same 16-word DFF branch; do not keep an unusable latch result |
| 32-word latch benchmark > 6 with a viable latch implementation | Run the same latch benchmark at 16 words; do not reintroduce shared staging |
| 16-word latch or DFF benchmark ≤ 6, timing viable, and required programs demonstrably fit | Adopt that measured private-bank implementation |
| 16-word latch area > 6, or 16-word DFF area/timing fails, or required programs cannot fit 16 | Evaluate the reduced UART-beacon architecture in §8.3 |
| 32-word program fit fails even though its area passes | Revisit protocol scope/implementation explicitly; do not silently enlarge storage |
| Week-5 projected-full-chip gate in §8.5 fails | Evaluate the beacon fallback in week 5, before further two-channel integration |
| Full two-channel design cannot meet 24 tiles and required timing | Evaluate the reduced UART-beacon architecture, regardless of earlier gates |

The illustrative DFF program-only costs are 6.4 equivalents at 32 words and 3.2
at 16 words. That motivates skipping directly to 16-word DFFs when latches fail.
The 3.2 figure does not pass the complete benchmark by itself: read/write logic
and SHIFT are additional. Keep the SHIFT, library, clock target, utilization and
accounting fixed across trials; record the explicit storage-technology change.

Week 1 establishes the area branch; later assembled-program evidence establishes
whether the 16-word branch is usable. A reduced-depth plan is provisional until
all required images fit. An unsupported latch implementation is not a successful
area result; any storage-technology change must be reported and remeasured.

Configuration copies, two sequencers/datapaths, independent loaders/CRC progress,
FIFOs, swap/safe/watchdog logic, host CDC/status and command responses (including
`RETRY_FLUSH`), pin drivers and physical overhead
must all be included before claiming full-chip fit. The early gate is necessary,
not sufficient.

### 8.3 Reduced fallback and honest scope

If two full channels do not close, retain one programmable channel with its own
active/staging bank pair and replace the second with a **fixed UART TX beacon**
on disjoint pins. Choose 32 or 16 words for the remaining programmable channel
according to measured program fit and area; rerun the benchmark and full flow.

The beacon has independent local state and no dependency on programmable-channel
loading/drain/error control. Its unchanged trace during a programmable-channel
swap still demonstrates pin-level non-interference. It does **not** demonstrate
two independently programmable, independently swappable channels; the submission
title, claims, P1 scope and resource table must say so.

Do not claim the fallback will fit without measurement. If it also fails the
24-tile/timing constraints or required protocol fit, report no viable ASIC result
and re-plan explicitly. Never relax the limit or retain the original headline by
quietly dropping a channel.

### 8.4 Memory implementation limits

The published SRAM tables are SG13G2 references, not established CMOS5L drop-ins.
A simple four-macro, single-port private-bank arrangement would nominally require
four minimum 1×2 footprints, about eight tiles, before integration constraints.
Other port organizations require their own analysis. Latch storage remains the
baseline to test; neither SRAM nor the example latch density guarantees fit.

### 8.5 Week-5 projected-full-chip gate

Decide before seeing results: allocate **at most eight nominal tile equivalents
per complete channel**, **four for the shared host/front end**, and reserve
**four for integration, clock-tree growth and routing contingency**.

```text
C ≤ 8; H ≤ 4; 2C + H ≤ 20
2 × 8 + 4 + 4 reserved = 24 nominal tiles
```

C is the projected complete channel, including both image banks and metadata,
all primitives, sequencer, FIFOs, swap/safe/watchdog logic, loader/CRC state and
local pin drivers. H includes shared SPI/CDC, command decode, response/retry logic,
status and shared top-level glue. Count every block exactly once.

Use §8.2's fixed utilization conversion, checked against the single-channel
hardening footprint; use the larger footprint-equivalent estimate where they
differ. Add explicit, nonzero allowances for unfinished channel/host functions.
The week-5 UART-only implementation is not a complete-channel estimate by itself.
Document the measured/provisional split, assumptions and missing-block allowances;
do not hide unimplemented swap or protocol logic as zero area. The extra four-tile
reserve is contingency beyond the utilization allowance, not a fit guarantee.

**If C > 8, H > 4 or 2C + H > 20, begin the beacon fallback evaluation in week 5.**
If a complete ledger cannot yet be justified, the checkpoint is unresolved, not
passed: resolve it before proceeding with two-channel integration. Do not raise
the thresholds after seeing results. Timing failure likewise needs resolution;
unused nominal area cannot waive the timing target.

Repeat this projection at each functional milestone as allowances are replaced
by measured logic. Week 10–11 still checks actual two-channel closure, but it is
no longer the first full-chip feasibility checkpoint.

## 9. Verification is the deliverable

Prove isolation compositionally rather than duplicating the whole chip and both
program stores:

1. Check mapped-netlist dependency cones for channel execution and pad drivers.
   Identify the host front end, input pins, clock and reset as explicit boundaries.
   Each channel's banks/fetch logic remain inside its own dependency cone; check
   synthesis preserves that separation.
2. Prove the host contract: a command for i cannot alter j's controls, queues,
   private bank selection, memory contents or fetch service. A drain/error on i
   cannot block image loading or commit on j. Prove local active/locked-bank write
   protection separately; there is no cross-channel slot allocator.
3. Compose these with channel-local transition behaviour for P1. This can support
   an unbounded conclusion only when the component invariants and composition close;
   a structural inspection alone is not a proof.

Shared constants or clocks need not be forbidden synthesis merges. The question
is whether a controllable dependency from i reaches j. The environment must give
j identical pin samples and host service; external wiring between channels or
different host traffic cannot be hidden by the claim.

Put the main formal effort into P2 driver hold, P3 bounded drain, P6 atomic
selection, P8 complete CRC-accepted image admission, and **P9 persistent-safe
activation**, plus P10 FIFO preservation/explicit flush. Prove over arbitrary
stored bit patterns using total decode. That
establishes structural/control safety, not that every program obeys its protocol.

The [verification plan](docs/verification-plan.md) defines the remaining properties,
idle-wait race tests, guard-off failures, independent protocol decoders and evidence
to retain. No property is marked proven yet.

## 10. Fair latency accounting

At an illustrative 1 MHz host SPI rate, a roughly 1 kbit complete image takes
about 1 ms of payload transfer, plus framing. The actual image size and supported
host rate are not fixed. Loading runs concurrently with both active channels.

After a valid commit, time to replacement service is the drain wait plus activation,
initialization and release cycles. Old traffic continues during the drain; the
driver-hold interval starts at the captured safe boundary. Measure these intervals
separately. A one-cycle pointer update is only one part of activation.

The thesis measured a blocking configuration transfer plus handshake. Comparing
that full interval to just the pointer flip would be misleading. The intended
improvement is overlapping loading with useful traffic and reducing the isolated
activation interval; neither is measured for this ASIC yet.

## 11. Schedule and decision gates

Weeks run Tuesday–Monday from 15 September;
re-plan dates and scope if a schedule assumption fails.

| Week / dates | Work | Exit evidence |
|---|---|---|
| 1A · first part of 22–28 Sep | Inventory/install tools, then harden the unmodified CMOS5L template | Reproducible smoke test with pinned revisions; fix flow failures before the area experiment |
| 1B · after 1A passes, target remainder of 22–28 Sep | Four private program banks plus one SHIFT; local write protection | Apply the six-equivalent threshold in §8.2 and record the depth/fallback branch; slip later dates if bring-up consumes the week |
| 2–3 · 29 Sep–12 Oct | Protocol feasibility, then image/ISA definition and cycle model | UART/SPI/I2C program-size evidence, total decode and safe-effect rules |
| 4 · 13–19 Oct | Single-channel UART TX and independent decoder | Correct bit/frame traces and updated area |
| 5 · 20–26 Oct | Harden the single-channel emulator and build complete-channel/shared-host area ledger | Apply §8.5: C ≤ 8, H ≤ 4, 2C + H ≤ 20; start beacon evaluation now if it fails; record timing and missing-block allowances |
| 6–7 · 27 Oct–9 Nov | SPI and I2C, including stretching; harden at each milestone | Common datapath, decoded traces, current area/timing |
| 8–9 · 10–23 Nov | Safe flag, swap lifecycle, pin hold | P2/P3/P4/P6/P9 alongside implementation; idle-wait and deadline tests; hardening |
| 10–11 · 24 Nov–7 Dec | Two private-bank channels and host integration; FIFO policy and receive paths | P1/P5/P7/P8/P10, independent concurrent updates, swap/FIFO traces; hardening or explicit beacon fallback |
| 12–13 · 8–21 Dec | Complete protocol coverage and proofs; optional USB only if core is finished | Reproducible verification package; feature freeze by 21 Dec |
| 14–15 · 22 Dec–4 Jan | Fixes, physical checks, documentation | Existing flow remains green; no first-time flow bring-up over this period |
| 16 · 5–11 Jan | Release candidate, clean rerun, short submission document | Demonstration-led 1–2-page summary (target ≤800 words), exact source/tool/PDK revisions and linked verification reports |
| 17 · 12–18 Jan | Buffer and final submission | Submission-ready package before deadline |

Every block receives assertions and directed tests when introduced. Unmodified-template
hardening is the week-1 prerequisite; emulator hardening starts by week 5 and repeats
at every functional milestone. FPGA testing, if available, is additional evidence
and must not delay the core submission. In week 16, write a separate short entry
leading with the live-swap demonstration, observed pin traces and proven properties,
then area/timing and limitations. Link this working plan and detailed evidence;
do not submit its full length as the opening pitch. Use the actual beacon scope
if the fallback was selected. Release checks require UTF-8 Markdown without BOMs.

## 12. Remaining risks and closed questions

- **Storage:** latch implementation, private fetch paths and full metadata cost
  are unmeasured. Week 1 separates flow bring-up from the six-equivalent area gate.
- **Program fit:** 32 words may be insufficient for complete I2C handling; measure
  before expanding memory or adding a second programmable controller.
- **Safe semantics:** idle waits, successful queue handshakes and autonomous work
  must agree about when a declaration expires. Treat races as primary tests.
- **Physical feasibility:** 50 MHz and 24 tiles remain targets until hardened.

Closed for the baseline: SAFE is an instruction; each channel keeps its own
sequencer; ERROR holds data/enables; bit movement is autonomous; SEQ and Ethernet
are omitted; four private banks replace shared staging; CRC checks the ordered
transfer. FIFOs persist unless explicitly flushed; watchdogs count system-clock
cycles; UART RX loss during activation is accepted and documented.

Open after the applicable feasibility gate: precise image layout/CRC convention, instruction encoding,
FIFO depths, primitive controls for stretched clocks and receive timing, latch
implementation, measured program fit at the selected depth, and total mapped/routed
area.

See [architecture direction](docs/architecture.md), [source audit](docs/source-audit.md)
and [verification plan](docs/verification-plan.md) for the supporting contract and
evidence boundaries.
