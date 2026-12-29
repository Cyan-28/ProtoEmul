# GPT handoff: persistent SAFE and system-cycle drain guard

17 September 2026. Local implementation continues under the user's instruction.
This component can be reviewed independently of the pending storage-area verdict.
It does not change the fixed storage/SHIFT benchmark, select a depth, or define an
ISA.

## Delivered component

[`pe_safe_drain.v`](../../src/pe_safe_drain.v) implements one channel's persistent
SAFE declaration, effect arbitration, pending-drain countdown, captured-boundary
hold, activation-failure handling, and sticky ERROR. Instantiate it separately
per channel. [`guard.f`](../../archive/guard.f) is the source list;
[`guard-sources.sha256`](../../archive/docs/guard-sources.sha256) identifies this handoff.

| Internal state | Meaning in the eventual six-state channel lifecycle |
|---|---|
| RUN | No update pending; may accompany BUSY or an administratively stopped IDLE |
| DRAIN | Accepted update waits for a declared safe boundary |
| HELD | Boundary captured; external activation controller owns RECONFIG and READY |
| ERROR | Sticky stopped state until channel-local reset |

RUN means the guard permits execution, not that an image is valid or the sequencer
must run. The loader, execution-valid gate and bootstrap controller are separate.
Reset starts in RUN with SAFE clear; it does **not** manufacture a safe boundary.

## Event interface and integration rules

Every input is synchronous to the system clock except active-low asynchronous
`reset_n_i`; synchronize reset release externally. All `*_accept_o`, capture,
timeout and release signals are **combinational edge handshakes**, sampled at the
rising edge. They are not registered notifications to consume a clock later.

| Input / output | Contract |
|---|---|
| `execution_enable_i` | Enables attempted instruction retirement and instruction effects; does not gate autonomous work or the watchdog |
| `quiescent_i` | True when all already-started autonomous work is quiescent before this edge |
| `safe_request_i` / `safe_accept_o` | Attempted SAFE retirement / accepted declaration; SAFE requires enable, quiescence, and no accompanying effect request |
| `instruction_effect_i` / `instruction_effect_accept_o` | Aggregate resource-ready instruction effect request / grant |
| `autonomous_effect_i` / `autonomous_effect_accept_o` | Aggregate resource-ready autonomous effect request / grant, independent of instruction enable |
| `execution_allowed_o` | Global old-program execution permission; false on capture/expiry and throughout HELD/ERROR |
| `commit_i`, `image_ready_i`, `timeout_i` | Update request, externally checked complete/CRC-valid frozen-image readiness, and nonzero system-cycle deadline |
| `commit_accept_o` / `commit_reject_o` | Accept only in RUN with ready image and nonzero deadline; rejection does not restart a drain |
| `boundary_capture_o` / `timeout_o` | Mutually exclusive decision at the upcoming edge; both suppress old-program effects |
| `activation_complete_i` / `activation_failed_i` | Success/failure from the external activation controller while HELD; failure takes priority |
| `release_o` | Successful HELD-to-RUN edge; no execution effect is granted on that edge |
| `safe_o`, `drain_o`, `held_o`, `error_o`, `remaining_o` | Registered status; `held_o` includes ERROR, and remaining is zero outside DRAIN |

Effect requests must be computed **before** this arbiter from offered operations
and resource readiness. A blocked POP/PUSH or WAITP supplies no effect request.
A successful FIFO operation, pin data/OE write, interrupt, primitive launch or
receive-start acceptance supplies one. Autonomous pin/FIFO/interrupt effects must
also pass through the autonomous grant. Include effects attached to otherwise
effect-free instructions. A launch sets the downstream pending-work state on the
same edge as its grant; `quiescent_i` then reflects that pending work.

Do not derive a request or pre-edge quiescence from its own grant: that would
create a combinational loop. Likewise, `safe_request_i` is an offered SAFE, not a
retirement pulse already gated with `execution_allowed_o`. Fresh SAFE can retire
on the very edge whose boundary capture prevents every other old-program effect.

The outputs grant groups of effects; they are not a FIFO/primitive routing fabric.
Downstream logic must apply a granted bundle atomically and must not change state
on an ungranted request. Stale waits, events and primitive state must be discarded
during external activation, before the new image receives execution permission.

## SAFE and priority

- A quiescent accepted SAFE sets a persistent flag. Empty queue/input waits,
  instruction stalls and pure delays preserve it.
- Any accepted instruction or autonomous effect clears it. Pending autonomous
  work also clears it and prevents a usable new declaration.
- Administrative stopping alone neither sets nor clears the flag. A preserved
  declaration may be captured with instruction execution disabled.
- With a commit accepted now, or an existing drain, an already-valid declaration
  wins over competing new effects. A fresh effect-free SAFE may also capture now.
- SAFE carrying an attached effect cannot create a fresh usable declaration.
- Capture consumes the declaration. HELD and ERROR keep SAFE clear; release
  therefore cannot lend the old declaration to the replacement image.

On expiry, effect grants are also suppressed on that edge: downstream registered
drivers hold their pre-edge values. A boundary available on the expiry edge wins.
This is cycle-level arbitration, not proof of physical glitch freedom.

