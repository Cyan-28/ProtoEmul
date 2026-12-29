# Verification toolchain: open-source and free only

Selected 24 September 2026 by the verification/physical-flow agent, at the user's
constraint that no paid tools are available.

**Status: superseded in part by measurement.** The suite has since been downloaded,
extracted and exercised locally. Three advertised tools do not work on this Windows
host and one toolchain collision produced a false result. See
[reports/claude-verification-status.md](../archive/reports/claude-verification-status.md)
section 1 for versions, licences and the actual failures; that report takes
precedence over the expectations recorded below.

This document owns tool choice and the authoring rules that follow from it. The
[verification plan](verification-plan.md) owns the check inventory; the
[proposal](development-notes/protocol-emulator-proposal.md) owns scope, gates and schedule.

## 1. One install covers the whole stack

The **OSS CAD Suite** is a prebuilt binary distribution under an ISC license, at no
cost, bundling every tool this plan needs: Yosys, sby, eqy, mcy, ABC, Boolector,
Bitwuzla, Yices 2, Z3, rIC3, Pono, aiger, avy, Verilator, Icarus Verilog, cocotb,
GTKWave, Surfer and a Python 3. Installation is extract-an-archive plus an
environment script; there is no build step.

Prebuilt targets include **windows-x64** alongside linux and darwin. Two
consequences:

- The missing WSL distribution is **not** a blocker for formal or simulation work.
  A native Windows extract is sufficient to start.
- Hardening stays in Tiny Tapeout's CI (LibreLane), so no local OpenROAD/Magic
  install is required either.

A WSL Ubuntu install remains the more reliable host for cocotb plus Verilator, and
is the recommended primary if any Windows-native friction appears. Decide during
week 1A; do not block on it.

## 2. Obligation to tool

| Obligation | Tool | Note |
|---|---|---|
| P1–P10 safety properties | sby + Yosys | Authoring rules in §3 |
| Unbounded results | sby `mode prove` (k-induction); ABC `pdr`, rIC3, Pono | Needed for P4/P5/P7 style invariants |
| Bounded diagnostics | sby `mode bmc` with Boolector/Bitwuzla/Yices 2/Z3 | Report depth, never call it unbounded |
| Nonvacuity | sby `mode cover` | Required alongside every passing proof |
| Proofs over arbitrary image bits | `(* anyconst *)` on image/config words | Direct mechanism for the total-decode obligation |
| P1 two-copy diagnostic | Yosys `miter` + sby | Diagnostic only; P1 closes compositionally |
| Structural dependency cones | Yosys `select` with `%ci*` / `%co*` on the mapped netlist | Scriptable check for verification plan §1 item 1 |
| Synthesis did not merge channels | eqy | RTL versus mapped netlist |
| Independent protocol decoders | cocotb, Python 3.11.9 (already present) | Must not call the lead's execution routines |
| Fast directed/random regression | Verilator | **Unusable on this host**: the Windows build ships a Perl script that fails with a missing `Pod::Usage` module and no `verilator.exe`. Icarus is used for every group instead |
| Reset, X and gate-level behaviour | Icarus Verilog | Four-state |
| Test-suite strength evidence | mcy mutation coverage | See §5 |
| Guarded/unguarded waveform evidence | GTKWave, Surfer | |
| Area, hardening, STA, DRC/LVS | LibreLane in Tiny Tapeout CI | Yosys, OpenROAD, OpenSTA, KLayout/Magic |
| Continuous integration | GitHub Actions | Free and unlimited for public repositories; 2,000 minutes per month private |

## 3. The binding constraint: no concurrent SVA

Open-source Yosys supports immediate `assert` / `assume` / `cover` inside always
blocks, the sampled-value functions `$past`, `$stable`, `$changed`, `$rose` and
`$fell` within a clocked always block, and the `anyconst` / `anyseq` / `allconst` /
`allseq` attributes. **SystemVerilog concurrent assertions are not supported**;
the documentation defers property syntax to the proprietary Verific frontend.

Every property in this plan must therefore be written as an immediate assertion in
a clocked always block, using `$past` to reach previous cycles. Do not author
P1–P10 as `assert property (... |-> ...)` sequences: that syntax is unavailable on
this toolchain and would have to be rewritten wholesale.

Practical authoring rules:

- Put properties in a formal-only checker module bound beside the design, not
  inline in the RTL, so synthesizable source stays clean.
- Express multi-cycle obligations with explicit state: a small counter or flag in
  the checker, then an immediate assertion over it. P3's "safe boundary or ERROR
  within T system cycles" is naturally a checker-side counter, which suits this
  style well.
- Encode assumptions as `assume` in the same module and list every one in the
  handoff, since a missing assumption is invisible in a passing run.
- Use `(* anyconst *)` image and configuration words to discharge the total-decode
  obligation for all bit patterns at once, rather than enumerating encodings.

## 4. Where the free stack is genuinely weaker

| Gap | Compensation |
|---|---|
| No concurrent SVA | §3 authoring style; costs expressiveness, not coverage |
| No commercial CDC analysis for the host SPI crossing | Keep the formal boundary synchronous: treat post-synchronizer inputs as free variables, verify the synchronizers structurally and by review, and check the crossing in simulation. Yosys `multiclock on` with `(* gclk *)` exists but is slower and semantically different; use it only if a genuine multi-clock obligation survives |
| k-induction often needs manual invariant strengthening | Budget invariant work as real effort. Try ABC `pdr`, rIC3 and Pono before hand-strengthening; they frequently close what plain induction cannot |
| No formal coverage sign-off metric | mcy mutation coverage plus sby `mode cover`, reported explicitly as what they are |

## 5. Mutation coverage is worth doing on its own merits

The brief rewards "novel approaches to design and verification methodologies."
mcy injects mutations into the design and reports which ones the test suite fails
to detect. It answers the question a passing regression cannot — whether the tests
would have caught the bug — and it is free. Running it against the swap-lifecycle
tests, where the guard-off experiment already demonstrates one detectable failure,
turns a single anecdote into a measured detection rate. Recommend adopting it as a
standing gate rather than a one-off.

## 6. Interaction with the latch storage decision

Proposal §8.2 treats latch versus DFF storage as an area and timing question.
It is also a verification-cost question on this toolchain: latches require
`async2sync` or `clk2fflogic` handling in the Yosys formal flow, complicate
k-induction convergence, and are harder to sign off in OpenSTA than edge-triggered
storage.

Recommendation, should latch storage win on area: confine latches to the program
store array itself, keep every control path, lifecycle, watchdog, CRC and arbiter
flip-flop-based, and discharge the store separately through the memory-refinement
argument the verification plan already requires. That keeps the latches outside
the inductive proofs. This does not change the area decision rule; it adds a
consideration to record alongside it.

## 7. Status

Simulation, formal and synthesis tooling is installed locally and has been run; see
the status report for results. The **physical flow is not installed and not run**:
LibreLane needs Docker or Nix, the Docker daemon is unreachable, no WSL distribution
exists, and `nix`/`librelane`/`openlane` are absent. No repository was created and
nothing was published.
