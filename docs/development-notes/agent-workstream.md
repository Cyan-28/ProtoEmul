# Agent workstream: verification, physical flow and evidence

Assigned 16 September 2026. This handoff allocates the accepted plan; it does not
change the architecture. This turn is planning only.

The [work split](work-split.md) records both assignments. The
[proposal](protocol-emulator-proposal.md) owns scope, schedule and gates;
the [architecture](../architecture.md) owns behaviour. The
[verification plan](../verification-plan.md) remains the detailed check inventory.
The [verification toolchain](../verification-toolchain.md) records the open-source-only
tool selection, the no-concurrent-SVA authoring constraint and the latch/formal
interaction.

## Current status, 5 October 2026

**This section exists because `work-split.md` directs the lead to "read Claude's handoff
for current progress", and everything below it is the original 16/24 September planning
allocation. That planning content is unchanged and still accurate as an allocation; it
is not a status report and was never meant to be read as one.**

The live record is
[reports/claude-verification-status.md](../../archive/reports/claude-verification-status.md). That
file, not this one, carries every result, every digest and every stated limitation. This
section is deliberately a pointer plus a summary: duplicating the report here would just
create a second thing to go stale, which is the problem this section is fixing.

### Where the verification suite stands

`flow/run_all.sh`, 34 groups. Every group has a current PASS except one deliberate red,
below.

| Area | State |
|---|---|
| Unbounded formal | guard, pin bank, queues (depths 1-3), sequencer (16 and 32 words), DFF store, local-reset store, image store, **DIV**, **input sync**, **image loader (P8 gate)**, **activation controller**, **latch storage at both depths**, **the deployed local-reset store** |
| RTL versus netlist equivalence | 19 modules attempted, all established, 17 unbounded and 2 to 30 clocks; includes the sequencer and both program stores. Generic netlist only |
| Independent protocol decode | UART TX/RX, SPI mode 0, I2C probe/write/read/combined, all with negative controls |
| Independent host-side | client fault injection: 8 transport fault classes against the real unmodified client on RTL |
| Area | SG13G2 **proxy** only on my side. The lead's CMOS5L mapping result is independently arithmetic-checked, not re-run |

### What I need from the lead

1. *Resolved 26 December 2026: the harness was rewritten, not recovered. It passes to
   depth 18, and the text below is kept as the incident record.*
   **`formal/channel_fv.sv` is missing and I destroyed it**, with a cleanup glob on
   2 October; no copy survived on disk. It is the harness behind the assembled-channel
   launch-atomicity result. Section 4g records the incident and section 4j is marked
   unreproducible until the file returns. Group 15 reports a missing input rather than a
   verdict, and group 1b is red, by design, while it is absent. Recovery is from OneDrive
   version history and is the one item I cannot do myself.
2. **A design input, not a request.** The host correlation window is now measured, not
   argued: a captured SPI response replayed as the answer to the **next** command is
   rejected, and the **same** frame replayed 256 commands later is **accepted**. The
   window is therefore exactly 256 commands, because marker, opcode and an eight-bit
   sequence are all that correlate a response. This is not a client defect -- no
   eight-bit correlator can do better -- but it means "never retry" does not by itself
   bound the damage from a slow device.

   The consequence is for the adapter, and it sharpens a requirement already in the SPI
   client handoff: "bound its own I/O wait" has to mean bounded to something shorter than
   256 host commands, or the correlation has to be widened. Worth settling before
   hardware exists. Evidence is CF7 in 4x.4a of the report.

3. Nothing else. No change to RTL is requested; the two property gaps found by mutation
   sweeps this week (loader write index, activation success-while-held) were closed by
   adding properties to my harnesses, not by asking for RTL edits, and one of them turned
   out to be a provably equivalent mutant.

### What I am not claiming

- No physical closure of any kind. Routed area, routed timing, DRC, LVS and latch
  physical timing are all open, and the lead's own CMOS5L account has detailed routing
  still unclean.
- No whole-chip or whole-channel P-property is complete. Section 10 of the report tracks
  each of P1 to P10 individually.
- The unbounded results added this week rest on a **single** reachability engine.
  k-induction cannot corroborate them for stated structural reasons and `avy` does not
  execute on this host.
- No single uninterrupted run of all 34 groups has completed here: the suite is about
  fifty minutes and the agent harness running it caps a job at thirty. The groups were
  validated in pieces, which is recorded in section 1b of the report along with why that
  is not equivalent to one end-to-end run.

## Ownership and collaboration

| Owner | Responsibilities and files |
|---|---|
| Lead assistant | Architecture, ISA/image schema, synthesizable RTL including benchmark variants, cycle execution model, assembler, protocol programs, integration decisions and final submission narrative |
| Verification/physical-flow agent | `tests/`, `formal/`, `flow/`, `.github/workflows/`, `reports/`, `docs/verification-plan.md` and this handoff |

The implementation directories above are planned paths. Tests include independent
wire decoders and harnesses; the lead owns the executable design model. The agent
reports failures and minimal reproductions; the lead fixes design RTL and resolves
contract changes. Neither workstream edits the other's files without a handoff.
Each milestone handoff identifies source revision, interface changes, requested
checks and outstanding limitations. The agent returns evidence and a gate verdict;
the lead records the resulting integration/scope decision under the accepted rules.

## First tasks and feasibility gates

