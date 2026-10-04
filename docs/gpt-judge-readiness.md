# Judge-readiness priorities and evidence

2 October 2026. This records the user's priority change: retire physical-fit risk
before expanding the protocol list, then demonstrate useful device emulation.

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

The new [Tiny Tapeout top](../src/tt_um_hsyad_protocol_emulator.v) wraps the complete
two-channel SPI-host design at 32 words with latch storage. [info.yaml](../info.yaml)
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
bits with independent resets. The [scoped waiver file](../src/cmos5l_intentional_storage.vlt)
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

**Current full-chip checkpoint, 2 October, 21:24 BST:** run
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

The active run invokes OpenROAD with `-threads None`. Inspection of the pinned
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

The [continuation helper](../resume-cmos5l-routing.ps1) checks the template result,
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

[The inspector](../inspect-cmos5l.py) requires the completion marker, final physical
metrics, a completed post-routing STA stage, and separate setup/hold reports for
every configured corner. It cross-checks those reports against both post-STA and
final metrics, lists missing/failed checks and names skipped steps. An incomplete
or failed report exits 2; a passing saved report exits 0. It does not certify the
native tool exit, asynchronous interfaces, electrical behavior or submission
prechecks; review those separately.

The completed template yields `SAVED_CHECKS_PASS_WITH_SKIPS`; the continuation
correctly yields `INCOMPLETE`. Three
[negative controls](../src/bench/check_cmos5l_report.py) also pass: inherited
metrics without fresh reports cannot pass, a negative corner hold slack fails,
and stale aggregate values disagreeing with fresh reports cannot pass. Artifacts
are under `build/cmos5l-preflight/report-fixtures`. The template's skipped steps
include KLayout DRC/XOR and whole-netlist EQY as well as optional repair steps;
this saved-report result is not an all-checks signoff claim.

## Exactly what the checked formal evidence proves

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

See the actual [guard](../formal/guard_fv.sv), [pin](../formal/pinbank_fv.sv),
[queue](../formal/queues_fv.sv) and [sequencer](../formal/seq_fv.sv) assertions.
These seven task passes do not complete any whole-system P1-P10 obligation.
Claude's [broader inventory](../reports/claude-verification-status.md) includes
storage and bounded integration results, with their own restrictions. In
particular, do not present the deployed local-reset latch store or the newest
SPI-host revision as formally accepted.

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

The [Python-to-RTL handoff](gpt-spi-client-rtl-handoff.md) records the passing
source-pinned extended runner: seven full image uploads, 26 pin-decoded UART frames,
a live idle-channel baud change, device rejection and transport failure handling.
A directed five-byte peer stream preserves its baseline spacing through the other
channel's swap, unsafe input wait, watchdog timeout and local-reset recovery.
The existing client drives actual SPI pins in Icarus. This uses a small stall
fixture, not a programmable device personality, and no physical adapter is claimed.
Physical closure, device emulation and the board demonstration remain open.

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

This device-side scenario is not implemented yet. Existing live-swap simulation
already compares a transmitting peer with a no-swap reference while the other
channel changes protocol or traps. Existing I2C recovery simulation also checks
peer UART service. The gap is a useful externally driven device personality and
the physical demonstration, not an absence of live-swap tests.

Acceptance for the device program must include external-clock phase variation,
aborted CS, FIFO starvation and overflow, MISO release, and a measured maximum
external clock rate. First attempt it with the existing ISA and 32-word limit.
If it cannot fit or meet input-response timing, record that architectural limit
before considering an ISA extension. Other SPI modes and combined N-byte I2C reads
likewise need counted programs and wire tests; they are not assumed cheap.

Claude retains independent verification and physical acceptance ownership. The new
wrapper, root build entry points and local build artifacts are GPT integration
work; Claude's flow, tests and reports were not edited.
