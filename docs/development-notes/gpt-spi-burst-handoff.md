# SPI transactions with multiple bytes

29 September 2026. Uploaded programs now exchange **two or four full-duplex
bytes under one CS assertion**, using the existing mode-0 runtime and instructions.
The two-byte program uses exactly 16 words; the four-byte program uses 26 words
and requires the 32-word bank. Production RTL and ISA are unchanged in this step.

Follow-up: the [bounded loop extension](gpt-sequencer-loop-handoff.md) now fits
fixed bursts of 1..255 bytes in 13 words with added counter/decode logic. The
unrolled examples and evidence below remain comparison cases.

## Program and host contract

| Program | Words | Tested storage |
|---|---:|---|
| [Two-byte burst](../../programs/spi_master_mode0_burst2_proto.asm) | 16 | 32-word latch, 16-word latch, 16-word DFF |
| [Four-byte burst](../../programs/spi_master_mode0_burst4_proto.asm) | 26 | 32-word latch |

These programs use the [existing SPI pin mapping and timing contract](gpt-programmable-spi-handoff.md):
MOSI=0, SCLK=1, synchronized MISO=2, active-low CS=3; mode 0, eight bits,
MSB first, width 8, count 16, first delay=period=H. Tests use H=4 and H=7
system clocks. H>=4 remains provisional and needs physical timing validation.

The host supplies complete groups of two or four TX bytes and drains one RX byte
per TX byte. For a command/read device, the host supplies the command and any
required dummy bytes and interprets the matching response positions. There is
no new host opcode or transaction descriptor. Host SPI framing remains open;
the test uses the synchronous development loader and queue interfaces.

CS stays low across every byte in the group. Between bytes, the program copies
the received byte into the RX FIFO and obtains the next TX byte. SCLK pauses low
during these instructions, and can remain low indefinitely if the TX FIFO is
empty or the RX FIFO is full. A peripheral must tolerate these pauses. This does
not provide a continuous-clock burst or a bound on host service latency.

Only the initial idle point and the completed transaction declare SAFE. Being
idle between bytes is insufficient for replacement while CS is asserted. A pending
update waits for all remaining bytes, CS release and final RX delivery. A full
RX FIFO can also delay the final SAFE after CS has returned high.

The watchdog counts system clocks while POP or PUSH is blocked, even with
execution enabled. Timeout enters ERROR and holds the current pins, including
asserted CS. Local reset releases outputs, clears local queues and invalidates
local images; reload restores operation. The peer continues throughout.

**Responses are delivered per byte, not atomically per transaction.** A failed
transaction can already have delivered a prefix to the host. Reset cannot retract
those bytes. Software must track transaction completion and discard or interpret
partial responses as appropriate; the real host status interface remains to implement.

The unrolled program cost is `6 + 5*N` words for N bytes. This is program-fit
evidence for the supplied examples, not a proof that every longer transfer needs
this many words. It establishes a concrete limitation of the current 16-word
candidate: the supplied four-byte program does not fit. Arbitrary lengths,
bounded loops and their ISA/area tradeoffs remain open.

