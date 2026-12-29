# Host-paced I2C payload writes

> **28 December 2026.** Historical record. The program has changed since and now has 32 words. Its
> delays are counted in timer periods, so SDA moves at least 400 ns after SCL falls at 20 and
> 60 MHz, where this version gave 50 ns at 20 MHz ([review finding 5](../review-findings.md)).
> Sizes, depths, the meaning of H and timings below are for the earlier version.

29 September 2026. Developer regression and source audit complete.
This extends the [address probe](gpt-i2c-probe-handoff.md)
with a separate, exactly **32-word** write program. It does not fit depth 16.

## Instruction contract for independent review

`SAMPLE pin` encodes as `0xb108 | pin`, with pin 0..3. Only `b108..b10b` are
newly legal; `b10c` and the remaining reserved neighbours still trap.
The instruction waits for `input_ready_i`, then replaces the entire accumulator
with the addressed `input_levels_i` bit, zero-extended to 32 bits. Retirement
also requires the normal reset/valid/enable/initialization/fault/PC checks and
`execution_allowed_i`. A blocked or vetoed sample preserves PC and accumulator.
It does not wait for runtime inactivity, launch a transfer, request a queue or
pin effect, change the loop counter, or declare/clear SAFE. Reset and activation
initialization retain priority. The input is the channel's existing synchronized
level, not the asynchronous pad.

This adds decoding and an accumulator-input mux, with **no new state, ports,
protocol-specific controller or channel routing**. Existing encodings retain
their semantics. Model trace schema is now 7, with the same 88/72 input/output
bit layout. Historical area numbers do not measure this revision.

Claude's concurrent report has already identified SAMPLE and derived A1..A3.
The behaviour described there agrees with this intended contract. The report's
section 4s.3 still names the earlier ODBIT RTL digest `a88c2fdbe2bbf815` and
assembler `0695d154d239e35d` when inspected; those identities cannot establish
SAMPLE acceptance. Pin each new result to the actual current sources.

## Program and host contract

[Program](../../programs/i2c_write_proto.asm),
[image generator](../../tools/assembler/generate_i2c_write.py),
[wire bench](../../src/bench/tb_i2c_write.sv),
[runner](../../archive/run-i2c-write.ps1).

Single controller, ordinary seven-bit address 0x08..0x77, write direction only.
Local SDA is pin 0, SCL pin 1; unused pins stay released. Every output drives low
or releases, with external pull-ups represented by resolved `tri1` nets in the
bench. Set synchronized inputs, `period=H>=8`; supplied images use H=8/13.
The program does not use the autonomous transfer engine for ACK sampling.
These are system-clock timing experiments, not a signed-off I2C speed grade.

| Host action / observed response | Next step |
|---|---|
| Begin an idle transaction | Queue `(address << 1)` |
| Response 0 (ACK) | Queue token 0 to request STOP, or token 1 then one payload byte |
| Response 1 (NACK), on address or data | Program generates STOP automatically; no continuation token |
| Following another payload byte | Wait for its response and repeat the same decision |

Do **not** prequeue continuation tokens before the preceding ACK response.
Otherwise an early NACK leaves those tokens to be misread as a new address.
Only tokens 0 and 1 are valid; the program branches on bit 0 and does not validate
the other bits or validate addresses. The host must enforce this framing.
Byte values, including 0 and 1, are unrestricted in the separate payload position.
The program has no transaction-length counter; the host chooses when to stop.

For example, an ACKed write of `12 34` to address `50` (hex) sends `a0`, waits
for ACK, sends `01 12`, waits, sends `01 34`, waits, then sends `00`.
The NACK response at any byte replaces the remaining steps with automatic STOP.
There is one response per transmitted byte, including the address.

**A response is not a completion notification.** PUSH precedes STOP. The host
may have received a prefix even if STOP later fails. No new completion packet or
real SPI host front end is supplied here. Idle/SAFE and lifecycle status must be
handled by the eventual host interface. Host starvation holds SCL low while
waiting for a continuation or payload; RX-full blocks before STOP. With an update
pending these waits can expire the system-clock watchdog. Without an update
pending there is no standalone transaction timeout.

## How 32 words fit

SAMPLE replaces the receive-only launch/wait/capture sequence used by the probe.
The bit loop lowers SCL at its head, shifts the accumulator during SCL high, and
changes SDA only after lowering SCL. A single masked pin write lowers SCL and
releases SDA for the ACK phase. Another lowers both after ACK, preparing either
the next data byte or STOP. These are ordinary generic pin operations.
All high phases qualify actual synchronized SCL, including target stretching.
SAFE occurs only after STOP and bus-free qualification.

