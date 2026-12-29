# GPT handoff: SPI lifecycle status and atomic recovery admission

2 October 2026. Local implementation, simulation and proxy synthesis.

## Outcome

The [SPI host](../../src/prototype/pe_spi_host.v) now exposes RX occupancy, resident
image tag, pending update and sticky watchdog timeout status. A new
`COMMIT_ENABLE` command admits an update and enables execution on the same system
edge. This removes the second host round trip from the disabled-recovery sequence.

The extended wire bench loads the actual 27-word I2C bus-clear program through
SPI, bootstraps it while disabled, loads its successor, then starts recovery with
one command. In the successful case SCK stops for 10,000 system clocks after the
request: recovery completes nine pulses and STOP, and the successor activates
before the host clocks out its response. A second case leaves the target stuck;
the deadline expires, the old image is reported invalid, and the peer remains
usable. The successor and peer are FIFO echo fixtures, not UART or I2C data-read
programs in this bench.

This extends the [first host profile](gpt-spi-host-handoff.md). Framing, sampling
assumptions, identifier echo, complete-request commitment, and lost-response
ambiguity are unchanged. Existing valid commands retain their meaning.

## Wire profile additions

### STATUS page 1

Opcode `00`, argument `1`, channel selector with bank bit zero. Argument `0`
retains the original status layout; all other status arguments are BAD_COMMAND.

| Payload bits | Meaning |
|---|---|
| 15:0 | Tag belonging to the currently selected resident bank |
| 18:16 | RX count, 0..4; zero means empty and four means full |
| 19 | Resident bank selector |
| 20 | Active image valid |
| 21 | Channel ERROR |
| 22 | Channel reset released |
| 23 | Execution enabled |
| 24 | Accepted update pending completion or abort |
| 25 | Watchdog timeout seen since local/global reset |
| 31:26 | Zero |

All fields in this page are captured on the **same operation edge**, before
that edge's registered state updates. A tag is not a completion indication by
itself. Poll for the intended bank and tag, active-valid, no ERROR and no pending
update. After failed activation, the reported tag still belongs to the selected
bank; validity determines whether it may execute. There is no tag-reuse or
deduplication protection added here.

The sticky timeout bit is not a live countdown or the current timeout pulse. It
survives later status reads and enable changes; asserting local reset clears only
that channel's bit. Global reset clears both. The existing ERROR policy remains
unchanged. Page 0 retains TX count, PC, runtime and sequencer status. Reads of two
different pages are separate snapshots, not an atomic combined register read.

The core changes are read-only port additions: `pe_channel` exports its existing
resident tag and queue update-pending signal; `pe_programmable_proto` forwards
them and the existing RX count. Loader, activation, FIFO, sequencer, storage,
programs and ISA logic are unchanged.

### COMMIT_ENABLE

Opcode **`21`**, channel selector with bank bit zero. Argument encoding and
result codes are the same as COMMIT (`20`): nonzero 16-bit watchdog in bits 15:0,
TX/RX flush policy in bits 17:16, remaining bits zero.

- The core sees the commit offer with the **old** execution-enable value.
- Only an accepted commit registers execution enable to one for that channel.
  The first newly enabled instruction can execute on the following system edge.
- Rejected, malformed and reset-held requests do not change execution enable.
  The peer's enable is untouched.
- If already enabled, the channel stays enabled. Ordinary COMMIT still leaves
  execution enable unchanged.
- OK reports admission, not eventual activation success. Timeout remains possible
  if the running program cannot reach a safe boundary within the supplied budget.
- Discarding the response does not undo a complete request. Do not automatically
  retry an uncertain result; the identifier is still only an echo.

For recovery, first bootstrap its image with **ordinary COMMIT while disabled**,
then stage the intended successor. Use COMMIT_ENABLE on the successor to arm the
deadline and start the recovery program together. Using COMMIT_ENABLE for the
initial bootstrap would start recovery before its successor watchdog is armed.
This operation bounds the subsequent drain/recovery interval; it does not bound
host setup, image loading or the later activation phases.

The [Python codec](../../tools/host/spi_host.py) adds `Op.COMMIT_ENABLE`, validates
both status pages and supplies `decode_lifecycle()`.

A new [host client](../../tools/host/spi_client.py) accepts a caller-supplied transport
that exchanges exactly 17 bytes under one CS selection. It validates an assembler
source image and device depth before I/O, checks for a released channel/inactive
bank, uploads BEGIN/WORD/FINISH, issues either commit command and polls for the
expected bank/tag/validity. It also supplies control and byte-queue operations.
The client owns its wrapping identifier counter; calls must be serialized.

Explicit negative acknowledgements raise `CommandRejected`, preserving the result
and request. Transport errors and malformed or mismatched responses raise
`OutcomeUnknown`. Neither path retries, resets or aborts a partially loaded image
automatically. Activation ERROR raises `ActivationFailed`; exhausting `max_polls`
raises `TimeoutError` without resetting the channel. Poll count is a host-side
limit, not a wall-clock guarantee: the supplied transport must enforce I/O timeouts.
No adapter is opened or selected. This client has software tests against a fake
transport; it has not driven the RTL simulator or a physical SPI adapter.

Example sequence once a transport is supplied, with both source images for channel
0, recovery in bank 1 and successor in bank 0. `recovery_budget` must cover the
program's execution and permitted target stretching, within 1..65,535 clocks:

```python
client = SpiClient(exchange, depth=32)
client.control(0, released=False)
client.control(0)  # released, execution remains disabled
recovery = client.upload(recovery_source)
client.commit(0, 32)  # bootstrap only; do not enable recovery yet
client.wait_active(0, recovery['bank'], recovery['tag'])
successor = client.upload(successor_source)
client.commit(0, recovery_budget, enable=True)
client.wait_active(0, successor['bank'], successor['tag'])
diagnostic = client.get_byte(0)  # preserved recovery result, before normal traffic
```

