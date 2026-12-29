# Channel-local reset handoff

24 September 2026. Adds reset isolation to the activation integration. Developer
simulation and structural checks pass; independent proof and physical timing
remain outstanding.

## Implementation

`src/pe_program_store_local.v` is the integrated four-bank store. It reuses
`pe_program_bank` and retains the same host-write/promotion timing as the original
store when both local resets are inactive. Its extra input is
`channel_reset_n_i[1:0]`, one active-low reset per channel. Global `reset_n_i`
still resets both channels.

The original `pe_program_store` and the fixed storage/SHIFT benchmark are unchanged.
Keeping that measurement fixture stable means the integrated store has separate
control RTL. The differential regression below checks against drift. Future fixes
to shared write/promotion behavior must consider both implementations.

### Shared payload, independently reset validity

The original shared pending flag cannot simply reset when either channel resets:
that would discard a pending write belonging to the peer. Instead:

- Each channel has its own pending-valid bit and active-bank pointer, reset only
  by that channel's reset or global reset.
- The captured channel, bank, address and data remain shared and **unreset**.
  Only one write is accepted per edge, so the validity bits are one-hot-or-zero.
- Reset immediately closes the affected write gate and clears its validity bit.
  Even a reset pulse entirely between clock edges cancels that pending write;
  releasing reset cannot revive it.
- Reset does not change peer validity, payload, pointer, fetch or admission.
  An already accepted peer write completes on its normal schedule, and new peer
  writes/promotions continue while reset is held.
- A locally reset channel's fetch output is zero, writes explicitly reject, and
  promotions cannot be accepted. Global reset produces no write response.

`write_pending_o` is the OR of the two validity bits. `pending_channel_o` remains
the captured owner and is meaningful only while pending is asserted.

No payload reset was reintroduced: the earlier latch-reset selector/data race
remains avoided. Memory cells are not reset. If reset follows an accepted write,
a latch may already have committed in the low phase while a DFF write still awaits
the next rising edge. Image validity must never depend on uniform post-reset memory
contents.

### Whole-channel wiring and recovery

Use `reset_n_i & channel_reset_n_i[channel]` for that channel's activation guard,
queues, pin registers, runtime primitives/sequencer and future loader/metadata.
The updated activation bench and structural fixture use this wiring for their
implemented blocks. On local reset:

1. Activation returns to reset-only bootstrap; valid/error/pending-flush clear.
2. Only that channel's TX/RX queues empty and its pin OEs release.
3. Only its active-bank pointer returns to zero and pending store write cancels.
4. Its loader must invalidate **both** image banks and transfer progress.
5. A fresh complete image is required before bootstrap can succeed again.

Step 4 is currently a metadata/loader **fixture obligation**, not implemented
loader RTL. The regression explicitly invalidates those fixture values and checks
that an incomplete image is rejected before permitting a newly loaded image.

Subsequent work: [the loader integration](gpt-loader-handoff.md) now implements
this invalidation in actual loader RTL and tests fresh-image recovery with the
real store/controller. The original reset regression above still uses its fixture.

These are reset nets, not asynchronous host-command pulses. The eventual reset
source must provide clean assertion, minimum pulse width and deassertion
synchronized to the system clock. No reset synchronizer or SPI command decoder is
added here. Simulation of between-edge cancellation does not establish physical
reset recovery/removal timing. Global reset is outside the peer-continuity claim.

## Evidence and reproduction

Run the expanded activation regression using open-source Icarus Verilog 13.0:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File ./run-activation-smoke.ps1 `
  -IcarusBin .local-tools/iverilog/ucrt64/bin -RuntimeBin C:/msys64/ucrt64/bin
```

Hashes: [activation-sources.sha256](../../archive/docs/activation-sources.sha256). The runner now
builds three activation variants and six store comparisons; nonzero tool exits,
fatal diagnostics or missing PASS markers fail it. Compile uses `-Wall`, with no
warnings on these runs. Logs are under `build/activation/`.

| Scope | Result |
|---|---|
| Two-controller activation integration | 8,711 checks per variant, all three PASS |
| Store baseline comparison, seed 1 | 10,000 cycles per variant, all three PASS |
| Store baseline comparison, seed 137 | 10,000 cycles per variant, all three PASS |
| Directed store reset/pending races | PASS in all six store runs |
| Flattened Yosys structural checks | PASS for three store variants and integrated fixture |

Variants are 32-word latches, 16-word latches and 16-word DFFs. The 60,000 total
random comparison cycles initialize every word in all four banks before comparing
data, handshakes and pointers at pre-edge, post-edge and low-phase observations.
Traffic includes locks, promotion/write races, invalid addresses at depth 16 and
global resets. This is differential simulation, not formal equivalence.

Directed store checks reset each channel in high and low phases with either
channel owning the pending write. They check short-pulse cancellation, the
technology-specific abort window, prolonged peer traffic, simultaneous resets
and new peer acceptance after cancellation.

Integration checks reset either channel from RUN, DRAIN, PROMOTE, INIT, CHECK,
pre-promotion ERROR and post-promotion ERROR. The peer retains program fetch,
driver data/OE and queued payloads, consumes its queues, and completes a real bank
update while reset remains asserted. The reset channel then bootstraps a freshly
loaded word without disturbing the peer. This is event-level integration, not a
two-UART continuity test or a complete programmable channel.

Yosys 0.69+150 ran `proc; flatten; opt; check -assert; scc -expect 0` on each
store variant and `pe_activation_fixture`. Latches are required in latch variants
and forbidden in the DFF/integration variants. All checks passed. The structural
fixture includes the new store, guard/controller, queues and pins.

Temporary mutants that combine both channel resets, or fail to cancel local
pending validity, both fail explicit reset assertions. Production sources remain
unchanged by mutation tests.

## Physical accounting and Claude follow-up

This store has **two pending-valid bits rather than one** plus local reset
distribution/admission logic. Benchmark hashes remain unchanged, but do not use
the old benchmark's control-cost/proof results as results for this integrated
store. Include its delta and the reset-source circuitry in complete-channel and
shared-host projections; no technology-mapped delta is measured here.

Claude can independently check/prove:

- A local reset cannot alter peer pointer, pending ownership or stored words.
- An affected pending write cannot revive after reset deassertion.
- Peer pending completion and new write acceptance survive every reset phase.
- Pending bits are always one-hot-or-zero and agree with the shared payload owner.
- Promotion exclusion and active-bank protection still hold.
- Controller, FIFO and pin reset isolation holds through all activation phases.

Add the new module to structural and manifest coverage. Latch transparency needs
an appropriate multi-clock model; reset distribution needs STA. Loader
invalidation, runtime initialization, ISA and physical feasibility remain open.
