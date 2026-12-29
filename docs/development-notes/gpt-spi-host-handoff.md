# GPT handoff: first SPI host integration

1 October 2026. Developer simulation and synthesis; no board programming.

**2 October extension:** [lifecycle status and atomic recovery admission](gpt-spi-host-lifecycle-handoff.md)
adds STATUS page 1, COMMIT_ENABLE, a host client and SPI-driven bus recovery.
The original results below are historical. The newer handoff also records Claude's
whole-counter equivalence result, superseding the earlier partition-only finding.

## Outcome and review context

The new [pin-level top](../../src/prototype/pe_spi_programmable_proto.v) connects a
[SPI transport](../../src/prototype/pe_spi_transport.v) and
[command decoder](../../src/prototype/pe_spi_host.v) to the unchanged two-channel
programmable core. It can reset/enable channels, load CRC-checked images, commit
updates, inspect lifecycle status, and access TX/RX queues. Existing development
ports and all previous source-manifest entries remain unchanged.

Claude updated its report at 17:44 on 1 October while this work was running.
The earlier independent multi-read and combined-read wire results and corrected
native simulator exit checks stand; they do not yet accept this new host path
or the bus-clear wire behaviour. The new section 4w runs EQY strategies directly
without `make`, comparing `pe_cnt` RTL with a generic synthesized netlist.

GPT inspected the actual status files: 12 of 13 partitions have a PASS strategy;
`remaining_q` has SAT UNKNOWN and PDR FAIL. `active_q` also has conflicting SAT
PASS/PDR FAIL. The report correctly declines to claim complete equivalence.
Its stronger sentence about proving every output's behaviour needs qualification:
for example, `pe_cnt.remaining_o.0.json` makes `remaining_q[0]` a matched input
cut point. That output partition's PASS assumes matching internal state; it
does not discharge the unresolved counter-state equivalence. Claude should
reconcile the strategy disagreement and reset/initial-state assumptions before
promoting these results to a complete netlist claim. No RTL defect is inferred
from the current inconclusive evidence, and the mapped-netlist case remains open.

This is a **provisional host protocol**, with explicit remaining work below.
The new simulation sends SPI pins into real storage, CRC loading, activation,
sequencers and queues. Its uploaded program is a four-instruction FIFO echo
fixture (`SAFE; POP; PUSH; JMP 0`), not a UART wire demonstration.

## Wire contract

- Mode 0, MSB first; SCK idle low. One command per CS selection.
- SCK high and low each last at least **four system-clock periods**. CS setup
  before the first rise, hold after the last fall, and inactive interval each
  last at least four periods. Thus the provisional SCK ceiling is `clk_i / 8`.
  These are functional sampling assumptions, not post-route timing guarantees.
- All internal state uses the system clock. CS, SCK and MOSI each have two
  synchronization stages; detected SCK edges drive the transport. Synchronizers
  are marked `async_reg`; physical CDC placement and I/O timing remain to check.
- Exactly **17 bytes** under one selection: eight request bytes, one ignored
  turnaround byte, eight response bytes. Host MOSI after the request is ignored.
  MISO is zero before the response and after its last bit; extra clocks are
  ignored and cannot issue a second command. CS must rise between commands.
- MISO data changes following a synchronized falling edge. `host_miso_oe_o`
  uses raw CS and global reset for immediate deselection. The board/pad wrapper
  must implement the actual tri-state output; this top exports data and enable.
- Reset holds **both channels in local reset with execution disabled**. Release
  each through CONTROL. After global reset, deselect CS before a new exchange.

| Bytes | Request | Response |
|---|---|---|
| 0 | `A5` | `5A` |
| 1 | Host identifier, 0..255 | Same identifier |
| 2 | Opcode | Result code |
| 3 | Selector | Same opcode |
| 4..7 | 32-bit argument, most significant byte first | 32-bit result payload, same order |

The response occupies received bytes **9..16** of the complete exchange. Selector
bit 0 is channel; bit 1 is bank for loader commands only. All other selector
bits must be zero. Reserved argument bits must also be zero. An invalid magic,
opcode, selector or argument produces BAD_COMMAND with **no core offer**.

The **64th synchronized request bit** commits the command to execution. The
following system edge resolves its offer and snapshots the response, including
RX data on its accepted dequeue edge. An incomplete request has no effect. A
complete request executes even if the host abandons the turnaround/response.
Identifier echo provides correlation, **not deduplication**. A lost or malformed
response leaves the operation's outcome uncertain; do not blindly repeat a
write, read, reset or commit. A later status read cannot reconstruct a lost RX
byte. There is no response replay cache or SPI-frame CRC in this version; image
CRC still protects the existing image envelope and payload.