1. **Week 1A:** the read-only inventory is **done** (verification plan §7,
   16 September): no WSL distribution exists, the Docker daemon is unreachable,
   no ASIC tools are on PATH, but Python 3.11.9 runs, Git works, the template
   repository is reachable and 117 GB is free. Remaining 1A work:
   pin template/tool/PDK revisions and constraints, then harden the **unmodified**
   CMOS5L template. The template's documented default hardens through GitHub
   Actions running LibreLane, so no local ASIC toolchain is required for the smoke
   test; a local flow is optional and would first need a WSL distribution or an
   initialized Docker Desktop. Preserve commands and logs. A failed smoke test
   means no storage-area verdict. The default flow publishes to a
   repository.
2. **Week 1B:** consume the lead's four-private-bank/read-write-control plus one
   representative SHIFT benchmark. Check write protection, latch support and timing.
   Use mapped cell area / pinned utilization / 30,000 square micrometres; require
   at most **six nominal tile equivalents**. Pin the template utilization before
   measurement, or 50% if no single target exists. Record metadata/omitted blocks.
3. Keep SHIFT, library, clock, utilization and accounting fixed across trials.
   Viable 32-word latches above six trigger 16-word latches. Unsupported or
   untimeable latches at either depth trigger **16-word DFFs**, even if area passes.
   Require measured full-block area/timing; the 3.2-equivalent DFF storage estimate
   alone is insufficient. Reduced depth stays provisional until all required
   programs fit. Apply the proposal's failure branches, including beacon evaluation.
4. **Weeks 2-4:** consume the settled contracts and assembled images; build tests,
   independent decoders and proof harnesses alongside the lead's blocks. Check
   program size, total decode and UART traces. Establish reproducible CI commands.
5. **Week 5:** harden one functional channel and produce a complete area ledger:
   **C <= 8, H <= 4, 2C + H <= 20**, with four equivalents reserved: **8+8+4+4**.
   Use the larger fixed-utilization estimate or hardening footprint. Count every
   block once, including metadata, FIFO/flush, lifecycle, CRC and host responses;
   unfinished blocks need justified nonzero allowances. Mark measured/provisional
   amounts. A failed limit starts beacon evaluation now; an incomplete ledger is
   unresolved. Timing must also pass. Repeat at each functional milestone.

## Verification responsibilities

| Property | Agent's evidence obligation |
|---|---|
| P1 | Compose channel-local determinism, host isolation and private-bank invariants; check mapped dependency cones and independent update service during other-channel DRAIN/ERROR |
| P2 | Prove held driver data/enables in RECONFIG/READY/ERROR and unchanged drivers on release |
| P3 | Prove safe capture or ERROR by system edge T, independent of retirements/enables; cover T=1 and boundary winning at expiry |
| P4 | Prove sticky ERROR until the specified reset |
| P5 | Prove writes reach only the addressed channel's inactive, unlocked bank |
| P6 | Prove atomic complete-image selection and correct pointer/valid exposure before/after activation failure |
| P7 | Prove ownership/open-drain rules under arbitrary image bits, reserved fields and invalid addressing |
| P8 | Prove complete CRC-accepted frozen-transfer admission and selected-tag agreement, linking CRC updates to accepted writes |
| P9 | Prove persistent SAFE, primitive quiescence and activation priority over competing old-program effects |
| P10 | Prove FIFO preservation/order and explicit successful-activation flush ordering, including real-SPI RETRY_FLUSH/retry behaviour |

Maintain all eleven directed safe-flag cases and the FIFO regressions in the
verification plan. Include stopped execution through T system clocks, unsafe I2C
drain needing queued bytes, reset/failure races and independent concurrent updates.
Decoders consume pin data, enables and resolved levels without calling sequencer
execution routines. Check UART framing/resynchronization after permitted swap-window
loss, mode-0 full-duplex SPI, and I2C START/STOP, ACK/NACK, repeated START/stretching.
Sweep commit offsets and deadlines; randomize payloads, dividers, host timing and
faults. Retain seeds and minimized failures. Demonstrate a decoder-detected failure
with the guard bypassed only in a harness, plus the corresponding guarded trace.

## Dependencies from the lead and acceptance evidence

- Before benchmark execution: synthesizable storage/control/SHIFT variants and a
  fixed benchmark definition. Before program-fit acceptance: assembled required
  protocol images and word counts at the selected depth.
- Before interface-dependent tests: instruction/image layout, CRC convention,
  FIFO depths, primitive controls, reset/CDC contracts, host framing/results and
  observable event/trace interfaces. These remain deferred design decisions;
  this handoff assigns no numeric encoding or new behaviour.
- For formal results: explicit environment assumptions, actual implementation
  boundaries and memory-refinement evidence. Track each P1-P10 result as proven,
  bounded-to-N, failing or not run; record engines, assumptions and nonvacuity covers.
- For physical acceptance: mapped/routed area and timing reports, latch/reset and
  registered pad-path checks, and required template physical checks. Cycle assertions
  alone do not establish physical glitch freedom or full-chip 24-tile closure.
- For reproducibility: pin sources/tools/PDK, retain invocation scripts, logs,
  constraints, image sizes, waveforms and decoder results; CI reruns meaningful
  checks and preserves reports. Separate transfer, CRC, boundary wait, promotion,
  initialization/release and first replacement-service latency.
- At week 16: supply clean-rerun evidence and limitations for the lead's short
  demonstration-led submission. Check released Markdown for UTF-8 without BOMs.
  If the beacon fallback is selected, remeasure/reverify it and narrow P1 explicitly.

Exact interfaces and tool/PDK pinning remain outstanding dependencies.
No implementation, flow execution, proof or measured result is claimed here.
