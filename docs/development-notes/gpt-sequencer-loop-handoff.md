# Bounded sequencer loop experiment

29 September 2026. A private eight-bit counter and two generic instructions now
fit fixed SPI bursts of **1..255 bytes in 13 program words**. The four-byte
example previously needed 26 words. Open-source developer tests and paired
before/after proxy-area measurements pass. This restores a program-fit option
for the 16-word bank; it does not select a storage branch or freeze the ISA.

Follow-up: [ODBIT and the I2C probe](gpt-i2c-probe-handoff.md) add combinational
pin selection to the sequencer. The loop-only area measurements below remain
historical; the new 31-word I2C program does not fit the 16-word candidate.

## Instruction contract

| Instruction | Encoding | Retired effect |
|---|---|---|
| `SETLOOP N` | `f101..f1ff` | Set one private 8-bit counter to N (1..255); advance PC |
| `LOOP target` | `f200..f21f`, target within bank | Decrement counter if nonzero; branch iff old count >1, otherwise advance PC |

All other `fxxx` words remain illegal, including `f000` TRAP/padding and `f100`.
Targets must be within the configured 16/32-word bank even when no branch would
be taken. Zero counter falls through and stays zero; it never wraps to 255.
Neither instruction changes the accumulator, pins, queues, runtime or SAFE state.
Both require ordinary valid/enabled/permitted retirement. Veto, disabled execution,
inactive image and sticky trap preserve the counter. Asynchronous reset and
activation initialization clear it unconditionally with PC and accumulator.

There is one counter per channel, no stack and no nesting. SETLOOP overwrites any
remaining count. The instruction bounds visits to that LOOP only when its body
does not reload the counter; it does not make arbitrary programs terminate or
limit elapsed time while host/runtime operations stall. The existing watchdog
still measures system clocks during pending replacement.

The [supplied SPI loop program](../../programs/spi_master_mode0_loop4_proto.asm) has
13 words. It can use a fixed 1..255-byte count
without changing its size. It pushes every response, including the final one,
before releasing CS. Thus a full RX queue can hold CS low even on the last byte.
The host must drain RX while supplying longer groups. Responses remain per-byte;
there is no transaction rollback. SCLK pauses low between bytes. Existing mode-0
pin mapping, MSB-first eight-bit format and provisional H>=4 timing apply.

The program reasserts the same low CS value before each byte, so this extra PIN
instruction produces no CS edge inside a transaction. The count is fixed in the
uploaded program. There is no host-provided length field, nested loop or dynamic
count-from-accumulator instruction. Counts beyond 255 and continuous SCLK are
not supported by this program.

