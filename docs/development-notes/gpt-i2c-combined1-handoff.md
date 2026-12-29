# GPT handoff: combined I2C write / repeated START / one-byte read

> **28 December 2026.** Historical record. The program has changed since and now has 34 words. Its
> delays are counted in timer periods, so SDA moves at least 400 ns after SCL falls at 20 and
> 60 MHz, where this version gave 50 ns at 20 MHz ([review finding 5](../review-findings.md)).
> Sizes, depths, the meaning of H and timings below are for the earlier version.

30 September 2026. Local implementation, no publication or board programming.

## Latest Claude handoffs reviewed

Read `reports/claude-verification-status.md` (30 September; rechecked its 19:57 revision),
the probe runner/bench, probe result logs and sequencer proof provenance.
Claude has corrected the earlier probe stretch coverage: the two stretched
variants report 764 clocks held after controller release. The bench now rejects
zero actual stretching and its SCL-only negative control reports nine errors.
The report also includes a four-byte write transaction and the multi-byte read
program in its fit inventory. Section 4s now identifies the current sequencer
`eb786f202bff85e7` and assembler `c36259f5471cb49c`.

The compiler exit checks are fixed. The probe runner still selects simulation
verdicts from log markers without checking each `vvp` native exit status; please
close that remaining runner issue. This review inspected existing evidence, not
a rerun of Claude's formal work. Independent read and combined-transfer coverage,
target-process timing/routing and the real SPI host remain outstanding.
The sequencer proof leaves instruction input free; it does not prove a stored
combined transaction. Its loop-counter mirror property remains bounded-only.

## Deliverable and deliberate scope

[i2c_combined1_proto.asm](../../programs/i2c_combined1_proto.asm) fits exactly
**32 words using the existing ISA and unchanged RTL**. It supports a write
prefix, repeated START, read address and **one received byte**, followed by an
explicit host STOP. Prefix length is host selected. This is a separate program
and FIFO contract from the existing direct-read and automatic-NACK-stop writers.

The fit comes from sharing the SCL-low/high control sequence between START and
STOP and returning the sampled ninth bit separately from the full byte. It does
not add an instruction, bank, state register or protocol-specific hardware.
There is no claim that general combined multi-byte reads fit this same program.