The code assumes exclusive host ownership and the supplied recovery program.
It does not reset the target device or infer success from the diagnostic alone.

## Validation

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File ./run-spi-host.ps1 -Mutations
powershell -NoProfile -ExecutionPolicy Bypass -File ./run-spi-host-synth.ps1 -MapProxy
python -m unittest discover -s tools/host -p test_spi_client.py -v
```

Artifacts now go to `build/spi-host-v2/`, preserving the earlier milestone's logs.
The full functional runner uses all 256 byte values and all four depth/storage
variants. It includes the earlier framing, queue, CRC, timeout, reset and flush
checks, plus:

- Resident tag/bank/validity in one status snapshot; RX-full count; sticky timeout
  and its local-reset clearing; pending update observed before timeout.
- Rejected atomic commit while disabled; malformed arguments; reset-held request.
- Atomic activation with a 32-system-clock budget on each channel, followed by
  functional FIFO traffic. A separate SPI enable command would arrive too late.
- Both 32-word storage variants execute the bus-clear success/failure scenarios
  described above. The target releases SDA after the ninth completed falling
  edge on success. The STOP setup rise is excluded from the nine recovery clocks.
- The failed target remains stuck through controller-local reset. Peer FIFO
  service succeeds after either recovery outcome. Continuous peer UART cadence
  is not asserted by this new fixture.

Eight RTL negative controls are required: the previous five host mutants plus
omitted atomic enable, enabling on a rejected commit, and wrong-channel resident
tag selection. Mutant runs use four byte values to reach their targeted failure
sooner; positive runs use all 256. Native simulator failure and the specific
assertion are required. Four Python codec tests cover the extended contract.
Six separate client tests pass: image upload ordering/encoding, pre-I/O validation,
partial-upload transport failure with no retry/cleanup, explicit rejection versus
uncertain response, complete activation-identity checks/error/poll exhaustion, and
identifier wrapping.

The final positive matrix passes with all 256 byte values:

| Program depth | Storage | Checks | Complete response exchanges | Complete requests |
|---|---|---:|---:|---:|
| 16 | DFF | 108,969 | 758 | 759 |
| 16 | Latch | 108,969 | 758 | 759 |
| 32 | DFF | 153,051 | 1,059 | 1,060 |
| 32 | Latch | 153,051 | 1,059 | 1,060 |

The flush collision fixture passes another 20 checks and 16 exchanges, giving
524,060 positive checks in total. Each main variant deliberately completes one
request without reading its response, accounting for the request/exchange gap.
The 32-word rows include the actual recovery program; the 16-word rows exercise
the other host/lifecycle cases. The earlier four-byte development run is not
substituted for these results. Logs and source digests live in
`build/spi-host-v2/`.

The complete runner exits zero: four positive variants, the flush fixture, four
codec tests and all eight assertion-detected mutants. `summary.json` records
`validation_mode: complete runner`, `positive_variants: 4`, `mutations: 8` and
unchanged source hashes across the run. The six client tests pass separately;
`client-summary.json` records their scope and source hashes.

## Synthesis and provenance

The complete synthesis runner exits zero. All four top variants pass connectivity,
expected-latch-count and zero-combinational-loop checks. With the same SG13G2
proxy library and mapping flow as the first host milestone:

| Scope | Mapped proxy cell area, square micrometres | Tile equivalents at fixed 50% utilization |
|---|---:|---:|
| Transport alone, unchanged | 10,873.0944 | 0.725 |
| Host decoder alone | 2,828.5740 | 0.189 |
| Whole 32-word latch top | 202,095.7344 | 13.473 |

The whole-top increase from the previous measurement is 670.2696 square
micrometres, or about 0.045 nominal equivalents. Standalone block areas are not
additive after whole-top optimization. These remain different-process estimates,
with no target timing, routing, CDC or board sign-off.

Before edits, all 704 existing source-manifest entries were checked. Preimages
and their hashes are archived in `build/spi-host-v2/before/` and `baseline.json`.
Existing manifests were refreshed only for ten explicitly changed files after
checking their old hashes and rejecting any unexpected edit. The new
[37-source manifest](../../archive/docs/spi-host-lifecycle-sources.sha256) includes the recovery
generator, its dependencies and the new client/tests. Old numerical results remain
historical; refreshing a source manifest does not rerun those older tests or proofs. Current core changes
are the read-only outputs listed above; prior ISA/model proof results are not
being relabelled as proofs of the new host commands.

## Latest Claude review and next work

Claude's newer report replaces the earlier counter-partition explanation with a
whole-module equivalence check. GPT inspected `pe_cnt_a.log`: all 18 equivalence
nodes are proved. The earlier incomplete partition result is superseded for
this generic-netlist counter comparison. This does not establish mapped-cell,
clocking or full-system equivalence. The report's section 4w still describes eight
blocks while section 9 names 19; Claude should reconcile scope/counts with the
final source-pinned run, including the changed host revision.

GPT's next work is connecting this client to a simulator/adapter transport and a
UART wire demonstration through SPI, followed by broader recovery integration. Combined multi-byte I2C
receive and target reset/power control remain separate extensions.

Claude should independently check both status pages, snapshot coherence at
promotion/timeout, timeout-bit reset isolation, rejected-command enable stability,
the first execution edge after atomic admission, stopped-SCK response retention,
and the complete SPI recovery path. Whole-top physical closure and independent
host/lifecycle proofs remain open. Claude-owned sources and reports were not edited.
