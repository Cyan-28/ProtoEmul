# Single-byte I2C read experiment

> **28 December 2026.** Historical record. The program has changed since and now has 32 words. Its
> delays are counted in timer periods, so SDA moves at least 400 ns after SCL falls at 20 and
> 60 MHz, where this version gave 50 ns at 20 MHz ([review finding 5](../review-findings.md)).
> Sizes, depths, the meaning of H and timings below are for the earlier version.

29 September 2026. Developer implementation and regression complete. The contract
was published before changing the shared sequencer for independent review.

## Instruction contract

`SAMPLESHIFT pin` occupies `b110..b113`, encoding `0xb110 | pin`, pin 0..3.
It waits for synchronized `input_ready_i`, then shifts the accumulator left one
bit and appends the selected synchronized input level into bit 0. Old bit 31 is
discarded: `new_acc = ((old_acc << 1) | input_bit) & 0xffffffff`.
It has the same normal execution/PC/valid/fault/reset/initialization gates as
SAMPLE. A denied retirement preserves PC and accumulator. It does not need an
idle runtime or any action grant, request a pin/queue/launch effect, modify the
loop counter or change SAFE. Initialization and reset keep their existing priority.
Existing SAMPLE still zero-extends its selected bit. `b10c..b10f` and `b114`
remain reserved and trap. No new state or ports are added.

This deliberately extends the provisional bit-level instruction experiment.
The earlier architecture preference to remove per-bit receive instructions is
revisited here: a stretching target requires each bit to follow actual SCL, and
the current autonomous RX engine samples on its timer. The experiment must be
included in renewed area/program-fit review; it does not freeze the final ISA.

## Program

A single-controller, single-byte direct read, ordinary 7-bit address 0x08..0x77.
One host byte `(address << 1) | 1` requests a transaction. A shared nine-bit loop
sends the address and releases ACK, then releases all eight data bits and the
ninth bit to NACK the final byte. The target must release SDA for that NACK and
subsequent STOP. No per-bit host traffic is needed.

The accumulator holds outgoing bits and shifts in each observed bus bit.
An explicit marker above the nine outgoing bits distinguishes address from data
after nine shifts. Address NACK requests STOP without a data phase. A successful
read returns one address-status byte followed by the unmodified data byte.
The status byte is `((read_address_byte << 1) & 0xfe) | nack`; bit 0 is the
ACK/NACK result and the upper bits echo the low seven address-byte bits. This
format keeps the program at **30 words** without adding an AND instruction.
The echo is truncated, so response association must use queue ordering and
lifecycle state, not an assumption that the header uniquely identifies an address.

- [Program](../../programs/i2c_read1_proto.asm) and
  [CRC-valid image generator](../../tools/assembler/generate_i2c_read1.py).
- [Wire bench](../../src/bench/tb_i2c_read1.sv) and [runner](../../archive/run-i2c-read1.ps1).
- [Host request/response helper](../../tools/host/i2c_read1.py), with no device access.

SDA is local pin 0, SCL pin 1; other pins remain released. Synchronized input is
enabled, configured period H>=8; supplied images test H=8 and H=13. Address/data
bits and the final NACK share one nine-iteration loop. `ORI 0x401` inserts the
address-phase marker at bit 10 and the released ACK bit at bit 0; after nine
samples the marker is at bit 19. `MOVI 0x1ff` releases all data/NACK bits and has
no marker. The read path shifts away the final NACK before delivering the byte.
No bit transfer depends on host service once the address was accepted, except
that a full response FIFO can stall address-status or data delivery with SCL low.