## Reproduction and evidence

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File ./run-seq-model.ps1 -Mutations
powershell -NoProfile -ExecutionPolicy Bypass -File ./run-spi-burst.ps1 -Loop -Bytes 1
powershell -NoProfile -ExecutionPolicy Bypass -File ./run-spi-burst.ps1 -Loop -Bytes 2 -Mutations
powershell -NoProfile -ExecutionPolicy Bypass -File ./run-spi-burst.ps1 -Loop -Bytes 4 -Mutations
powershell -NoProfile -ExecutionPolicy Bypass -File ./run-spi-burst.ps1 -Loop -Bytes 255
powershell -NoProfile -ExecutionPolicy Bypass -File ./run-seq-loop-area.ps1
```

Python 3.11.6, Icarus Verilog 13 and Yosys 0.69+150 were used. Source identity is
recorded in [seq-loop-sources.sha256](../../archive/docs/seq-loop-sources.sha256). Generated vectors
and logs are in `build/seq-model/`, `build/spi-loopN/` and `build/seq-loop-area/`.
The generator selects the loop template with `--loop --burst-bytes N`; without
that option, the previous single-byte/unrolled images remain available.

Eight assembler tests and thirteen model tests pass. The RTL loop unit bench
checks **all 255 counts at both depths**, 197,125 assertions each, using PC and
accumulator observations rather than reading the internal counter. It covers
blocked SETLOOP/LOOP, exact termination, zero saturation, counter replacement,
data preservation, unconditional initialization and an asynchronous reset pulse
without a clock. Exhaustive 65,536-word decode tests also pass at both depths.

The model/RTL comparison passes **49,152 cycles and 98,304 output comparisons**.
Every seeded trace retires all 21 operation classes. Trace schema 5 retains the
88-input/72-output-bit layout and adds loop semantics; counter effects are
observed through later branches. Six RTL mutations are assertion-detected:
ungranted state advance, wrong shift direction, gated initialization, off-by-one
loop termination, zero-counter wrap and missing counter initialization.

Integrated wire results use the actual loader, CRC, private banks, activation,
runtime and FIFOs. Each row passes 32-word latch, 16-word latch and 16-word DFF.

| Bytes per CS | Program words | RX bytes checked per variant | Completed transactions | Peer UART frames (32L / 16L / 16D) |
|---:|---:|---:|---:|---|
| 1 | 13 | 512 | 512 | 392 / 392 / 392 |
| 2 | 13 | 537 | 268 | 406 / 405 / 405 |
| 4 | 13 | 565 | 141 | 420 / 419 / 419 |
| 255 | 13 | 3,571 | 14 | 2,227 / 2,226 / 2,226 |

Multi-byte rows include one delivered prefix byte from the deliberately timed-out
transaction. They exercise all 256 TX values at H=4 and H=7, independently varied
MISO replies, exact clocks/CS boundaries, TX starvation and RX backpressure,
pending replacement, exact 32-system-clock timeout with no retirements, held pins
in ERROR and local reset/reload while the peer continues. The four-byte case also
blocks the final PUSH after all 32 bit clocks and verifies that CS stays low until
RX space appears. Count one instead tests both rates and idle replacement, since
there is no intermediate-byte starvation point.

For counts two and four, three CRC-valid program mutations are each detected:
early CS release, premature SAFE and substitution of a single-byte program.
The generator now replaces exact instruction lines; its first loop mutation
attempt changed a comment mentioning PUSH and was correctly rejected by the
runner as an undetected mutation. Tool errors never count as detection.

The existing UART TX, paced RX, streaming RX, single-byte SPI and unrolled two/
four-byte tests pass with the new sequencer, including their negative controls.
Current-top Yosys connectivity, latch-expectation and zero-combinational-loop
checks pass for all three storage variants. These remain developer checks;
Claude's independent proofs must be extended to the new encoding.

## Hardware cost experiment

`run-seq-loop-area.ps1` substitutes an immutable
[pre-loop sequencer](../../src/bench/reference/pe_seq_before_loop.v) into an otherwise
identical source set. It checks the reference hash, maps before/after with the
same commands/library, requires successful tool exits and validates source hashes
again at completion. The saved `.ys` scripts and logs provide the commands;
`summary.json` records each source and library SHA-256. No Claude flow/report was
changed. The reference is excluded from the production file list.

These are **SG13G2 proxy estimates**, at the precommitted 50% utilization and
30,000 um2 per tile. Equivalents are `mapped area / 15,000`. They omit the real
host front end and are neither target-process bounds nor timing/routing results.

| Scope | Before mapped um2 | After mapped um2 | Before equivalents | After equivalents | Added equivalents |
|---|---:|---:|---:|---:|---:|
| One sequencer, depth 16 | 12,459.447 | 13,495.696 | 0.831 | 0.900 | 0.069 |
| Complete prototype, 16-word latch | 143,957.671 | 145,784.205 | 9.597 | 9.719 | 0.122 |
| Complete prototype, 16-word DFF | 181,830.058 | 184,842.605 | 12.122 | 12.323 | 0.201 |
| Complete prototype, 32-word latch | 187,110.113 | 190,316.272 | 12.474 | 12.688 | 0.214 |

The whole-top before rows reproduce Claude's prior values. The standalone
sequencer row uses this runner's explicit depth-16/flattened synthesis command;
compare its paired rows, not a differently configured earlier standalone run.
The new state is eight flip-flops per channel. Whole-top mapping changes need not
equal twice the standalone area delta because synthesis optimizes the connected top.

On this proxy, supporting the four-byte use case with the 16-word latch loop
version costs about 2.755 fewer equivalents than the old 32-word latch unrolled
version. The 16-word DFF loop version is also below that old 32-word latch estimate,
but by only 0.151 equivalents. Neither comparison establishes physical margin.
The six-equivalent gate applies to the unchanged storage/SHIFT benchmark, not
this two-channel prototype. Target-process area, latch timing, per-channel C,
host H and the complete `2C+H` projection still determine the depth decision.

## Claude handoff and next work

Only `pe_seq_proto.v` changes in production RTL. Interfaces and existing legal
encodings are unchanged; `f101..f1ff` and in-bank `f200..f21f` become newly legal.
The assembler, model and developer tests change with it. Refreshed manifests
identify current sources; they do not retroactively validate old proof results.

Please extend the independent legality/retirement/PC proof to these encodings,
including counter hold on veto, overwrite, saturation, reset and activation.
Exercise a stored loop program through actual bank replacement and host stalls,
and independently decode multi-byte SPI boundaries and partial responses. Recheck
current-source mapped area and target timing, including the decrement/branch path.
The earlier pre-loop sequencer proof and area report remain historical evidence.

The supplied longer SPI program now fits 16 words, so an unrolled four-byte
example alone no longer forces depth 32. I2C open-drain behavior, ACK/NACK,
stretching/recovery, real host framing/status access and physical-board evidence
remain outstanding. No hardware was programmed and no storage branch was selected.