The protocol reference remains [NXP UM10204](https://www.nxp.com/docs/en/user-guide/UM10204.pdf):
eight MSB-first data clocks plus ACK, low/release signalling, START/STOP and
stretching. Multi-controller arbitration, reads, repeated START, ten-bit
addressing, bus-clear pulses and electrical/physical timing remain out of scope.

## Verification status

Run `powershell -NoProfile -ExecutionPolicy Bypass -File ./run-i2c-write.ps1 -Mutations`.
Logs and CRC-valid image vectors are in `build/i2c-write/`.

Icarus Verilog 13, Python 3.11.6 and Yosys 0.69+150 were used locally.

| Storage | Checks | Completed transactions | Bytes / responses | Peer UART frames |
|---|---:|---:|---:|---:|
| 32-word latches | 1,841,176 | 127 | 896 / 896 | 3,417 |
| 32-word DFFs | 1,841,176 | 127 | 896 / 896 | 3,417 |

Each run has 128 STARTs: one extra transaction times out after its address ACK.
The byte/response totals include that prefix. Each run observes 165,709 stretched
system clocks while the controller releases SCL.

The wire oracle checks all 112 ordinary addresses with two payload bytes at H=13,
all 256 payload values in a single transaction at both H=8 and H=13, zero-payload
STOP, address NACK, and NACK at data positions 1, 8 and 16. Other scenarios cover:

- Update pending during a stretched data bit, then host continuation and payload
  starvation; no capture until the transaction finishes and the bus is free.
- Four retained responses filling RX, then a fifth blocked PUSH. This is an
  intentional stress host using wire-observed ACKs; the normal host contract
  waits for FIFO responses. No premature STOP or capture occurs under backpressure.
- A system-clock watchdog expiring after an ACK while the host supplies no next
  token. ERROR holds local pins and the peer continues; local reset/reload recovers.
  The target fixture also resets its artificial bus holds during local reset;
  this does not establish recovery of a physically stuck peripheral.

Six CRC-valid program mutants compile and fail the expected assertion: drive
high, declare SAFE inside a byte, send the wrong bit, ignore NACK, sample SCL
instead of SDA, and ignore stretching. Compiler/runtime errors cannot count as
detection. Mutation runs use the 32-word DFF variant after both positive variants.

Regression results on this sequencer revision:

- Assembler: 10 tests, including exact 32-word fit and depth-16 rejection.
- Sequencer: 15 Python tests; 49,152 compared RTL cycles / 98,304 output comparisons;
  all 23 operations retired in each trace; 12 assertion-detected mutations.
- All 65,536 instruction encodings at each depth; all 255 loop counts at each depth.
- UART TX and streaming RX across 32-word latches, 16-word latches and 16-word DFFs,
  including their two and three mutations respectively.
- Four-byte looped SPI across those three variants, including three mutations.
- Original I2C probe across both 32-word variants, including four mutations.
- Yosys connectivity, expected-latch and zero-combinational-cycle checks for the
  full top at 32-word latches, 16-word latches and 16-word DFFs. This is structural
  evidence, not mapped area, timing or routed closure.

The [42-entry source manifest](../../archive/docs/i2c-write-sources.sha256) pins this milestone.
The sequencer SHA-256 is
`551fb8abeaf04168eb5072da399a961789276d5c62f0a91d2dd2cffbfee0d2a1`;
the assembler is
`823ffc2900b6bdc1e1c70f4df9b364f6f2f47bf3eedfea3109d272f89f6d8ffb`.
Eight existing manifests had 34 entries refreshed for the eight intentionally
changed shared source/test files. Those manifests describe the current tree;
their refresh does not rerun or revalidate historical formal/area measurements.
Claude-owned sources, tests, reports and flows were not edited.

## Claude follow-up

- Independently accept SAMPLE readiness, pin selection, zero extension,
  retirement gating and reserved encodings against the contract above.
- Decode write transactions from resolved SDA/SCL, including address/data NACK,
  host pacing, delayed STOP and partial response semantics. Do not use GPT's
  sequencer model as the wire oracle.
- Review the same-edge masked SCL/SDA transitions and actual high/low/setup times.
- Remeasure the whole top including ODBIT and SAMPLE. Latch timing, CMOS5L routing,
  complete host cost and the physical feasibility gates remain open.
- Keep 16-word alternatives available, but mark this supplied write program as
  non-fitting. No instruction-memory depth is selected by these developer tests.
