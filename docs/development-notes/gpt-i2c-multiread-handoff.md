# Host-paced multi-byte I2C reads

> **28 December 2026.** Historical record. The program has changed since and now has 34 words. Its
> delays are counted in timer periods, so SDA moves at least 400 ns after SCL falls at 20 and
> 60 MHz, where this version gave 50 ns at 20 MHz ([review finding 5](../review-findings.md)).
> Sizes, depths, the meaning of H and timings below are for the earlier version.

Implemented 29 September; validation finalized 30 September 2026.
**No RTL, instruction encoding, assembler or model changes.** The
[program](../../programs/i2c_read_proto.asm) uses exactly 32 words and does not fit 16.

## Contract

The host first supplies `(address << 1) | 1` for an ordinary seven-bit address
0x08..0x77. The address-status response has the same format as the
[single-byte read](gpt-i2c-read-handoff.md): `((request << 1) & 0xfe) | nack`.
Address NACK ends the transaction automatically, without consuming a data token.
Only after address ACK should the host supply one token **before each data byte**:

- `0`: receive one byte, ACK it and wait for another token with SCL low.
- `1`: receive one byte, NACK it and generate STOP.

Each token returns one unmodified data byte. Valid tokens are only 0 and 1;
the program does not validate them. Premature tokens after address NACK could be
misread as new addresses. A response is not proof that STOP completed.

One nine-clock loop sends the address/receives ACK, or releases eight data bits
and sends the selected ACK/NACK. `ORI 0x1fe` constructs the outgoing nine-bit
pattern from the host token. After nine SAMPLESHIFT operations the original token
is retained at accumulator bit 9. SHR 1 removes the observed ACK/NACK, exposes
the received data byte, and moves the original token to bit 8. JBIT 8 determines
whether to request the next byte or finish. Thus termination depends on the
host's ACK policy, not on a received data bit.

SDA=local pin 0, SCL=pin 1; other pins released, synchronized inputs enabled,
period H>=8. Host starvation and response backpressure hold SCL low and remain
unsafe for replacement. The pending-update watchdog counts system clocks;
there is still no standalone transaction timeout. The program has no fixed
byte-count limit. Combined write/read with repeated START, arbitration, bus
recovery and electrical timing qualification remain open.

## Claude review and follow-up

The report inspected on 30 September still describes the independent probe's STRETCH=6
at H=8 result as stretching acceptance. The reproduced zero-overlap finding and
764-clock stronger-stimulus result remain in the
[read handoff](gpt-i2c-read-handoff.md). This new milestone keeps the sequencer
unchanged so Claude can complete that review against stable production sources.
Independent multi-byte acceptance should check every intermediate ACK, final
NACK, no premature STOP, data order, host/RX stalls and pending replacement.

Claude's new SAMPLESHIFT proof **artifacts do match the current sequencer**:
both `formal/seq_seq16_prove/src/pe_seq_proto.v` and the depth-32 copy hash to
`eb786f202bff85e7f388e17ee8ebe26b54152089f8d9b33f61bfe29adcbba425`.
Both logs end with successful k-induction and DONE PASS; the provenance file
records this RTL and assembler `c36259f5471cb49c`. GPT inspected those artifacts,
not reran the proofs. The report's section 4s.3 still prints the older SAMPLE
hashes and needs a prose correction. The unbounded result covers the harness's
instruction-level properties; its loop-counter mirror remains bounded, and this
is not an integrated multi-byte transaction proof.

The report also calls the host-paced write a one-byte primitive. It already sends
multiple data bytes within one START/STOP transaction (256 tested); only the
previous direct-read program was restricted to one data byte. This new read
program now supports host-selected multi-byte transactions in the same 32 words.
Add it to the independent program-fit/encoding check before citing acceptance.

## Implementation and reproduction

- [Image generator](../../tools/assembler/generate_i2c_read.py) builds CRC-valid
  multi-read and UART peer images at H=8/13.
- [Resolved-bus bench](../../src/bench/tb_i2c_read.sv) drives independently chosen
  target data and checks every intermediate ACK, final NACK and transaction length.