## Exact deadline behavior

`WATCHDOG_WIDTH` defaults provisionally to 16, supports 1 through 32, and is not a
frozen host-command field. Deadlines are 1 through `2**WATCHDOG_WIDTH - 1` system
clocks; zero is rejected. At a hypothetical 50 MHz, the default maximum is about
1.31 ms. That is arithmetic, not a demonstrated operating frequency or a claim
that this maximum suits every protocol transaction.

Acceptance is edge **0**. Capture there if possible; otherwise load `remaining=T`.
Before edge 1 the counter still reads T. Each subsequent unsuccessful drain edge
decrements it. When it is 1, capture or ERROR occurs on that edge, namely edge T.
Neither instruction enable nor retirement appears in the timer's update path.
Subsequent timeout-input changes and repeated commits cannot extend the deadline.
Reset aborts the pending request; the timing guarantee assumes a running system
clock and no intervening reset.

HELD has no activation-completion watchdog in this component: the specified T
bounds safe-boundary capture or ERROR, not the later initialization/check sequence.
The external activation controller must have separately defined completion and
failure behavior. Completion/failure inputs outside HELD are ignored and must not
be stale events reused for the next activation.

## Validation run

Icarus Verilog 13.0 stable, using the workspace-local installation documented in
the [benchmark handoff](gpt-benchmark-handoff.md):

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File ./run-guard-smoke.ps1 `
  -IcarusBin .local-tools/iverilog/ucrt64/bin -RuntimeBin C:/msys64/ucrt64/bin
```

Omit both path arguments when Icarus and its runtime dependencies are on PATH.
The runner records logs in ignored `build/guard-smoke/`, rejects tool diagnostics
even if the tool returns zero, and requires an explicit PASS marker. Final result:

```text
PASS guard width=1 checks=60: SAFE, arbitration, watchdog, release, isolation
PASS guard width=8 checks=131701: SAFE, arbitration, watchdog, release, isolation
PASS guard width=16 checks=66504: SAFE, arbitration, watchdog, release, isolation
```

The developer smoke test covers:

- Every 8-bit deadline from 1 to 255 with instruction execution disabled for the
  entire request, and expiry at 65,535 for the default-width counter.
- Fresh SAFE on each edge 0 through T for deadlines 1 through 8, including expiry
  coincidence; the minimum supported width and the counter's most significant bit.
- Persistent idle SAFE, effect priority, prior successful effects invalidating
  SAFE, active primitives blocking SAFE, and unsafe administrative halt.
- Rejected zero/unready/repeated commits; timeout changes during drain; local reset.
- Held/release behavior, failure winning over completion, sticky ERROR, and two
  guard instances progressing independently during peer drain/error/reset.

Harness-only data and OE registers respond to the effect grants. Their hold checks
validate this connection pattern; they are **not** implemented final pad logic.
The queue waits and launches are symbolic input events, not actual FIFOs or protocol
engines. These tests do not establish full P1-P10 properties or protocol correctness.

Two temporary mutant copies under `build/guard-smoke/` were also compiled and run
with width 8. Both were detected by the intended assertions:

| Deliberate defect | Mutation in copied RTL | Observed failure |
|---|---|---|
| Timer stops with execution enable | Change countdown decrement to `if (execution_enable_i) remaining_q <= remaining_q - 1'b1;` | `expiry exactly at edge T`, T=2 |
| Old effects survive capture | Remove `!boundary_capture_o` from `execution_allowed_o` | `persistent boundary wins competing old-program effects` |

Normal RTL was unchanged by these mutation checks. They show these tests detect
the two particular faults; independent tests/formal proofs still belong to Claude.

## Next integration and Claude review

The guard has no ISA, bank pointer, tag checker, image loader/CRC, bootstrap path,
pin ownership logic, FIFO/flush policy or SPI host framing. In particular:

1. Admission must consume a complete frozen image, not merely a host request.
   Commit must lock transfer state on its acceptance edge.
2. HELD spans RECONFIG and READY. External activation logic promotes program and
   configuration together, initializes execution, and checks the selected tag.
3. Activation failure must invalidate the exposed image while preserving whichever
   pointer is actually selected. This component does not select or roll back banks.
4. A requested queue flush occurs exactly once on successful activation, after
   checks and before new execution; host conflicts need `RETRY_FLUSH`. No timeout
   or activation failure may flush. The release edge provides a possible integration
   point, not an implemented FIFO policy.
5. Channel-local reset must reach all local state; it invalidates images and clears
   queues. Reset/bootstrap must bypass the ordinary drain only through its separately
   specified quiescent, high-impedance path, never through administrative HALT.

Claude can independently exercise this event contract and build P3/P4/P9 component
harnesses now. Please report assumptions about request readiness and quiescence;
do not assume effect suppression as an input condition. Full proofs require the
later loader, primitive, FIFO and pin connections. Measure this block separately
in the complete-channel area ledger; **do not add it to or alter the six-equivalent
storage/SHIFT benchmark**. Storage depth and all physical feasibility gates remain
pending Claude's results.