SDA is local pin 0; SCL is local pin 1; pins 2/3 are released. Use synchronized
inputs, a nonzero period H >= 8 system clocks, width 8, MSB first and count 1.
Timing checks use H as a minimum interval, not a claim of a particular external
bit rate or pad compliance. Protocol reference: NXP
[UM10204 Rev. 7.0](https://www.nxp.com/docs/en/user-guide/UM10204.pdf),
sections 3.1.4, 3.1.6, 3.1.9 and 3.1.10 (START/STOP, ACK, stretching and combined
formats). Electrical, arbitration and physical timing requirements remain open.

## Host contract

| Token(s) | Effect | Response |
|---|---|---|
| `3` | START from idle, or repeated START inside a transaction | None |
| `0, byte` | Eight MSB-first data clocks, then release SDA for ninth clock | Status byte, sampled data byte |
| `2` | STOP, then idle qualification and SAFE | None |

Status is `((sampled_byte << 1) & 0xfe) | nack`. The second response contains all
eight sampled data bits. For a write, it echoes the transmitted byte and the
target supplies ACK/NACK. To read, transfer `0xff`: the controller releases all
eight data bits and NACKs the ninth clock. Thus `nack=1` on the read is expected.

Start with token 3. Wait for **both** responses before deciding the next byte or
control token. On a write-address, prefix-byte or read-address NACK, explicitly
send token 2. The compact program **does not automatically STOP on NACK**.
After the single read, send token 2. Read continuation with ACK is unsupported.
Other command values or out-of-order traffic are outside the contract.

Example: address 0x50, register 0x10:

```
3, 0, 0xa0       START + write address; await two responses
0, 0x10          write register; await two responses
3, 0, 0xa1       repeated START + read address; await two responses
0, 0xff          receive one byte, NACK; await two responses
2                STOP
```

[CombinedReadSession](../../tools/host/i2c_combined1.py) implements this ordering.
`peek_token()` is stable through FIFO retries; call `accept_token()` only when
the FIFO accepts it. Feed responses to `accept_response()`. `done` means STOP
was accepted into the queue, not that the bus completed STOP. `result()` returns
the data integer, or None after a target NACK; `rejected_at` locates that NACK.
The helper performs no I/O and cannot observe physical or lifecycle completion.

## Timing and lifecycle consequences

The initial START command pulls SCL low with SDA released, then qualifies low,
releases/qualifies SCL and pulls SDA low. That initial SCL pulse is outside the
transaction. Repeated START releases SDA while SCL is low, then qualifies high
before pulling SDA low. STOP pulls SDA low while SCL is low, then qualifies high
before releasing it. Neither control transition is a data byte.

Between transfers the program may wait with **SCL high**, including RX-full and
host starvation after the ninth clock. A target ACK can hold SDA low until the
next falling SCL edge. All those waits remain unsafe. When a transfer command
has been consumed but its payload is missing, SCL is held low. Host pauses have
no autonomous deadline; the existing watchdog runs only while update is pending.

SAFE occurs only after STOP and idle qualification. A pending update cannot
capture at repeated START, final read NACK or response delivery. Timeout holds
the unfinished local pins and leaves the peer channel running. Local-reset tests
also reset the artificial target; they do not establish physical bus recovery.

## Validation

Run from the workspace root:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File ./run-i2c-combined1.ps1 -Mutations
```

The runner uses Python and Icarus, requires native success and positive markers
for normal simulations, and requires nonzero exit plus a specific assertion for
each program mutant. Its Icarus PATH excludes OSS CAD Suite runtime DLLs even
when the invoking shell already includes them. The first attempt encountered a
runtime failure with no simulation verdict; it was not counted as a test result.

Python 3.11.6 and Icarus 13 were used locally. Both exhaustive variants pass:

| Storage | Checks | Completed transactions | Repeated STARTs | Read bytes | FIFO responses | Peer UART frames |
|---|---:|---:|---:|---:|---:|---:|
| 32-word latches | 6,496,022 | 634 | 631 | 630 | 5,812 | 12,005 |
| 32-word DFFs | 6,496,022 | 634 | 631 | 630 | 5,812 | 12,005 |

Each run has 2,906 byte transfers and 602,708 clocks where the target holds SCL
low after controller release. Five completed transactions terminate on a target
NACK. Two additional transactions are abandoned by local reset after watchdog
expiry; one has already delivered its read byte. Repeated-START/read/response
totals include those delivered prefixes. There are 1,267 START edges in total.

Coverage includes all 256 read and one-byte-prefix values at H=8 and H=13, all
112 ordinary addresses, prefixes of 1, 2, 3 and 256 bytes, and NACK at the write
address, every position in a three-byte prefix, or the read address. The wire
oracle checks START/repeated START/STOP ordering, data and ACK ownership, all
byte values and timing against resolved pins and the planned transaction.

Lifecycle tests cover a pending update from initial START through repeated START
and complete read responses, host omission of STOP, RX-full blocking a response,
capture after explicit STOP, and two exact system-cycle watchdog cases. The first
holds execution enable low for all 32 clocks after a NACK without STOP. The
second stretches STOP after all responses arrived. ERROR holds local pins while
peer UART continues, then local reset/reload restores operation under the stated
target-reset assumption. The tests use flush policy zero; explicit flush is not
a new coverage claim here.

All six CRC-valid program mutants are assertion-detected: driven-high data,
premature SAFE, broken START preparation, wrong response extraction, forced-low
ninth clock, and skipped SCL-high qualification. The last mutant fails the SCL
high-time assertion before the originally expected response assertion. The
already-running script retained that old expectation and exited nonzero there;
after correcting it, all six mutation cases were rerun with strict native-exit
and assertion checks against the unchanged DFF simulator. Both full positive runs
had passed. This was **positive simulations plus a corrected mutation-phase
rerun**, not a newly executed end-to-end pass of the final runner.

All 12 existing assembler tests and four new host tests pass. The host tests
exercise every ordinary address with every byte value, each NACK position,
retry-stable tokens, malformed responses and a fully sequenced 256-byte prefix.
Unchanged core RTL/model suites were not rerun. Logs and the final evidence
summary are under `build/i2c-combined1/`.

GPT also ran Claude's unchanged `tests/check_program_fit.py` parser/encoder on
this new program: all 32 words match the assembler, depth 16 is rejected, and
the wrong-SAFE-encoding control is detected. Provenance is recorded in
`build/i2c-combined1/independent-fit.json`. That is reuse of an independent
reference, not a claim that Claude has accepted the new transaction behaviour.

The [54-entry source manifest](../../archive/docs/i2c-combined1-sources.sha256) pins the new program,
host helper/tests, generator, runner/bench and underlying prototype. The only
existing source-manifest entry refreshed was the expanded host README, after
checking its previous hash. All 563 prior entries matched before that edit.
Production RTL and assembler implementation remain byte-for-byte unchanged.

## Requested independent follow-up

Claude owns `tests/`, `formal/`, `flow/` and `reports/`; none were edited here.
Please decode this program from resolved SDA/SCL and independently verify:

- One initial START, one repeated START, no intervening STOP, exact write prefix,
  read address, one target byte, controller NACK and one final STOP.
- NACK at each write phase requires a host STOP; no automatic-STOP assumption.
- Two ordered response bytes per transfer; no response for control commands.
- Actual SCL stretching during repeated START and STOP, response/RX/host stalls,
  no update capture before STOP, and peer progress through watchdog expiry.
- Initial SCL activity before START is not decoded as a transaction data bit.
- Program fit is 32 words; the benchmark and complete-chip physical gates still
  need their own evidence. The previous RTL formal results have unchanged source.

Remaining implementation work includes combined multi-byte reads, bus recovery,
the real SPI host interface, physical feasibility and a board demonstration.