## Commands and results

| Opcode | Name | Argument | Successful payload |
|---|---|---|---|
| `00` | STATUS | Zero | Snapshot described below |
| `01` | CONTROL | `0`: assert local reset; `1`: release, disabled; `3`: release, enabled | Zero |
| `10` | BEGIN | `[31:16]` image tag, `[15:0]` expected CRC | Zero |
| `11` | WORD | `[23:16]` word index, `[15:0]` word; index `< DEPTH+4` | Zero |
| `12` | FINISH | Zero | Zero |
| `13` | ABORT | Zero | Zero |
| `20` | COMMIT | `[17:16]` frozen flush policy; `[15:0]` nonzero system-cycle watchdog | Zero |
| `30` | TX | `[7:0]` byte | Zero |
| `31` | RX | Zero | `[7:0]` dequeued byte |

BEGIN/WORD/FINISH/ABORT retain the loader's bank, sequential-index and CRC rules.
The selector packs bank/channel differently from the CRC identity word: selector
is `(bank << 1) | channel`; CRC identity remains `A100 | (channel << 1) | bank`.
Malformed unlocked loader *transactions* may invalidate staging state according
to the existing loader contract. BAD_COMMAND is rejected before reaching it.

COMMIT OK acknowledges **admission**, not completed activation. Flush bit 0
selects TX, bit 1 RX; zero preserves both. Completion can be polled as the expected
bank becoming active and valid without ERROR. The core performs its resident-tag
check internally. Neither the resident tag nor detailed activation phase is
currently exported by this host status profile.

| Result | Meaning |
|---|---|
| `00` OK | Command accepted; RX payload is valid only here |
| `01` BAD_COMMAND | Malformed wire command; no core operation |
| `02` REJECTED | Loader or commit rejected the operation |
| `03` RETRY_FLUSH | Same-edge flush vetoed this queue access; no enqueue/dequeue |
| `04` WOULD_BLOCK | TX full or RX empty; no enqueue/dequeue |
| `05` RETRY_LOAD | Loader/store temporarily cannot accept; no word/finish acceptance |
| `06` CHANNEL_RESET | Selected channel is held in reset; no operation |

Every non-OK result has zero payload. Only the three explicit retry results
establish that retrying that operation is appropriate; the host must still
choose when. STATUS and CONTROL remain available while a channel is reset.

STATUS bits: 0 reset released, 1 execution enabled, 2 active bank, 3 image ready,
4 active valid, 5 ERROR, 6 sequencer fault, 7 RX overflow, 8 runtime active,
14:9 PC, 17:15 TX count. Bits 31:18 are zero. This is an operation-edge snapshot,
so state may change while its response shifts out. RX occupancy, sticky timeout
cause and resident tag are **not exposed yet**; RX emptiness is currently learned
by an explicit WOULD_BLOCK. The architecture's full queue-status requirement
therefore remains open.

The [Python codec](../../tools/host/spi_host.py) builds and validates these frames,
checks identifier/opcode correlation and reserved response bits, and identifies
explicit retry results. It performs no device I/O and no automatic retries.

