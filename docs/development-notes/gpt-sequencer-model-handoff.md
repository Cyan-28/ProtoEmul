# Executable sequencer model and RTL comparison

25 September 2026, updated 26 September for the
[receive instruction extension](gpt-programmable-rx-handoff.md). GPT implementation
evidence for the provisional instruction sequencer. The original model milestone
did not change RTL; the subsequent receive extension changes the provisional ISA.

## Delivered

- [Python model](../../archive/model/seq_proto.py): PC, 32-bit accumulator, instruction
  decoding, offers, accepted retirements, initialization and sticky traps.
- [Model tests](../../archive/model/test_seq_proto.py): encoding counts, all 256 UART frame
  values, stalls, bounds, reset, operand fields and trace-file reproducibility.
- [Trace generator](../../archive/model/generate_seq_traces.py) and
  [RTL comparison bench](../../src/bench/tb_seq_model.sv): compare every sequencer
  output before and after each rising edge with identical supplied inputs.
- [Runner](../../archive/run-seq-model.ps1) and
  [source hashes](../../archive/docs/seq-model-sources.sha256).

`Sequencer(depth=16)` supports 16- and 32-word banks. `cycle(Inputs(...))`
returns `(before, after)` dictionaries. The caller supplies the instruction,
acceptance grants, execution permission, FIFO/receive data, synchronized input
levels/readiness, configured period and runtime-active flag.
Reset is applied before the first observation; initialization applies at the
edge even when execution is disabled. `reset()` also represents an asynchronous
reset pulse between cycles. `observe()` alone observes existing state.

Instructions and grants stay fixed across each tested edge, including the
post-edge observation. This isolates the sequencer interface; the test does not
fetch a new instruction from a real program bank following the PC update.
The existing [uploaded-program wire tests](gpt-programmable-proto-handoff.md)
provide integrated program execution evidence.

