# Acceptance report: private program storage and SHIFT benchmark

24 September 2026, verification/physical-flow agent. Covers item 1 of the
[benchmark handoff](../../docs/development-notes/gpt-benchmark-handoff.md) next-handoff list.
Items 2 to 4 (template smoke test, synthesis, area and timing) are **not started**:
they need LibreLane or the OSS CAD Suite, neither of which is installed.

No area, latch-inference, timing or program-fit result exists. The
six-equivalent gate in proposal section 8.2 is unapplied.

## 1. Integrity and reproduction

All 11 delivered files match their manifests. `docs/benchmark-sources.sha256` and
`docs/guard-sources.sha256` verify `OK` for every entry once CRLF endings are
stripped; the manifests themselves are CRLF, so `sha256sum -c` needs `tr -d '\r'`.

The three benchmark variants were rebuilt independently of `run-smoke.ps1`, with
Icarus Verilog 13.0 from the workspace-local install, compiling with `-Wall` and
producing no warnings:

```sh
iverilog -g2012 -Wall -s tb_storage_shift \
  -Ptb_storage_shift.DEPTH=<32|16> -Ptb_storage_shift.USE_LATCHES=<1|0> \
  -o build/claude/s.vvp -c benchmark.f src/bench/tb_storage_shift.sv
```

All three reported PASS, reproducing the handoff result.

## 2. Independent tests

`tests/tb_claude_storage.sv` is written from the section 1-2 contract and does not
reuse `tb_storage_shift.sv`. It passes on all three variants:

```sh
iverilog -g2012 -Wall -s tb_claude_storage \
  -Ptb_claude_storage.DEPTH=<32|16> -Ptb_claude_storage.USE_LATCHES=<1|0> \
  -o build/claude/c.vvp -c benchmark.f tests/tb_claude_storage.sv
```

Confirmed behaviours:

| Case | Result |
|---|---|
| A: staging lock raised after acceptance, before completion | Write completes and is readable after promotion. Locking does not cancel an accepted write |
| B: same-channel promotion while a write is pending | Active pointer unchanged at edge k+1, flips at k+2 |
| C: other-channel service during an in-flight write | Channel 1 promotes at k+1 while channel 0 is mid-write; channel 0 write still completes. Channel 1 write excluded only by its own promote request |
| D: asynchronous reset during an in-flight write | Fetch forced to zero during reset; active pointers cleared. Stored word depends on variant, see finding F1 |

## 3. Findings

### F1 (material, undocumented): the reset abort window depends on storage technology

Handoff section 2 states both variants "guarantee completion by edge **k+1**,
unless reset aborts the transaction." The abort window is not the same:

| Variant | Commit point | Reset asserted mid-low-phase | Word after reset |
|---|---|---|---|
| `USE_LATCHES=1` | During the low phase after acceptance | **Too late to abort** | New data (`0xCCCC`) |
| `USE_LATCHES=0` | At edge k+1 | **Aborts** | Previous value (`0xAAAA`) |

Identical stimulus, different persistent contents, differing by almost half a
clock period of abort window. This matters because proposal section 8.2 can switch
between latch and flip-flop storage purely on an area result, which would silently
change reset behaviour late in the schedule.

At system level this is benign **only** while the loader unconditionally invalidates
every image on reset, which the handoff does claim. The obligations are therefore:

- State the per-variant abort window in the storage contract.
- Keep P5, P6, P8 and the memory-refinement argument independent of post-reset
  word contents. No property may assume a uniform abort window.
- Any regression that seeds storage and then resets must expect variant-dependent
  contents. `tests/tb_claude_storage.sv` case D now encodes both expectations.

### F2 (silicon-only): reset race on the latch write path, invisible in simulation

`write_enable_i` is combinational in `reset_n_i`, while `write_data_q`,
`write_addr_q` and `write_bank_q` are cleared by that same asynchronous reset.

In event simulation the continuous assignment updates in the active region before
the non-blocking register clears, so the latch enable falls first and nothing is
corrupted. That ordering is a simulator artefact. In silicon the two paths have
independent delays, and if the data, address or bank registers clear before the
latch enable de-asserts, the addressed word can capture zeros, or a changing
`write_bank_q` can momentarily open the peer bank latch.

This is the failure class the handoff itself warns about: ideal event simulation
is not latch timing evidence. No amount of Icarus testing will expose it.

Recommended fix, in preference order:

1. **Do not asynchronously reset `write_data_q`, `write_addr_q` and `write_bank_q`.**
   They are don't-care whenever no write is pending, and `write_pending_q` alone
   carries the abort. Reset then only closes the enable, and the race disappears
   structurally at zero area cost.
2. Otherwise, constrain and verify these specific paths in static timing analysis
   once a library is available, and record the check as a gate.

Option 1 also narrows the F1 divergence, since the latch would retain its old
contents rather than capturing a racing value.

### F3 (methodology): combinational handshakes cannot be sampled after the edge

`write_accept_o` and `promote_accept_o` are combinational and are consumed by the
register update at the same rising edge. Sampling them after that edge observes the
post-edge recomputation, not the value that governed the update. Two of my four
cases initially failed for this reason, against correct RTL.

Acceptance harnesses must observe the resulting state (`active_bank_o`,
`write_pending_o`) across the edge, or sample strictly before it. This belongs in
the verification plan so later harnesses do not repeat it, and it applies equally
to the guard component, whose handoff also specifies combinational edge handshakes.

## 4. Not yet established

Nothing here bears on area, latch inference, achievable timing, physical fit or
program fit. The storage contract is exercised only at cycle level in a two-state
simulator against a single simulator version. No formal property has been run;
sby, Yosys and the solvers are selected but not installed. No synthesis has been
attempted, so whether `always @*` over a `reg` array yields clean latch cells, a
memory with a write port, or nothing usable is still open, and it is the single
biggest unknown in the 32-word latch branch.
