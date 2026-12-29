# Image-transfer validity and CRC handoff

24 September 2026. Implements per-channel loading progress, streaming CRC,
banked tag/validity and actual reset invalidation. The integration fixture loads
real program words and activates them through the existing controller/store.

**Scope:** this is a generic fixed-length word loader with a development CRC
envelope. The fixture's payload contains program words only. Configuration,
routing and startup fields are not yet banked or serialized, so this is not the
final complete-image format or SPI command protocol. Final serialization and ISA
remain subject to the feasibility gate.

## 1. Interface and transaction rules

`src/pe_image_loader.v` implements one channel. Instantiate one for each channel
with distinct `CHANNEL_ID` values. Each retains independent count, CRC, expected
checksum, target bank, tags and validity during host-command interleaving.

`command_i` and its fields are synchronous requests. The development operation
codes below are module-interface selectors, not an assigned SPI wire protocol.

| Operation | Acceptance condition and effect |
|---|---|
| 0, BEGIN | Unlocked inactive target. Capture target, tag and expected CRC, invalidate target bank, restart count/CRC; may replace an unfinished/ready transfer |
| 1, WORD | Loading that exact bank; next exact index, below fixed image length. Forward write and advance count/CRC only if store accepts |
| 2, FINISH | Every word accepted, CRC matches captured expectation, exact target, and no local store write pending. Mark target bank valid and transfer ready |
| 3, ABORT | Matching unfinished/ready inactive transfer. Clear transfer state and target validity; no memory erasure |

There is exactly one outcome for a request outside channel reset:

- `command_accept_o`: command took effect on this edge.
- `command_retry_o`: valid WORD blocked by store admission, or matching FINISH
  waiting for the final accepted write to complete. No loader state changes.
- `command_reject_o`: malformed/wrong-state/locked request. An unlocked malformed
  stream poisons the pending image; a locked rejection cannot alter metadata.

Short, reordered, skipped, duplicate or overlong transfers require a new BEGIN.
An extra WORD after successful FINISH also invalidates the still-uncommitted image.
Repeated FINISH is not an idempotent acknowledgement replay; the future host
framing/retry design must honor these explicit outcomes or add command identity.

Count and CRC advance from **store acceptance**, not offered host words. The
downstream store must receive `write_valid_o`, index/data and the same local lock.
Its acceptance must mean an actual accepted write to this channel's staging bank.
The fixture connects the real shared store and supplies per-channel pending state.

### Commit ordering and bank identity

`image_ready_o` means the current completed transfer is ready for commit. It is
independent of lock/commit combinationally to avoid feedback through the activation
controller's same-edge lock. Accepted commit consumes transfer readiness while
retaining the bank's resident tag and validity for activation checks.

`resident_tag_o` and `resident_valid_o` select metadata using the **actual active
pointer**. Old active-bank validity may survive promotion, but it cannot create a
new ready transfer. Starting a later BEGIN invalidates only its inactive target.
The active bank cannot receive a load write or be erased by ABORT.

A simultaneous accepted commit wins over a host mutation: the mutation rejects,
and cannot change frozen metadata. Writes/BEGIN/FINISH/ABORT also reject during
drain, activation or sticky ERROR because the controller holds the local lock.
Local reset invalidates both banks, clears transfer progress and checksum state,
and must reset the store/controller together. Peer metadata and progress persist.

Per-channel reset suppresses that loader's command outcomes. The integration
fixture adds explicit rejection for a host request addressed to a reset channel.
The final SPI front end still needs a command-correlated response encoding.

ABORT, a malformed stream or reset need not undo a previously accepted memory
write. Memory can retain partial contents; cleared validity makes them unusable.
The known latch/DFF reset abort-window difference remains harmless only under that
rule. No uniform post-reset memory contents are assumed.

## 2. Development checksum envelope

The current testable envelope is precisely defined so it can be reviewed and
replaced deliberately, not silently mistaken for final host/image serialization:

```text
16-bit initial remainder: CRC_INIT (default 0xffff)
word 0: 0xa100 OR (CHANNEL_ID << 1) OR target_bank
word 1: IMAGE_WORDS, as a 16-bit unsigned value
word 2: 16-bit image tag
words 3 onward: exactly IMAGE_WORDS payload words in increasing index order
```