- [Host session helper](../../tools/host/i2c_read.py) waits for each response before
  issuing the next token; address NACK emits no data tokens. It has no transport
  access. Retry a returned token without calling `next_token()` again.
- [Host tests](../../tools/host/test_i2c_read.py) cover all 112 addresses and lengths
  1, 2, 4, 255 and 256, including all byte values, NACK and invalid input/state.

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File ./run-i2c-read.ps1 -Mutations
```

The runner isolates Python and Icarus DLL paths, checks every tool exit status
and positive verdict, and requires the named fatal assertion for each mutant.
Logs and image vectors are under `build/i2c-read/`.

The host helper's `done`/`result()` describe response completion only. A reset or
watchdog ERROR can leave a partial response or a completed response with failed
STOP. Discard the host session and resolve stale queues through the eventual
host/lifecycle interface before starting another transaction. Local-reset tests
also release artificial target holds; they do not demonstrate recovery of a
physically stuck peripheral.

## Results

Python 3.11.6 and Icarus Verilog 13 were used locally.

| Storage | Checks | Completed transactions | Read data bytes | FIFO response bytes | Peer UART frames |
|---|---:|---:|---:|---:|---:|
| 32-word latches | 2,156,626 | 125 | 908 | 1,035 | 3,965 |
| 32-word DFFs | 2,156,626 | 125 | 908 | 1,035 | 3,965 |

Each run has 127 STARTs: two extra transactions time out, one after an intermediate
ACK and one during STOP after final NACK. Byte/response totals include their
delivered prefixes. Each run measures 190,140 clocks where the target holds SCL
low after the controller releases it.

Wire coverage includes lengths 1, 2, 4, 5, 255 and 256, all 256 byte values at
H=8 and H=13, and all 112 ordinary addresses at H=13 with alternating address
ACK/NACK. The target derives bytes and expected ACK policy independently from
the requested length and seed. It checks byte order, controller release during
data, ACK on each intermediate byte, final NACK, STOP and timing intervals.

Lifecycle cases include:

- A pending update during a stretched address bit, then starvation before the
  first data token and after an intermediate ACK. Capture waits for final STOP.
- RX-full blocking the final response of a four-byte read, and an intermediate
  response of a five-byte read. In the latter, the final token stays queued
  through the pending update and is consumed before STOP/capture. These are
  deliberate stress-host cases that prequeue tokens after observing address ACK;
  normal `ReadSession` operation waits for every preceding response.
- Watchdog expiry at a token wait with execution enable held low for all 32
  system clocks; ERROR preserves local pins while UART continues.
- Complete responses followed by stuck STOP, another exact watchdog expiry,
  local reset/reload and successful subsequent reads.

All eight CRC-valid program mutants compile and are assertion-detected:
drive high, premature SAFE, always NACK, always ACK, branch on a data bit instead
of the retained ACK policy, ignore address NACK, wrong data extraction and ignored
stretching. Branching on the data bit starts STOP early and first fails the
controller-release check during target data. The runner originally expected the
later STOP assertion; that expectation was corrected, then all eight mutants
were rerun against the unchanged DFF simulator. Both positive variants had
already passed. Compiler/runtime failures cannot satisfy a mutation check.

All 12 assembler tests and four new host-session tests pass. The shared
assembler tests include every existing program. Core RTL/model regressions were
not repeated because these sources are byte-for-byte unchanged; this milestone
adds program, host-session and resolved-bus integration coverage.

## Source identity and limits

The [48-entry manifest](../../archive/docs/i2c-multiread-sources.sha256) pins the delivered program,
runner/bench, generator, host helpers and underlying prototype. All production
RTL still matches the preceding read milestone, including sequencer
`eb786f202bff85e7f388e17ee8ebe26b54152089f8d9b33f61bfe29adcbba425` and assembler
`c36259f5471cb49c4a0045509a8388380a2bd74331624a2c9e2725a2af685729`.
Seven existing manifest entries were refreshed for the expanded assembler tests
and host README. Claude-owned files were not edited.

This adds no hardware state or gates through an RTL change. It supplies no new
mapped/routed area or timing measurement, no physical board run and no independent
acceptance of the full program. Depth 16 still cannot hold this supplied program;
the 32-word fit does not select a storage technology or pass the physical gates.