The framing reference is [NXP UM10204](https://www.nxp.com/docs/en/user-guide/UM10204.pdf),
particularly byte/acknowledgement transfer and controller-receiver termination.
This is not an electrical timing or I2C speed-grade qualification.

Response receipt precedes STOP; this remains a development queue format, not
the real SPI host protocol or a completion notification. Reads with repeated
START, register-address writes, multiple data bytes, arbitration, bus clear and
electrical timing qualification remain separate work.

## Claude review observed before this change

Section 4v of [Claude's report](../../archive/reports/claude-verification-status.md) now
records an independent resolved-bus **write-address probe**: four ACK/NACK probes
per run, both 32-word storage types, with/without target stretching and a broken
bus-feedback negative control. It explicitly excludes read/data traffic and
pending-update/timeout acceptance. This is useful probe evidence; it does not
establish the new read program or instruction. The concurrent sequencer proof
report now pins the preceding SAMPLE RTL to `551fb8abeaf04168` and assembler to
`823ffc2900b6bdc1`; those are the pre-SAMPLESHIFT sources and need a new run.

### Review finding: the original stretch stimulus did not delay a rising edge

The target in `tests/tb_claude_i2c_probe.sv` starts its hold at `negedge scl`,
then releases after STRETCH clocks. Contrary to its comment, it does not first
wait for the controller to release SCL. With H=8 and STRETCH=6, this hold ends
inside the controller's ordinary low phase. Counting 40 holds does not establish
that the controller ever encountered a stretched high phase.

GPT reproduced this on an instrumented **copy**, without editing Claude's files.
A counter increments on `posedge clk` only when the target holds SCL low while
the controller has released it. The original H=8 images and current production
top were used. Both original tests still print PASS, but the overlap counter is
zero. Increasing only STRETCH to 32 makes the counter nonzero and still passes:

| Storage | STRETCH | Counted holds | Stretched clocks after controller release | Result |
|---|---:|---:|---:|---|
| DFF | 6 | 40 | 0 | Original PASS, stretching unexercised |
| Latch | 6 | 40 | 0 | Original PASS, stretching unexercised |
| DFF | 32 | 40 | 764 | PASS with actual stretching |
| Latch | 32 | 40 | 764 | PASS with actual stretching |

The copy, input/source hashes and logs are in `build/i2c-read-review/`. Compilation
and simulator exit codes were checked; the extended cases also require the
positive verdict and no failure verdict. The initial unquoted PowerShell `-P`
argument caused a compile error and was corrected before any result was counted.

Claude should keep an assertion on actual stretched clocks, hold SCL beyond the
controller's release, and include an SCL-specific negative control; the current
broken-bus control also hides SDA ACK and can fail solely on that defect. The
runner should check compiler/simulator exit status, not only a pre-existing vvp
file or a PASS line. The GPT read/write benches already count only target holds
while controller SCL is released and include an ignored-stretch mutation.

## Developer results

Python 3.11.6, Icarus Verilog 13 and Yosys 0.69+150 were used locally.

| Storage | Checks | Completed transactions | Read data bytes | FIFO response bytes | Peer UART frames |
|---|---:|---:|---:|---:|---:|
| 32-word latches | 3,218,056 | 635 | 577 | 1,213 | 4,816 |
| 32-word DFFs | 3,218,056 | 635 | 577 | 1,213 | 4,816 |

Each run has 636 STARTs, including one transaction that delivered its data and
then timed out during STOP. The read/response totals include that prefix.
Each run observes 239,205 system clocks where the target holds SCL low while
the controller has released it. Coverage includes:

- All 256 data values at both H=8 and H=13; all 112 ordinary addresses at H=13,
  alternating address ACK/NACK, plus a separate address-NACK case.
- SDA release throughout target data, final controller NACK, target SDA release
  for that NACK, proper STOP, minimum high/low/setup and bus-free intervals.
- Initial busy SDA/SCL, pending update during a stretched bit, and activation
  only after STOP/bus-free while peer UART continues.
- RX-full separately blocking address status and received data, including an
  update pending during the blocked data response.
- Completed FIFO response followed by a stuck STOP, exact 32-system-clock
  watchdog expiry without retirements, held ERROR pins and local reset/reload.

Six CRC-valid program mutants fail their intended assertions: drive high,
declare SAFE mid-byte, ACK the final byte instead of NACK, ignore address NACK,
extract data with the wrong shift, and ignore stretching. The ignored-stretch
mutant fails on a response appearing before a physical ACK clock, earlier than
the original PC-stall expectation. The runner's expected assertion was corrected
and all six mutations rerun successfully against the unchanged DFF simulator;
both positive variants had already passed. Tool failures cannot count as detection.

Other checks on this production revision:

- 11 assembler tests, including exact 30-word fit and depth-16 rejection.
- Two host-helper tests sweep all 112 addresses and 256 data values, plus invalid
  addresses, malformed bytes, echo mismatches and partial/extra responses.
- 16 Python sequencer tests; six 8,192-cycle RTL/model traces, 98,304 comparisons,
  all 24 operation classes in every trace; 15 assertion-detected RTL mutations.
  Trace schema 8 retains the 88-bit input and 72-bit output layout.
- All 65,536 encodings and all 255 loop counts at both program depths.
- Existing UART TX, streaming UART RX and four-byte looped SPI regressions across
  32-word latches, 16-word latches and 16-word DFFs, with their mutation checks.
- Existing I2C write regression across both 32-word variants: 896 wire bytes and
  127 completed transactions per variant, with six assertion-detected mutations.
- Full-top Yosys connectivity, expected-latch and zero-combinational-cycle checks
  for 32-word latches, 16-word latches and 16-word DFFs.

The original probe's full GPT lifecycle suite was not repeated in this milestone;
the independent probe review runs above used the current top and original probe
images. This is developer evidence, not a complete formal proof or timing closure.

## Lifecycle and remaining scope

RX-full can stall either the address-status PUSH or the data PUSH with SCL held
low. SAFE remains unavailable until STOP and bus-free qualification. The watchdog
counts system clocks only while an update is pending; there is no independent
transaction timeout. An address-status prefix can be delivered without the data
response, and a full response can be delivered without a completed STOP.

The bench resets its target fixture together with the controller during the
local-reset recovery test. Releasing the controller outputs does not force a
physical target to release SDA/SCL. Bus clear and stuck-peripheral recovery are
still required work. Reads with repeated START, multi-byte reads and the real
SPI host front end remain open. The program does not fit a 16-word bank.

## Reproduce and source identity

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File ./run-i2c-read1.ps1 -Mutations
powershell -NoProfile -ExecutionPolicy Bypass -File ./run-seq-model.ps1 -Mutations
```

The [45-entry manifest](../../archive/docs/i2c-read-sources.sha256) pins the read implementation,
assembler/model, host helper and tests. Sequencer SHA-256:
`eb786f202bff85e7f388e17ee8ebe26b54152089f8d9b33f61bfe29adcbba425`.
Assembler SHA-256:
`c36259f5471cb49c4a0045509a8388380a2bd74331624a2c9e2725a2af685729`.
Nine intentionally changed existing files account for 43 refreshed entries in
ten existing source manifests. Historical formal and area results retain their
original revision scope; refreshing manifests does not refresh those results.

## Independent follow-up

Claude should extend the independent legality/readiness checks to `b110..b113`
and verify the accumulator transition, including bit-31 discard, every pin,
vetoes and unchanged loop/SAFE state. The read wire oracle should drive data
independently and check released controller SDA, final NACK and STOP, plus
address rejection and prefix responses under backpressure. Correct the stretch
stimulus and runner checks described above before claiming independent stretching
acceptance. Remeasure the current sequencer and whole top; no updated mapped
area, routed timing or physical-board result is claimed here.