Process each 16-bit word most-significant bit first. For each incoming bit, XOR it
with the current remainder's bit 15, shift the remainder left one bit, and XOR
`CRC_POLY` when that feedback bit is one. Default polynomial mask is `0x1021`;
there is no reflection or final XOR. Expected CRC is captured at BEGIN and later
changes to the host input cannot retarget the check. The final profile may change
after feasibility; polynomial/initial remainder are parameters.

The channel, target bank, length and tag are covered alongside the payload.
Fixed length and explicit index sequencing establish completeness/order; CRC
provides error detection subject to collisions. It does not authenticate an image,
prove protocol correctness or detect every storage upset after accepted writes.
`FINISH` is a transfer-completion command, **not a stored-image SEAL/readback scan**.

The prefix is computed at BEGIN and a payload word updates CRC on each accepted
write. This creates combinational CRC logic whose mapped area and timing have not
been measured. It may need serialization/sharing when the physical flow runs.

## 3. Reproduction and evidence

Source list: `loader.f`. Hashes: [loader-sources.sha256](../../archive/docs/loader-sources.sha256).

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File ./run-loader-smoke.ps1 `
  -IcarusBin .local-tools/iverilog/ucrt64/bin -RuntimeBin C:/msys64/ucrt64/bin
```

Icarus Verilog 13.0, `-g2012 -Wall`, no compiler warnings:

| Program-store variant | Developer integration result |
|---|---|
| 32-word latches | PASS, 36,979 checks |
| 16-word latches | PASS, 10,405 checks |
| 16-word DFFs | PASS, 10,405 checks |

The fixture connects **two real loaders, the actual private-bank store and two
activation controllers**. Image readiness and resident metadata now come from
loader RTL. SAFE/quiet instruction behavior is stimulus; no sequencer, queues or
pins are included in this particular fixture.

Tests exercise interleaved loading and backpressure, frozen expected CRC/tag,
complete word readback after activation, a live replacement, final-write draining,
short/out-of-order/duplicate/wrong-bank/overlong/interrupted streams, explicit abort,
same-edge commit/abort and locked mutations. They inject every single-bit payload
error at every word position (512 cases for 32 words, 256 for each 16-word run),
and reject wrong checksum/channel/bank/tag associations. A byte-oriented CRC
reference uses a different update formulation from the RTL's bit injection loop.
This is a developer oracle, not independent acceptance.

Local-reset testing now resets **actual loader metadata**, replacing the prior
manual invalidation fixture in this integration path. It resets a partial transfer,
loads and activates the peer while reset is held, rejects stale-memory reuse, then
requires a fresh full transfer for recovery.

Yosys 0.69+150 passes `proc; flatten; opt; check -assert; scc -expect 0` on the
full fixture for all three variants. Intended latches are present in latch
variants; no latches occur in the DFF fixture or standalone loader. Logs are under
`build/loader/`. No physical-area or timing result is claimed.

Three temporary mutants (skip CRC comparison, skip word-index validation, and
advance on retry) all fail explicit regression assertions. Production RTL is
unchanged by mutation testing.

## 4. Accounting and Claude follow-up

Per channel the loader adds CRC and expected-CRC registers, count and transaction
state, two bank tags/valid bits, and admission/comparison/checksum logic. Charge
all of it in the channel/host projection; the fixed storage/SHIFT benchmark is
unchanged and does not include these costs. Complete-image configuration storage
and real host framing still need explicit allowances.

Claude should independently verify:

1. No ready image without exact length, matching CRC and completed local writes.
2. CRC/count change only on an accepted BEGIN/WORD, or reset; retries preserve state.
3. Header identity and accepted payload feed the specified checksum order.
4. Locked/committing metadata cannot mutate; rejected commands have no store write.
5. Local reset invalidates both images without disturbing peer progress/validity.
6. Promotion selects the exact validated program/tag together; old validity alone
   cannot authorize a new commit.

Add this module/fixture and manifest to independent tests, formal and structural
coverage. The next integration work is complete banked configuration/startup
metadata, loader plus runtime in one channel, and the eventual sequencer/host
contracts after physical feasibility is established.
