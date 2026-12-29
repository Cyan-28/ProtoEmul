# GPT handoff: channel queues, activation flush, storage reset correction

24 September 2026. Ready for Claude's independent checks. Sources are identified
by [`queues-sources.sha256`](../../archive/docs/queues-sources.sha256). This adds local RTL and tests;
it does not select a storage depth or establish physical fit.

## 1. Delivered scope

- [`pe_fifo.v`](../../src/pe_fifo.v): parameterized synchronous FIFO, asynchronous
  head read, explicit acceptance, count/empty/full status, local reset and flush.
- [`pe_channel_queues.v`](../../src/pe_channel_queues.v): one channel's byte-wide TX
  and RX queues, program-effect gating, frozen flush policy, and host outcomes.
- [`queues.f`](../../archive/queues.f): synthesis/simulation source list. These blocks stay
  **outside** the unchanged four-bank/control/one-SHIFT benchmark boundary.
- Developer scoreboard and an actual guard/queue connection test in `src/bench/`.
  Independent acceptance tests remain Claude's responsibility.

`DEPTH=4` bytes per queue is a provisional development default, not a final image
or host-ABI decision. The FIFO supports positive depths, including non-powers of
two; `ADDR_WIDTH` must equal max(1, ceil(log2(DEPTH))). TX and RX share the depth
parameter in this wrapper. At depth four the RTL describes 64 payload bits, 14
pointer/count bits and three pending-policy bits before synthesis optimization.
Add the actual measured queue cost once per channel to the complete-channel ledger.

## 2. FIFO edge contract

Inputs are synchronous to the system clock. Reset asserts asynchronously and its
release must be synchronized externally. Acceptance and read data are sampled
**at the rising edge**, not after their combinational recomputation on that edge.

| Situation | Result |
|---|---|
| Empty, simultaneous push and pop | Push accepted; pop rejected. No empty bypass |
| Full, simultaneous push and pop | Both accepted; consumer receives the old head and producer appends the new tail |
| Full without accepted pop | Push blocked |
| Flush | Both operations rejected and pointers/count cleared |
| Reset | No operations accepted; pointers/count cleared |

Memory words are not reset or cleared on flush. Count and pointers make old words
inaccessible. The generic FIFO's `head_o` is valid while nonempty; the channel
wrapper further masks read outputs to zero unless the corresponding pop is accepted.
A FIFO transfer removes/appends one byte per accepted edge. A request left asserted
for multiple eligible edges performs multiple transfers; the future host frontend
must retire each command exactly once.

## 3. Host/program admission

TX has a host producer and program consumer; RX has a program producer and host
consumer. Program inputs are offered requests. `program_tx_ready_o` and
`program_rx_ready_o` report resource availability **before** the SAFE arbiter's
permission. `program_allow_i` is the arbiter's final effect grant.

The guard/queue test uses this connection:

```verilog
instruction_effect = (program_tx_pop && program_tx_ready) ||
                     (program_rx_push && program_rx_ready);
// guard.instruction_effect_accept_o -> queues.program_allow_i
// guard.commit_accept_o            -> queues.commit_accept_i
// guard.release_o                  -> queues.activation_success_i
// guard.error_o || (guard.held_o && activation_failed)
//                                 -> queues.activation_abort_i
```

Keep requests independent of their grants to avoid combinational loops. TX pop
readiness depends on occupancy; RX push readiness may include a simultaneous host
pop, which does not depend on program permission. The full-channel arbiter must
also include all other instruction/autonomous effects. This connection is a
tested integration pattern, not the final sequencer or autonomous-event wiring.

Correction found during UART integration: use the guard's **registered ERROR**,
not its combinational timeout event, for queue-policy abort. Direct timeout feedback
forms a structural loop through flush/readiness and fresh SAFE arbitration, even
though the relevant lifecycle states are mutually exclusive in simulation. The
guard still suppresses effects and enters ERROR on edge T. Policy pending clears
on edge T+1; sticky ERROR prevents any successful activation or flush meanwhile.
The integration harness and queue source manifest are updated for this connection.

For each host request, outside reset, exactly one outcome is asserted:

| Outcome | Effect |
|---|---|
| `host_*_accept_o` | Exactly one enqueue/dequeue at this edge |
| `host_*_retry_flush_o` | Queue is being flushed; no enqueue/dequeue; retry afterward |
| `host_*_would_block_o` | TX has no room or RX has no data; no transfer |

`host_rx_accept_o` is also the read-payload-valid signal. Rejected reads return
zero with accept low. The frontend must latch the result and payload on this edge
and associate them with the host command. There is **no numeric response encoding,
SPI framing or command-correlated serial response implementation yet**. A silent
drop or premature SPI success would still violate the host contract even though
the queue's retry signal is correct. The host protocol must define how it reports
would-block separately from `RETRY_FLUSH` and malformed commands.

## 4. Frozen activation policy

`commit_accept_i` is an already-admitted commit event, not a raw host request.
`commit_flush_i[0]` selects TX, `[1]` selects RX. Admission freezes both bits and
sets pending. Repeated commit inputs while pending cannot change that policy.

- Pending flush has no effect on ordinary queue traffic. During unsafe drain the
  program may still consume bytes needed to finish its transaction.