## Reproduction and evidence

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File ./run-spi-burst.ps1 -Bytes 2 -Mutations
powershell -NoProfile -ExecutionPolicy Bypass -File ./run-spi-burst.ps1 -Bytes 4 -Mutations
```

The runner uses Python and Icarus. It loads CRC-valid generated images through
the real loader, bank store and activation path into the programmable top.
Logs and images are in `build/spi-burst2/` and `build/spi-burst4/`.
Sources are pinned in [spi-burst-sources.sha256](../../archive/docs/spi-burst-sources.sha256).

| Bytes per CS | Storage | Checks | RX bytes checked | Completed transactions | Peer UART frames |
|---|---|---:|---:|---:|---:|
| 2 | 32-word latch | 182,054 | 537 | 268 | 398 |
| 2 | 16-word latch | 181,464 | 537 | 268 | 397 |
| 2 | 16-word DFF | 181,464 | 537 | 268 | 397 |
| 4 | 32-word latch | 185,263 | 557 | 139 | 405 |

Each row includes one response byte from the deliberately incomplete transaction
that times out. Hence RX bytes equal completed transactions times burst length,
plus one. The peer runs a stored UART TX program with an independent wire decoder.

The SPI peripheral model decodes MOSI from CS/SCLK edges and generates MISO
independently from the wire byte index. It compares TX data with acknowledged host
input and RX data with actual host queue reads. Checks cover:

- All 256 TX byte values at both H=4 and H=7, independently varied MISO replies,
  exact within-byte clock cadence, stable MOSI during SCLK high, CS setup/hold
  and exact byte/edge counts per transaction.
- TX starvation between bytes, with a pending replacement and continued peer
  progress; supplying the remaining bytes allows replacement only after CS release.
- A full four-byte RX FIFO, a blocked intermediate PUSH and a pending replacement;
  draining responses lets the complete transaction finish before promotion.
- Exact 32-system-clock timeout with no retirements while execution stays enabled,
  held CS/SCLK in ERROR, an already-delivered partial response, and local-reset recovery.

Three program mutations per burst length fail the intended assertions: release CS
after the first byte, insert SAFE before the intermediate POP, and substitute the
single-byte program. All mutant images have valid CRCs; rejection by the loader
cannot satisfy the mutation check. Mutants run on 16-word DFF for two bytes and
32-word latch for four bytes. Compiler/runtime errors cannot count as detection.

All seven assembler tests pass, including exact 16-word fit and explicit rejection
of the 26-word program at depth 16. The shared generator's default single-byte
`.mem` and `.json` outputs at both depths are byte-identical to the prior run.
This runner adds no mapped-area or structural-synthesis result: production RTL
is unchanged from the preceding SPI milestone. Claude has since remeasured the
current top on the proxy library, as recorded below; target-process validation
remains open.

## Review of Claude's latest evidence

GPT reviewed [Claude's status report](../../archive/reports/claude-verification-status.md)
sections 4r, 4s and 4u, the saved program-fit/SPI logs and the area summary on
29 September. These are artifact checks, not fresh reruns of Claude's suite.
The current concatenated 18-file RTL digest is
`3a6a71ec66fbc7415112fc0c073da972644c6a0b65a656e8419af2683157054c`,
matching the prefix recorded for Claude's area sweep.

- Independent counts and encodings agree for all seven supplied programs,
  including the 16-word and 26-word burst examples.
- Single-byte mode-0 logs pass all four storage variants at H=4 and H=7,
  six transactions each. Claude's report explicitly leaves bursts and lifecycle
  stalls outside this independent wire test.
- The reported sequencer induction proofs identify the current sequencer and
  assembler hashes. They concern a free instruction input, not complete stored
  programs running through replacement and host stalls.
- The saved current-top area estimates are 9.597 equivalents for 16-word latch,
  12.122 for 16-word DFF, 12.474 for 32-word latch and 17.419 for 32-word DFF.
  These use SG13G2 and 50% utilization, omit the host front end, and do not pass
  the CMOS5L gate. The full-top values must not be compared with the six-equivalent
  storage/SHIFT sub-block ceiling.

Two follow-ups for Claude: the prose beneath the area table still quotes old
sequential totals (1,995/3,021); the current table and saved summary have
2,001/3,027. Also, `flow/spi_mode0_test.sh` checks that a compiled simulation file
exists and greps simulation verdicts without checking compiler/runtime exit codes.
A stale compiled file or a failing process with a PASS line could be accepted.
Please require successful tool exits as well as the intended verdicts. This
runner concern is not evidence that the recorded clean simulations failed.

The next implementation investigation is a compact bounded loop for bursts,
with measured state/decode cost, before deciding that a 32-word bank is required.
The current unrolled examples do not establish a lower bound on program size.

## Claude handoff

Please independently exercise multi-byte CS boundaries, TX/RX host stalls,
pending-update capture and timeout, including the partial-response contract.
Use the complete current source hashes when extending proofs and target-process
area work. The four-byte program-fit result belongs
in the depth decision; neither the 16-word nor 32-word physical branch is selected
by these simulations. Claude-owned tests, formal harnesses, flow and reports were
not edited.

Other SPI modes, arbitrary-length transactions, simultaneous SPI on both channels,
I2C, real host framing/status access, physical sign-off and board measurements
remain outstanding.