## Reproduce and results

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File ./run-seq-model.ps1 -Mutations
```

Python 3.11.6 and Icarus Verilog 13 run locally. The runner isolates their DLL
search paths. Sixteen Python tests pass. Both depths run seeds `0x1A2B`, `0x5EED42`
and `0xC0FFEE`, each for 8,192 cycles: **49,152 cycles and 98,304 output-bus
comparisons** in total. Every trace retires all twenty-four valid operation classes and
exercises reset, initialization, new traps, out-of-bank PC, blocked offers,
execution vetoes and disabled execution. These counters are coverage witnesses,
not exhaustive state-space coverage.

The directed prefix covers accumulator overflow, changing POP acceptance,
execution vetoes, busy WAIT, inactive PIN, last-address fall-through, illegal
instructions, and initialization while disabled. Randomized inputs independently
vary grants and FIFO data. The model uses interval-based decoding and does not
read RTL or invoke the assembler.

Fifteen temporary RTL mutations compile and fail comparison assertions:

| Mutation | Detected mismatch |
|---|---|
| Advance state on an offer without retirement | ODBIT advances PC while vetoed |
| Replace left shift with right shift | Accumulator result |
| Gate initialization with execution enable | State after initialization while disabled |
| Branch when loop count equals one | Loop termination |
| Decrement exhausted counter through zero | Later branch after counter wrap |
| Omit loop-counter initialization | Later branch after activation |
| Reverse ODBIT polarity | Wrong drive/release enable |
| ODBIT mask selects every pin | Wrong local pin mask |
| ODBIT ignores pin acceptance | Retirement during denied pin grant |
| SAMPLE ignores input readiness | Retirement before synchronized input readiness |
| SAMPLE always reads pin zero | Wrong selected input level |
| SAMPLE preserves upper accumulator bits | Failure to zero-extend the sampled bit |
| SAMPLESHIFT discards the previous accumulator | Accumulated receive bits lost |
| SAMPLESHIFT always reads pin zero | Wrong selected input bit |
| SAMPLESHIFT ignores input readiness | Retirement before synchronized input readiness |

The runner requires a comparison assertion and nonzero exit for each mutation;
compiler or plugin errors do not count as detection. Production sources remain
unchanged by mutation tests. Logs, vectors and per-trace coverage JSON are under `build/seq-model/`.

The [bounded loop extension](gpt-sequencer-loop-handoff.md) adds counter semantics
to this model without exposing an extra RTL port. Branch/PC observations reveal
the counter's effects. A separate RTL unit bench in the runner exercises all
255 counts at both depths, including blocked SETLOOP/LOOP, data preservation,
count replacement, zero saturation and asynchronous reset without a clock.

The [I2C probe extension](gpt-i2c-probe-handoff.md) adds ODBIT with checks of all
four pins and all 32 accumulator bits, both bit values, data preservation and
denied grants. Outputs describe pin operands; integrated tests separately check
their effect on the registered pins and resolved external bus.

The [I2C write extension](gpt-i2c-write-handoff.md) adds SAMPLE. Directed tests
exercise all four selected pins against all 16 input vectors, unavailable inputs,
execution vetoes, disabled/inactive execution and upper-bit clearing. Sampling
while the runtime is active is explicitly allowed and checked.
The [single-byte read extension](gpt-i2c-read-handoff.md) adds SAMPLESHIFT and
checks shift direction, accumulation, bit-31 discard, every input pin/vector and
the same readiness/execution vetoes. The accumulator-input formula is modelled
independently of the RTL concatenation.

## Trace format

Each `.mem` line is a 96-bit hexadecimal value. The first line is
`(depth << 32) | cycle_count`; subsequent triples contain input, expected
pre-edge output and expected post-edge output. Values are zero-extended.
`INPUT_FIELDS` and `OUTPUT_FIELDS` define the most-significant-field-first
packing: 88 input bits and 72 output bits in trace schema 8 (schema 7 used the same
layout before SAMPLESHIFT; schema 6 used the same
layout before SAMPLE; schema 5 used the same
layout before ODBIT; schema 4 before loop semantics; schema 3 used 88/71,
schema 2 used 88/69, and the original schema 1 used 34/67). The bench checks unknown bits using
case inequality. JSON records depth, seed, length, coverage, model SHA-256 and
the SHA-256 of the actual trace bytes. Trace files use LF on every platform;
the reproducibility test checks the on-disk hash and repeated generation.

## Scope and Claude follow-up

This is a GPT-authored sequencer-interface model, not independent acceptance or
a complete chip model. It does not implement the loader, guard, queues, timer,
pins or physical UART. Supplied grants may include combinations a real channel
would prevent. No formal proof or physical measurement is claimed by this model.
The separate receive handoff reports program integration. Agreement can still
hide a shared misunderstanding of the ISA.

Claude should independently check instruction legality and retirement rules,
then lifecycle behavior through actual program execution. Expected wire traces
should continue to come from an independent decoder, without calling this model.
The [streaming extension](gpt-streaming-rx-handoff.md) now models nonblocking
delivery and sticky overflow; integrated wire tests remain separate evidence.
The [SPI extension](gpt-programmable-spi-handoff.md) adds PXFER decoding and its
paired-mode output; timer/phase behavior is tested separately in the actual runtime.

## Review of Claude's new area finding

The saved report initially reviewed predated the programmable prototype. During
this work Claude updated [its report](../../archive/reports/claude-verification-status.md),
section 4r, at 17:28 on 25 September. It now measures the programmable top and
reports a suite rerun against the additive `pe_channel` outputs. Earlier sections
still describe the sequencer as missing; section 4r supersedes that historical
implementation status.

The available mapping logs confirm 6,090.4872 square micrometres for one
sequencer and 155,617.4970 for the 16-word DFF programmable top. At the report's
0.50 utilization and 30,000-square-micrometre tile metric, these correspond to
0.406 and 10.374 equivalents respectively. These are SG13G2 proxy estimates;
GPT has inspected these logs, not independently rerun the mapping or suite.

The new measurements are useful, but the report's descriptions of a complete
architecture and a decidable depth branch are premature. The 12-word result
establishes UART TX fit only. Receive/control extensions, other protocol programs,
host framing, target-process mapping and latch timing remain unresolved costs
or requirements. Keep all storage variants available until the specified gates
are met; do not select 16-word latches from this result alone. The report itself
also states that it does not pass the gate.

Claude's temporary-default workaround for the Yosys parameterization failure
needs its exact command and source variant preserved per measurement. Existing
GPT structural runs parameterize the same top successfully; the differing flow
must be reproduced before attributing the failure solely to a tool defect.
Please retain separate variant logs and include unfinished implementation costs
in the full-chip projection. Claude-owned files have not been edited.
