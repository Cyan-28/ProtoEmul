# Agent workstream: verification, physical flow and evidence

Assigned 16 September 2026. This handoff allocates the accepted plan; it does not
change the architecture. This turn is planning only.

The [work split](work-split.md) records both assignments. The
[proposal](../protocol-emulator-proposal.md) owns scope, schedule and gates;
the [architecture](architecture.md) owns behaviour. The
[verification plan](verification-plan.md) remains the detailed check inventory.
The [verification toolchain](verification-toolchain.md) records the open-source-only
tool selection, the no-concurrent-SVA authoring constraint and the latch/formal
interaction.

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