## Validation and reproducibility

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File ./run-spi-host.ps1 -Mutations
powershell -NoProfile -ExecutionPolicy Bypass -File ./run-spi-host-synth.ps1 -MapProxy
```

**Both complete commands exited zero.** The final functional run includes all
four positive storage variants, the queue collision bench, Python codec tests
and all five strict negative controls in one invocation. Its source hash check
also passes. A separate earlier mutation-only probe is labelled as such and is
not substituted for that full run.

The functional runner checks native exit codes and positive markers. Negative
controls require a nonzero simulator exit and their specific assertion, excluding
tool errors. It tests all four depth/storage combinations. The separate flush
bench uses the real transport, decoder and two real channel queues, with the
bench supplying commit and activation-success events to arrange exact collisions.
It does not claim full-core collision coverage for that narrow system edge.

Coverage includes every incomplete request length (0..63 bits), bad headers and
arguments, overclocking, response abort after a complete request, repeated host
identifiers, full TX/empty RX, bad image CRC, disabled bootstrap, all 256 bytes
across both channels at three legal clock rates and varying phase, an unsafe
RX-full watchdog expiry with execution disabled, and peer service after timeout
and local reset. Global reset is also asserted during a partial request.

Flush checks distinguish both retry directions, zero failed read payload,
unaffected queues on the same edge, frozen policy, peer preservation and no
second application without a new commit. Loader retry/accept/reject response
mapping uses controlled acknowledgements in that bench; actual CRC/load/commit
behaviour is covered by the full top. Five RTL mutants target premature command
issue, falsely acknowledging a flush, wrong-channel RX data, accepting bad magic,
and issuing a second command at the response tail.

| Storage | Checks | Complete response exchanges | Complete requests, including one abandoned response |
|---|---:|---:|---:|
| 16-word DFFs | 93,275 | 646 | 647 |
| 16-word latches | 93,275 | 646 | 647 |
| 32-word DFFs | 102,235 | 710 | 711 |
| 32-word latches | 102,235 | 710 | 711 |

The queue collision bench passes 20 checks over 16 exchanges; all three Python
codec tests pass, including all byte values and malformed/uncertain responses.

Development failures were bench/tool assumptions: CRC identity confused the
wire selector order, the first watchdog fixture retained a valid SAFE boundary,
and the synthesis script initially counted configuration words as latches.
The mutation runner also initially used PowerShell's reserved `Host` variable;
it now uses a task-specific name and records source hashes and run mode. These
were corrected before the final complete runs. The initial mapping script
also stopped on a Windows ABC temporary-file cleanup message; the final flow
uses `synth -noabc` followed by explicit library mapping and checks native exit.

Logs, generated synthesis scripts and input hashes are under `build/spi-host/`.
The final run results are recorded in `build/spi-host/summary.json`. Delivered
sources are pinned by [spi-host-sources.sha256](../../archive/docs/spi-host-sources.sha256).

## Area and acceptance boundary

The synthesis runner checks all four complete-top variants for connectivity,
zero combinational loops and exactly the expected program latches. Mapping uses
the local SG13G2 liberty, **a proxy for a different process**, with post-map
connectivity/loop checks. It measures the transport, decoder and whole 32-word
latch top. Standalone host component areas do not form an exact area delta after
whole-top optimization, nor do they represent all shared host/store logic.

| Measured scope | Mapped proxy cell area (square micrometres) | Nominal tile equivalents at 50% utilization |
|---|---:|---:|
| SPI transport alone | 10,873.0944 | 0.725 |
| Command decoder alone | 1,874.2374 | 0.125 |
| Whole 32-word latch top, including SPI | 201,425.4648 | 13.428 |

The conversion is `cell area / (0.50 * 30,000)`, with utilization fixed before
measurement. All functional cells map to the proxy library; `$scopeinfo` entries
in Yosys statistics are hierarchy metadata. The standalone host sum is about
0.850 equivalents. The whole-top number is inside the 20-equivalent **proxy**
envelope, with remaining status/driver-facing hardware still to be budgeted.

No timing, routing, CDC reliability, target-process feasibility or board electrical
result is established. The final status/profile and complete host service need
their own area allowance. The six-equivalent storage benchmark and existing
`C <= 8`, `H <= 4`, `2C+H <= 20` plus four routing-reserve gates still apply.

## Next work and Claude handoff

GPT: add RX occupancy and remaining lifecycle observability, connect image/session
helpers into a host driver, and demonstrate UART and bus recovery through this
pin-level host. The recovery watchdog starts at COMMIT acceptance; SPI turnaround,
response, CS gaps and the subsequent CONTROL request all consume its budget
before the execution-enable write arrives. Do not reuse the short synchronous
bench budget without accounting for these host clocks. The existing 16-bit
watchdog permits at most 65,535 system clocks, so a slow SPI link or a long
adapter/software gap can make that two-command sequence infeasible. The next
integration should evaluate an atomic commit-and-enable operation instead of
assuming a host round trip always fits. Complete I2C multi-byte
combined reads and target reset/power control remain separate work.

Claude: independently review framing/commit point, bit and byte order, sampling
assumptions and MISO timing; verify that malformed/partial frames cannot cause
effects and that full frames cause at most one; prove command-result correlation
and retry/queue isolation; add full-core flush collision, stopped-SCK and reset
cases; measure the whole new top and remaining shared logic in the physical flow.
Also qualify the EQY output-partition claims and resolve the state-partition
strategy disagreement noted above; do not count a cut-point output PASS as
whole-counter equivalence while its state dependency remains unresolved.
Keep board testing gated on confirmed board pins, clock and I/O voltages.
