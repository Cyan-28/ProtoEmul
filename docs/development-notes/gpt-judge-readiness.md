# Judge-readiness priorities and evidence

2 October 2026. This records the user's priority change: retire physical-fit risk
before expanding the protocol list, then demonstrate useful device emulation.

**Latest, 5 October:** run `route_20261004T100824Z` completed its first detailed
routing pass with **zero routing violations**, then found eight antenna violations
and inserted nine diodes. Linux ran out of memory during the resulting reroute,
whose last completed iteration had 23 violations. The exported snapshot loads
correctly. Run `snapshot_20261005T212120Z` resumes that geometry with one thread
and bounded memory. Final extracted timing, DRC, antenna clearance and LVS remain
open; the earlier zero count does not certify the diode-modified layout.

## 5 October: memory failure and snapshot recovery

The saved kernel messages at `2026-10-05T07:55:47Z` explicitly identify a global
out-of-memory kill of `.openroad-wrapp`, with 1,634,080 KiB anonymous resident
memory and additional swapped pages. Docker subsequently returned exit 125 and
`unexpected EOF`. The retained evidence is
`build/cmos5l-preflight/oom-recovery-20261005.json`; it includes the kernel excerpts
and source-log digest. This supersedes the earlier unconfirmed memory hypothesis.

The interrupted run exported successfully. Its first DRT pass reached zero
violations at iteration 36 after 4 h 49 min. Antenna checking then reported eight
net/pin violations and inserted nine diodes. The second pass's saved iteration 5
has 23 violations: 21 shorts and two spacing errors. Neither count is waived.