- `activation_success_i` must be the successful completion edge **after** resident
  checks, with old execution stopped and before any replacement instruction.
- Success while pending consumes the update once. `activation_consumed_o` reports
  that edge; `flush_applied_o` reports its selected queues. A zero mask preserves
  both queues, including acknowledged host activity during activation.
- Every entry present at a selected flush edge is discarded, including bytes
  accepted after commit. Host accesses to selected queues return retry. The
  unselected queue continues ordinary host service.
- `activation_abort_i` wins a simultaneous success and clears pending policy
  without flushing. Connect it to registered guard ERROR and held activation failure.
- Success with no pending update has no effect. Holding success after consumption
  cannot flush again. Inputs must represent the current transaction; stale success
  must not be allowed to acknowledge a later commit.
- Local reset clears only this instance's queues and pending policy. Activation
  initialization must not reuse the queue reset signal.

The wrapper does not itself force `program_allow_i` low on a preserve-only release:
that is the guard's responsibility, and the integration test checks the connection.
Host data service remains available during hold/error subject to queue admission;
image-bank locking is a separate loader function.

## 5. Validation

Run from the workspace root:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File ./run-queues-smoke.ps1 `
  -IcarusBin .local-tools/iverilog/ucrt64/bin -RuntimeBin C:/msys64/ucrt64/bin
```

Icarus Verilog 13.0 compiled without warnings. All eight scoreboard runs passed:
depths **1, 3, 4, 8**, each with deterministic seeds **1 and 137**, with 5,000 random
cycles per run plus directed tests. The oracle uses ordered byte lists rather
than the RTL's circular pointers. It checks byte order, full/empty exchange rules,
all four flush masks, policy freezing, program grants, all host outcomes, reset,
abort winning success, ignored late success, and no repeated flush.

The actual `pe_safe_drain` + queue integration test also passed all 29 checks:

```text
PASS guard_queues checks=29: safe POP veto, unsafe drain, preserve, flush retry, failures
```

It demonstrates that capture suppresses a resource-ready POP, preserved bytes
reach the replacement, unsafe drain still consumes data, successful flush rejects
same-edge host accesses, a later retry is accepted, and timeout/activation failure
preserve contents. Loader readiness, activation checks and primitive quiescence
are test inputs; real SPI/CRC/protocol engines are not present.

Logs are under ignored `build/queues-smoke/`. The runner checks process exits,
tool-error diagnostics and explicit PASS markers. Tool runtime dependencies are
as recorded in the earlier benchmark handoff. Keep Icarus's MSYS2 runtime separate
from the OSS CAD Suite DLL path, as Claude's tool report explains.

Yosys 0.69+150 also completed this default-depth structural elaboration check with
zero reported problems and no inferred latches:

```text
read_verilog src/pe_fifo.v src/pe_channel_queues.v
hierarchy -check -top pe_channel_queues
proc
check -assert
select -assert-none t:$dlatch t:$adlatch
```

This is not mapped synthesis, formal proof, timing analysis or a physical-area
result. The log is `build/queues-smoke/yosys_check.log`.

## 6. Storage reset correction from Claude's review

Claude's F2 identifies an asynchronous-reset race between closing a transparent
latch write gate and resetting its registered address/data/selection inputs.
GPT changed [`pe_program_store.v`](../../src/pe_program_store.v) so **all four write
payload fields (channel, bank, address, data) are unreset**, while active pointers
and the pending flag retain reset. Pending remains the validity gate. This removes
the reset-driven selector/payload movement; physical timing checks are still needed.

The prior store hash was
`ab8ede61474c612781270825f78388eb4967b6c95f1a3ced664dfacef955651b`.
The current hash is in [`benchmark-sources.sha256`](../../archive/docs/benchmark-sources.sha256).
The [benchmark contract](gpt-benchmark-handoff.md) now explicitly records F1:
a low-phase reset may occur after a latch write but before a DFF write. Loader
invalidation must make all post-reset word contents irrelevant to image validity.

After the fix, GPT reran both its storage smoke tests and Claude's **unchanged**
`tests/tb_claude_storage.sv` on all three variants: all passed without compiler
warnings. The latter logs are in `build/storage-reset-fix/`. This is a GPT rerun
of Claude-authored tests, not a new independent approval. Claude's earlier generic
synthesis results belong to the old hash and need refreshing. No guard RTL changed.

## 7. Requested next checks from Claude

1. Independently verify queue order/counts and the three host outcomes at all
   collision edges; include full exchange and depth-one/non-power-of-two cases.
2. Add P10 component properties for default preservation, frozen policy,
   exactly-once flush, abort priority and no accepted host effect on a retry edge.
3. Extend P9 checks through the real queue/guard connection. Check that denied
   program effects neither move a FIFO nor clear a valid SAFE declaration.
4. Exercise two queue/guard instances under independent local reset, drain,
   activation and host traffic; retain the eventual full-channel P1 obligation.
5. Recheck the storage correction and refresh synthesis against the new source
   manifest. Do not infer latch physical timing from passing event simulation.
6. Keep actual SPI retry responses, complete-image admission, activation/tag
   checks, protocol traces and full-chip physical gates explicitly outstanding.

Claude's owned files were read but not edited. New source manifests use LF line
endings for direct `sha256sum -c` use; the updated benchmark manifest also uses LF.
