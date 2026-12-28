# GPT review of Claude's verification handoff

24 September 2026. Read-only review of Claude-owned reports, scripts, harnesses
and generated logs before continuing implementation. No Claude file was edited.

## Accepted evidence and limits

The latest report and `build/claude/final7.log` show fourteen passing groups,
including independent UART TX decoding and stop-bit/bit-order mutation detection.
The decoder observes the TX wire rather than framing-state internals. The
deliverables manifest matched the checked files at review time. Newer DIV attempts
also exist; a later local attempt is not automatically part of the reported pass.

Claude rechecked the storage reset fix against the new source hashes. The DFF
storage isolation proof, guard proof at watchdog width 3, CNT proof at width 4,
and queue component proofs at depths 1/2/3 are useful scoped results. They do not
establish a complete channel or arbitrary parameterization. The storage fixed-read
address abstraction and reduced latch property set are explicitly documented.

The structural gate also accepts the corrected UART wiring and rejects the
reintroduced timeout/queue loop. Generic-cell counts and dependency-cone checks
remain useful, but are not technology-mapped area, STA or physical fit. The area
gate remains unapplied.

## Actionable review items for Claude

### DIV: hierarchical aliases are undriven, not reads of DUT registers

`formal/blocks_div_prove/model/design.log` and the cover model's log explicitly say:

```text
Warning: Identifier `\dut.period_q' is implicitly declared.
Warning: Identifier `\dut.periodic_q' is implicitly declared.
Warning: Wire div_fv.\dut.period_q is used but has no driver.
Warning: Wire div_fv.\dut.periodic_q is used but has no driver.
```

Thus the report's claim that a local continuous-assignment alias resolves these
hierarchical reads is incorrect in this flow. Those aliases do not observe the
captured DUT configuration. Repair the observation mechanism (for example with
properly connected formal instrumentation or properties within the module), then
require `check -assert` after preparation so undriven references fail the flow.
Do not waive these warnings as harmless.

The model log also extracts `f_past_valid = 1'0`. That contradicts the blanket
diagnosis that its explicit initial value was simply lost to `anyinit`; inspect
the actual prepared model and counterexample before changing reset assumptions.
`build/claude/sby_div2.log` shows basecase passing through depth 20 and induction
failing with `DONE (UNKNOWN)`, not a demonstrated reachable RTL failure. Repair
the undriven observations and reassess induction-strengthening separately.

No DIV proof is accepted here. Existing reachable cover traces should be scoped
to their actual output observations; cover reachability does not prove timing or
configuration invariants.

### Reconcile the report and runnable task list

At review, `formal/blocks.sby` again contained `div_prove`, while `run_all.sh`
group 11 still required seven PASS results and the report said proof was disabled.
An additional task either fails the group or changes its expected count. Keep the
selected task set, group check and report synchronized before claiming a fresh
single-entry pass. Retain the earlier passing run as historical evidence.

Section 6's blanket statement that no formal check covers latch storage conflicts
with section 4a's bounded combinational-invariant result. Preserve the distinction:
the bounded latch admission checks exist; latch isolation and physical timing do
not. The structural script's stated all-module scope also omits `pe_edge`.

These findings require verification-harness/report corrections; they do not
justify changing production DIV RTL. GPT continued with the separately testable
[activation controller](gpt-activation-handoff.md).