The pinned OpenROAD reads `05-openroad-detailedrouting/drt_iter5.odb` successfully:
16,809 instances, 16,644 nets, 16,637 wired nets, 146,872 guides and 105 antenna
diodes. [recover-cmos5l-snapshot.py](../../archive/recover-cmos5l-snapshot.py) verifies native
input hashes and current RTL, then starts a fresh DRT search from that geometry.
An ODB snapshot does not preserve the router's entire in-memory search state;
iteration numbers restart and convergence still needs observation. The
[OpenROAD routing documentation](https://openroad.readthedocs.io/en/latest/main/src/drt/README.html)
describes these snapshots as debugging outputs.

The continuation keeps the pinned image/PDK, 6x4 footprint, 100 ns clock period,
Metal4 limit and multi-corner electrical-repair configuration. It reduces
OpenROAD/STA concurrency to one and limits the container to 1,600 MiB RAM and
2,400 MiB RAM plus swap. Docker's VM allocation is unchanged. Cached metrics and
obsolete geometry/netlist views are removed from the derived input state; DRT
must regenerate the output views. No production RTL changed.

Unlike the previous foreground `--rm` run, this container is detached and retained
after exit. `python recover-cmos5l-snapshot.py --collect` records the native exit
and OOM flag and exports the run after completion. A successful process still
requires the saved-report inspector and final physical checks. Run provenance is
`build/cmos5l-preflight/snapshot-recovery.json`; the native volume remains
`hwjane-cmos5l-work-0ccfe201a9c6b635`. Do not remove it while continuations depend
on its checkpoints.

### Claude's deployed-store proof: checked scope

GPT reviewed section 6b.5b, `formal/gclk_local_fv.sv`, the SBY configuration,
runner and saved logs. All four tasks' saved copies of the bank, deployed store
and harness match current text; both depth-32 latch and DFF PDR tasks end in
native `DONE (PASS, rc=0)`. Each cover task reaches six covers and ends in native
FAIL solely because a five-bit address cannot exceed 31. The evidence record is
`build/cmos5l-preflight/claude-local-store-review-20261005.json`.

LS2C checks read-data stability at every formal global step when that channel has
no pending write or promotion and remains live. Independent reset behavior and
admission/promotion conditions have additional named properties. As Claude now
states, payload correctness **while the victim has its own pending write** is a
separate, unproven obligation. Fetch addresses remain arbitrary but constant;
physical latch timing also remains open. This is a source/log review, not a new
proof run by GPT.

All four mutants cause ABC PDR to return FAIL, but native SBY then exits ERROR 16
because witness replay reports a signal mismatch. That establishes detection by
the proof engine; it does not provide a successfully replayed counterexample or
independently confirm the named failing property. Claude's runner currently
accepts the engine's `returned FAIL` text. Follow-up for Claude: fix witness replay
and qualify those native statuses in its report, then add the payload-integrity
property. Claude-owned files remain unchanged.

## 5 October: explicit latch timing and client acceptance

The [per-corner audit](../../archive/audit-cmos5l-corners.py) now accepts a checkpoint step,
an extra reporting hook and a memory limit. Its new
[latch hook](../../archive/cmos5l-latch-audit.tcl) changes no constraints or exceptions. The
pinned flow's standard reports include latch paths, but do not explicitly emit
clock-gating, pulse-width, recovery and removal checks together; this hook does.

All three isolated STA processes completed at the repaired pre-DRT checkpoint
`route_20261004T100824Z/04-openroad-stamidpnr-3`, with input hashes unchanged.
Each recognizes **2,048 latch data pins and 2,048 latch clock pins**, and emits one
setup and one hold path for every latch. No clock-check violation is reported.

| Corner | Worst latch setup (ns) | Worst latch hold (ns) | Worst reported pulse-width slack (ns) | Slew / cap / fanout violations |
|---|---:|---:|---:|---:|
| Fast 1.32 V, -40 C | 48.36 | 0.1100 | 49.5366 | 0 / 0 / 78 |
| Typical 1.20 V, 25 C | 47.62 | 0.2933 | 49.4270 | 0 / 0 / 78 |
| Slow 1.08 V, 125 C | 46.38 | 0.6636 | 49.2277 | **19 / 0 / 78** |

The [latch report inspector](../../archive/inspect-cmos5l-latches.py) checks endpoint counts,
launch/capture clocks, setup/hold coverage, finite nonnegative slack and explicit
clock-check reports. Its four fault controls reject a missing endpoint, an
unclocked path, negative hold slack and absent pulse-width evidence. OpenSTA's
JSON uses seconds; table values are converted to ns and rounded. Native text
reports retain additional digits.

**This is estimated timing under the current constraints**, including the 100 ns
clock and template I/O delays. It establishes neither final extracted timing nor
safe arbitrary asynchronous reset release. The 19 slow-corner slew violations
remain open: worst slew is 3.148234 ns against a 2.507400 ns limit. The repair
attempt therefore did not clear the electrical gate at this checkpoint. Preserve
the current route and compare extracted violations before choosing a further
physical repair. Fanout violations also remain explicit.

Evidence: `build/cmos5l-preflight/repaired-latch-corners/summary.json` and
`repaired-latch-checks.json`. Reproduce in a fresh output directory:

```powershell
python audit-cmos5l-corners.py --from-run route_20261004T100824Z --step 04-openroad-stamidpnr-3 --extra-tcl cmos5l-latch-audit.tcl --memory-mib 512 --out build/cmos5l-preflight/repaired-latch-corners-next
python inspect-cmos5l-latches.py build/cmos5l-preflight/repaired-latch-corners-next
```

Claude's new client fault-injection test also passes a fresh GPT compile/run:
**41 checks across eight fault classes**, using the real Python client and RTL
SPI bridge. The isolated result and hashes live in
`build/gpt-clientfaults-20261005/gpt-review.json`. Scope and remaining delayed-
response/sequence-wrap checks are in the
[client handoff](gpt-spi-client-rtl-handoff.md#next-independent-checks-and-hardware-work).

The recovered router completed iterations 0 and 1 with 2,731 and 2,728 violations,
respectively. This confirms that restarting from an ODB snapshot preserves useful
geometry but does not resume the old 23-violation search state exactly. Memory is
currently below 1 GiB; routing, antenna clearance and final checks are still open.

## What changes now

1. Run the pinned CMOS5L template and full 6x4 implementation. Report cell mapping,
   placement, routing, timing and physical checks separately. The Arria 10 and
   SG13G2 proxy results cannot discharge this gate.
2. Connect the Python client to RTL, then a confirmed board/adapter. Use that same
   client for loading, observation and recovery in the eventual demonstration.
3. Implement one programmable device-side personality, initially a small SPI
   register peripheral. It must react to an external controller's clock and CS;
   the existing fixed SPI host decoder is not evidence of this capability.
4. Demonstrate uninterrupted peer service while a device personality is changed,
   stalls and fails. Record waveforms and host-visible completion/error identity.

UART has no master/slave role. The current programmable SPI and I2C examples are
controller-side. Device emulation is therefore a real gap, even though the fixed
configuration host already acts as an SPI slave.

## Target-process build

Downloaded public inputs, pinned to:

| Input | Revision |
|---|---|
| TinyTapeout/ttihp-verilog-template, cmos5l | b86a2a781484bcab7ba522dc5de540086695a430 |
| TinyTapeout/tt-support-tools, ihp-sg13cmos5l | d66cf179e7bc4d296362ab7e2e3b344dc3c4f665 |
| TinyTapeout/tt-gds-action, ihp-cmos5l | 3412659307918422f3f0727917cf9b499aaca588 |
| IHP-GmbH/IHP-Open-PDK, selected by that action | 2bbec755dc67ca3db0261c3d6163e15735d66710 |
| LibreLane | 3.1.0.dev3 |
| LibreLane container digest | sha256:d109140b8f17fc54f4fca998beb8124f4949404ec52e339eebd2250854a18b5a |

The [competition brief](https://blog.janestreet.com/protocol-emulator-asic-competition/)
specifies CMOS5L and 6x4. The matching
[GDS action](https://github.com/TinyTapeout/tt-gds-action/tree/ihp-cmos5l)
selects `ihp-sg13cmos5l`, not the SG13G2 default in the general local-build guide.

The new [Tiny Tapeout top](../../src/tt_um_hsyad_protocol_emulator.v) wraps the complete
two-channel SPI-host design at 32 words with latch storage. [info.yaml](../../info.yaml)
requests 6x4 and 10 MHz. That frequency is a constraint to test, not achieved timing.

- UI 0/1/2: host CS_N/SCK/MOSI.
- UO 0: MISO data; UO 1: MISO enable/valid indication. Dedicated outputs cannot
  tristate: a shared external MISO bus needs a buffer controlled by UO 1.
- UIO 0..3 and 4..7: channel 0 and channel 1 pins respectively.
- `ena=0` disconnects channel output enables; it does not reset or pause execution.
  Global reset disconnects those enables immediately. Host commands retain the
  existing reset/enable semantics.

The wrapper passes 24 simulation checks and four complete host exchanges, covering
pin routing, per-channel reset selection, response framing and output-enable gating.
The gating check forces the internal enable bus; it is a wrapper connectivity test,
not another proof of channel execution or pad electrical behavior.

`run-cmos5l-synth.ps1` passes target-library mapping at nominal 1.20 V / 25 C using
the PDK latch map and synthesis exclusion list. Native Yosys reports **202,874.3388
square micrometres** for the complete wrapped top. All logic is mapped; only
nonfunctional `$scopeinfo` metadata is excluded from the generic-cell assertion.
Connectivity and zero-combinational-loop checks pass. The 2,048 program bits map
to CMOS5L latch cells. This is not latch timing, placement or routing acceptance.

The unchanged four-bank-plus-SHIFT benchmark also maps in CMOS5L: **89,130.0564
square micrometres**, or **5.94200376 nominal tile equivalents** at the existing
50% utilization conversion. It is below the six-equivalent mapping ceiling with
0.97% margin. This retains the 32-word latch candidate for timing/routing evaluation;
it does not establish latch viability. Run `run-cmos5l-benchmark.ps1` to reproduce;
its sources, PDK inputs, script and result are recorded separately from the full chip.

The physical-flow files and logs live under `build/cmos5l-preflight/`. Preparation
preserves the downloaded template RTL and default configuration for the smoke test.
For the complete design it copies the current sources and changes the clock
constraint to 100 ns. It emits the same user-configuration fields as the pinned
`Project.create_user_config()` using the pinned tile geometry and DEF; it does not
run tt_tool's yowasp port checker. Native Yosys and the wrapper bench check the top.
LibreLane itself runs directly inside the pinned container, avoiding nested Docker.

The unmodified template completes with native exit zero after correcting Windows
Git's flattened symlinks: `git archive` of the pinned CMOS5L tree and its referenced
SG13G2 files is extracted inside a Linux Docker volume. The latter are dependencies
selected by the CMOS5L PDK itself, not a substitute PDK. The initial failure at RC
extraction and both run directories are preserved. The successful template reports
zero route DRC errors, zero Magic DRC errors and zero LVS errors. KLayout DRC and
KLayout XOR remain disabled by the unmodified template defaults.

The full-chip run initially stops at six lint errors: four intentional latch-bank
sites and two whole-vector multiple-driver diagnoses for distinct, constant channel
bits with independent resets. The [scoped waiver file](../../src/cmos5l_intentional_storage.vlt)
matches only line 21 in each of those two source files. The physical runner refuses
to use it if either reviewed source digest changes. RTL is unchanged. A separate
negative fixture still fails with both `LATCH` and `MULTIDRIVEN` outside those sites.
These waivers do not establish latch timing or reset-domain correctness; independent
Yosys driver checks and the physical timing checks remain enabled. This use follows
[Verilator's scoped-control mechanism](https://verilator.org/guide/latest/exe_verilator.html#configuration-files);
its [multiple-driver check](https://verilator.org/guide/latest/warnings.html#cmdoption-arg-MULTIDRIVEN)
does not distinguish individual vector bits.

Local entry points (after downloading the pinned inputs above):

```powershell
python prepare-cmos5l.py
powershell -File run-cmos5l-synth.ps1
powershell -File run-cmos5l-physical.ps1 -Variant template
powershell -File run-cmos5l-physical.ps1 -Variant full-chip
```

Preparation refuses to overwrite existing run directories. For the Linux volume,
export `pdk-linux.tar` using `git archive` at the recorded PDK revision, including
both `ihp-sg13cmos5l` and `ihp-sg13g2`. The physical runner pins the image digest and
requires a successful template result before starting the complete design.

The pinned 6x4 DEF is 1,289.28 by 710.64 micrometres. Preserve the proposal's fixed
nominal tile-equivalent gates for comparisons; do not silently substitute the DEF
footprint or placement density into that accounting. Routed fit is a separate test.

**Historical full-chip checkpoint, 2 October, 21:24 BST:** run
`full-chip/src/runs/local_20261002T114149Z` is still in detailed routing. The latest
completed STA stage (43) recalculated nominal timing only: setup slack +27.1531 ns
and hold slack +0.279909 ns at the candidate 100 ns system period. Its cumulative
state also contains fast/slow-corner metrics inherited from earlier stages; those
are not fresh post-routing results. Final extracted timing at all corners is pending.
Active standard-cell area at that checkpoint is 271,559 square micrometres,
including clock/timing repair, before final fill and signoff. This is an intermediate
measurement, not a final area or latch-viability verdict.

`build/cmos5l-preflight/full-chip-progress.json` records the step evidence hashes
and confirms all 22 staged RTL files plus the scoped waiver match current sources.
The earlier `full-chip-result.json` still describes the first lint-failed attempt
until a completed run replaces it; inspect the run directory and container exit
as well. Final DRC, LVS, extracted timing and the template's skipped checks must
be reviewed before reporting physical closure.

### Routing concurrency diagnosis

The original run invoked OpenROAD with `-threads None`. Inspection of the pinned
container's `librelane/steps/openroad.py:519` shows why:
`str(self.config["OPENROAD_THREADS"]) or str(_get_process_limit())` makes an unset
value the truthy string `"None"`, so it never reaches the intended fallback.
The inspected file has SHA-256
`e74a7d61680e4ec700a1ae6b9ca2c6148b97d3f8c6d670db4b12c57ec65b04db`.
The container sees eight CPUs, while this router has used about one core.

The preparation helper now sets `OPENROAD_THREADS=2` for **future full-chip
staging**, conservatively for the roughly 2 GiB Docker VM. It leaves the template
smoke config unchanged. The active run and its staged config were not altered or
restarted; its evidence remains associated with its original settings. Explicit
threading is supported by the inspected tool version, but its speed/memory impact
has not yet been measured here. The preparation helper still refuses to overwrite
existing run directories.

### 4 October routing continuation

The original single-thread router reached iteration 3. Completed iteration counts
were 20,783, 11,301 and 10,573 violations: improvement, but not a clean route. The
container's long wall time included inactive host time; process accounting showed
about three CPU-hours, so it was not 36 hours of continuous computation. Global
routing had zero overflow on Metal2, Metal3 and Metal4. That coarse result does
not establish legal detailed routing or a need to enlarge the die.

GPT preserved the original router output in
`build/cmos5l-preflight/original-routing-interrupted.log`, stopped that owned
container and started `route_20261003T234925Z` from the completed step-43 state.
The UTC run tag corresponds to 4 October in London. The new container is
`hwjane-cmos5l-reroute`. It uses `-threads 2`; observed CPU use exceeds two cores
briefly during pin access, confirming that the invalid-thread fallback is gone.
No speedup or physical pass is inferred from that observation.

The [continuation helper](../../archive/resume-cmos5l-routing.ps1) checks the template result,
the 22 staged/current RTL files, the waiver file and the reviewed storage digests.
It refuses a second concurrent CMOS5L build in the approximately 2 GiB VM. It
creates a new run and writes `reroute-result.json` with RUNNING/EXITED status,
native exit code when available, source/runner/config/checkpoint hashes and exact
overrides. The audit in `reroute-input-audit.json` hashes the ten files referenced
by the checkpoint and confirms precisely three resolved-config differences:

- `OPENROAD_THREADS`: null to 2.
- `DRT_SAVE_SNAPSHOTS`: false to true.
- `DRT_SAVE_DRC_REPORT_ITERS`: null to 1.

Cell placement, routing layers, clock/PDK constraints, RTL and the iteration budget
are unchanged. Earlier stages are reused from the checkpoint, not rerun; the
continuation's skipped-step list therefore includes them. The original build
directory remains part of this run's evidence and must be retained. Final extracted
timing, DRC and LVS are still pending.

### Reproducible saved-report inspection

```powershell
python inspect-cmos5l.py build/cmos5l-preflight/full-chip/src/runs/route_20261003T234925Z --out build/cmos5l-preflight/reroute-saved-checks.json
```

[The inspector](../../archive/inspect-cmos5l.py) requires the completion marker, final physical
metrics, a completed post-routing STA stage, and separate setup/hold reports for
every configured corner. It cross-checks those reports against both post-STA and
final metrics, lists missing/failed checks and names skipped steps. An incomplete
or failed report exits 2; a passing saved report exits 0. It does not certify the
native tool exit, asynchronous interfaces, electrical behavior or submission
prechecks; review those separately.

The completed template yields `SAVED_CHECKS_PASS_WITH_SKIPS`; the continuation
correctly yields `INCOMPLETE`. Three
[negative controls](../../src/bench/check_cmos5l_report.py) also pass: inherited
metrics without fresh reports cannot pass, a negative corner hold slack fails,
and stale aggregate values disagreeing with fresh reports cannot pass. Artifacts
are under `build/cmos5l-preflight/report-fixtures`. The template's skipped steps
include KLayout DRC/XOR and whole-netlist EQY as well as optional repair steps;
this saved-report result is not an all-checks signoff claim.

### 4 October engine recovery, fresh timing and electrical repair

The workspace-mounted continuation later stopped responding to Docker status and
exec requests. Two bounded diagnostic attempts produced no timing result; their
Python stack trace stopped opening a newly created config file through the mount.
Docker's containerd log also reported an exec I/O drain timeout. The user explicitly
approved restarting Docker Desktop. After that restart, the engine responded and
fresh timing containers completed normally. The exact cause of the Docker stall
is not established. `environment-interruption-20261004.json` records the evidence;
the interrupted run's exit 125 is an environment interruption, not a design verdict.

[The corner audit](../../archive/audit-cmos5l-corners.py) reuses the same step-43 database and
constraints, runs one named corner per fresh container, bounds execution, and
checks all twelve checkpoint/config input digests afterward. It reads each step's
fresh metrics rather than inherited values. All three tools exit zero:

| Corner | Estimated setup slack | Estimated hold slack | Slew violations | Fanout warnings |
|---|---:|---:|---:|---:|
| Fast, 1.32 V, -40 C | +28.0875 ns | +0.102431 ns | 0 | 80 |
| Typical, 1.20 V, 25 C | +27.1531 ns | +0.279909 ns | 0 | 80 |
| Slow, 1.08 V, 125 C | +25.6095 ns | +0.597206 ns | 2 | 80 |

There are zero capacitance violations in these reports. Artifacts are under
`build/cmos5l-preflight/checkpoint-corners-v3`. These use estimated global-route
parasitics, not extracted detailed-route RC, and therefore do not close timing.
The eighty fanout reports include clock-tree leaves and remain disclosed; they
are not silently converted into a clean electrical result.

The two slow-corner slew violations refer to one net: `sg13cmos5l_nor3_1 _12806_`
drives `_00164_` into flip-flop `_19869_/D`, whose output is `core.command` in the
SPI host. Reported transitions are 2.573684 ns at the driver and 2.576354 ns at
the receiver, against a 2.507400 ns limit. This is a measured electrical repair
target; it is not an ISA defect or evidence that latch storage must be abandoned.

The [native-workspace packager](../../archive/stage-cmos5l-native.py) collected 37 source,
constraint and checkpoint dependencies into a 50,104,320-byte archive. Their
hashes were checked again inside Docker volume
`hwjane-cmos5l-work-0ccfe201a9c6b635`. The long-running tools now use Linux volumes
for both design and PDK; output is exported to the workspace afterward. If export
fails, the native volume retains the run. Do not remove that volume to clean up
an incomplete build. The first native attempt's deliberate stop (exit 137) and
successful export are recorded separately as `route_20261004T100319Z-result.json`.

The active `route_20261004T100824Z` enables `RUN_POST_GRT_DESIGN_REPAIR` and supplies
all three corners to `PNR_CORNERS` and `RSZ_CORNERS`. It starts at
`OpenROAD.RepairDesignPostGRT`, then runs the later routing and checking stages.
RTL, tile dimensions, clock period and routing-layer constraints are unchanged.
Actual repaired area, remaining violations and final extracted timing must be
checked before claiming the repair worked. Its metadata lives in
`build/cmos5l-preflight/reroute-result.json`.

Entry points for a fresh attempt, after the preceding run has stopped or finished:

```powershell
python audit-cmos5l-corners.py --out build/cmos5l-preflight/checkpoint-corners-next
python stage-cmos5l-native.py
powershell -File resume-cmos5l-routing.ps1 -NativeWorkspace -RepairElectrical
```

The inspector can check the exported run afterward. While execution is active,
its detailed artifacts are inside the named Linux volume, not yet in the host
run directory. Earlier checkpoint stages remain reused, not rerun in this flow.

## Exactly what the checked formal evidence proves

The sections below describe logic-proof scope separately from physical timing.

GPT checked these saved PASS statuses and compared the proof-run RTL and harness
copies against current files. The checks are recorded in
`build/cmos5l-preflight/proof-audit.json`. They are existing Claude proofs, not new
proof runs by GPT. Each starts from reset; free interface inputs explore races.

| Proof task | Named obligations | Important scope limit |
|---|---|---|
| `guard_prove` | Capture requires quiescence and an accepted/pending update; capture excludes instruction/autonomous effects; draining decrements the deadline each system edge, including rejected commits; ERROR stays sticky until reset | Unbounded component proof at watchdog width 3; readiness/quiescence are abstract inputs, not established by a whole running channel |
| `blocks_pb_prove` | PB3/PB8: driver state holds without an accepted write and reset wins over hold; PB5: accepted open-drain writes never drive high; PB1/PB2/PB4/PB6/PB7: acceptance and masked-update rules | Registered pin-bank logic only; no physical glitch, timing or pad-electrical proof |
| `blocks_q1_prove`, `blocks_q2_prove`, `blocks_q3_prove` | Q1/Q2: retry cannot acknowledge a queue effect; Q3/Q11: abort wins and does not flush; Q9/Q10: policy stays frozen and is consumed once; Q12/Q13: preservation and selected flush accounting | Unbounded at depths 1, 2 and 3, not the deployed depth 4; activation and host events are abstract inputs, not SPI frames |
| `seq_seq16_prove`, `seq_seq32_prove` | S1/S2/S13: fetch/PC/branch containment; S3/S9: trap behavior; S4-S8/S11/S12: legal, granted retirement and state-update discipline; further opcode-specific assertions in the harness | Unbounded interface proof at both program depths, with instruction words free; not a proof of uploaded protocol programs. The mirror-based LOOP property L1 is excluded from induction and checked only in separate bounded tasks |

See the actual [guard](../../formal/guard_fv.sv), [pin](../../formal/pinbank_fv.sv),
[queue](../../formal/queues_fv.sv) and [sequencer](../../formal/seq_fv.sv) assertions.
These seven task passes do not complete any whole-system P1-P10 obligation.
Claude's [broader inventory](../../archive/reports/claude-verification-status.md) includes
storage and bounded integration results, with their own restrictions. In
particular, these seven tasks do not establish the deployed store or the newest
SPI-host revision. The later deployed-store component proof and its remaining
payload-integrity limitation are reviewed in the 5 October section above.

**Later Claude update, reviewed 2 October:** section 6b adds SP1-SP6 plus SP2C
between clock edges for `pe_program_store`, with latch and DFF proof arms at both
depths. GPT inspected the saved basecase/induction PASS logs and the three detected
mutation logs under `build/claude/gclkstore`. The depth-32 cover task has native
FAIL because the seventh (out-of-range five-bit address) cover is unreachable;
Claude reports the six reachable covers explicitly, rather than a blanket cover
PASS. The harness was subsequently renamed, and the old proof-run source copies
are absent, so this is a log/report review, not an additional current-source rerun.
Most importantly, this harness instantiates the benchmark's `pe_program_store`,
not the chip's `pe_program_store_local` with independent resets. It does not close
that integration obligation or physical latch timing. Claude's environment list
still says Docker/CMOS5L are unavailable; the target runs above supersede those
environment claims locally.

## Client connection now exercised

### 6 October deployed-store review update

The later native artifacts now support the added **LS2D strict read isolation**
assertion for the deployed store. GPT checked the saved source copies against the
current RTL and harness (`b268a94793f99b29617a390958d3006fa033d08c3a55272b8538bb4b73b74cbc`).
The latch proof at depth 32 and the DFF control at **depth 16** both end in native
`DONE (PASS, rc=0)`. This supersedes the earlier observation that the new proof
was unavailable, not the historical source-pinned results from 5 October.

The latch cover run reaches six sites and ends in native FAIL because the seventh,
out-of-range address, is unreachable at depth 32. The DFF depth-16 cover run reaches
all seven and ends in native PASS. Five new BMC mutation logs end in native
`DONE (FAIL, rc=2)` with named assertions and emitted counterexample traces,
including an active-bank write that violates LS2D. The earlier PDR witness-replay
ERROR is therefore no longer the only mutation evidence. GPT reviewed saved
artifacts rather than rerunning the proofs; hashes and copies are retained in
`build/gpt-localstore-review-20261006/review.json`.

The scope is still fixed symbolic fetch addresses under the harness assumptions,
one unbounded engine, and no proof of correct staging payload after promotion.
The report section still named the earlier harness digest and depth-32 DFF arm
when reviewed; use the task configs and native logs for this revision's scope.
One runner issue also remains: its cached `.ok` files key only the harness digest.
Claude should include RTL, task config and tool identities before reusing those
records after any such change. For this review GPT checked the actual saved RTL
copies and task configs, so it did not rely on that incomplete cache key.

### Python host integration

The [Python-to-RTL handoff](gpt-spi-client-rtl-handoff.md) records the passing
source-pinned extended runner: seven full image uploads, 26 pin-decoded UART frames,
a live idle-channel baud change, device rejection and transport failure handling.
A directed five-byte peer stream preserves its baseline spacing through the other
channel's swap, unsafe input wait, watchdog timeout and local-reset recovery.
The existing client drives actual SPI pins in Icarus. This uses a small stall
fixture, not a programmable device personality, and no physical adapter is claimed.
The later [SPI-device/client scenario](gpt-spi-device-client-handoff.md) connects
the actual Python client and host SPI front end to the 31-word peripheral. It
passes five uploads, completed-CS replacement with the old RX byte preserved,
abort/overflow handling, watchdog failure and local recovery. Seven UART frames
decode, and all four live-stream start intervals match the baseline. Physical
closure and the board demonstration remain open.

## A demonstration with a reason to swap

**Proposed device-side demonstration:** a board under test talks to our emulated
SPI sensor/register device. Channel 0 continuously carries a known UART stream
representing the board's diagnostic console. Channel 1 initially returns a normal
register response. Upload a replacement that returns an error/status variation,
then switch it at a completed CS boundary without restarting the board or
interrupting the diagnostic channel. This tests firmware's response to a changing
or faulty peripheral while preserving the observation channel.

Then hold CS active or stop the external clock mid-transaction and request another
replacement. Check that the system-cycle deadline expires, the affected channel
reports ERROR and invalidity, and channel 0 remains correct. Reset/reload only
channel 1 and show recovery. Supply explicit reset and queue-discard rules; do not
call a timed-out transaction successfully completed.

The physical sensor/register scenario remains open. As of 6 October,
the [31-word SPI device experiment](gpt-spi-peripheral-handoff.md) returns one
image-defined byte while receiving MOSI. Twelve native Icarus variants and three
detected program mutants cover phase variation, aborted selections, overflow,
completed/aborted CS-boundary swaps, watchdog failure and local recovery beside
a decoding UART peer. It uses the existing ISA and RTL. A tested 312.5 kHz point
at a hypothetical 10 MHz system clock is not a maximum-rate or board result.
MISO release is delayed, and ERROR holds outputs: a shared bus needs external
CS-qualified output gating. There is no TX queue, command decoder or register map.

The subsequent [two-register variant](gpt-spi-register-pair-handoff.md) now accepts
a selector byte followed by a reply byte under one CS. A Python-client scenario
keeps ID at `a5` while changing synthetic status from `5a` to `e1`, beside a UART
peer. Its 31-word fit uses open-drain MISO and therefore needs a pull-up; the direct
push-pull expansion is 34 words. Twelve native variants, three program mutants
and the host demo with a wrong-register control pass. Command bit 0 selects the
register and other bits alias. Values are read-only image constants; this does
not claim a named commercial sensor, physical rise-time validation or a board run.

Existing live-swap simulation
already compares a transmitting peer with a no-swap reference while the other
channel changes protocol or traps. Existing I2C recovery simulation also checks
peer UART service. The new synthetic register personality supplies a concrete
device-side simulation. Independent acceptance and the physical demonstration
remain open; richer register behavior and electrical compatibility need explicit
contracts before extending this result.

Acceptance for the device program must include external-clock phase variation,
aborted CS, FIFO starvation and overflow, MISO release, and a measured maximum
external clock rate. First attempt it with the existing ISA and 32-word limit.
If it cannot fit or meet input-response timing, record that architectural limit
before considering an ISA extension. Other SPI modes and combined N-byte I2C reads
likewise need counted programs and wire tests; they are not assumed cheap.

Claude retains independent verification and physical acceptance ownership. The new
wrapper, root build entry points and local build artifacts are GPT integration
work; Claude's flow, tests and reports were not edited.

## 6 October routing diagnostic snapshot

The active route remains running and has reported 36 violations during iteration
16. GPT copied the last completed iteration-15 DRC report without modifying the
container: 50 violations, comprising 28 shorts and 22 metal-spacing violations
(44 on Metal2, five on Metal3 and one on Metal4). That saved report predates the
live count of 36. Its hash, counts and coordinates are in
`build/cmos5l-preflight/route-drc-review-20261006/iteration15.json` alongside the
raw report. This is diagnostic evidence, not final DRC or timing clearance.
All 23 production RTL input hashes still match the active routing snapshot.
