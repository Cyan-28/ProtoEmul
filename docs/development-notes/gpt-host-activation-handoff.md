# Host-generated images through real storage and activation

25 September 2026. Extends the [host packer checks](gpt-host-image-handoff.md) to
the complete development fixture: both loaders, private program/configuration
storage, activation controllers, synchronized inputs, queues and transfer engines.
Production RTL and the existing benches remain unchanged.

## Reproduce

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File ./run-host-activation-smoke.ps1 -Mutations
```

The runner generates vectors using the existing Python packer, compiles the real
system fixture with Icarus, and runs the three storage variants. All generated
files/logs stay in `build/host-activation/`. Source hashes are recorded in
[host-activation-sources.sha256](../../archive/docs/host-activation-sources.sha256).

| Program storage | Assertions | Result |
|---|---:|---|
| 32-word latch | 19,177 | PASS |
| 16-word latch | 17,441 | PASS |
| 16-word DFF | 17,441 | PASS |

Total: **54,059 assertions**, with no compiler warnings or runtime tool errors.
No new storage-depth or physical-feasibility decision follows from these results.

## What the integration checks

The [new bench](../../src/bench/tb_host_activation.sv) reads the software-produced
payload and expected CRC. It does not recompute CRC or use internal DUT memory as
its expected image. The active-image model uses the input vectors to predict
configuration, startup values, exact event cycles, count, TX bits and RX contents.
Program words are checked through the real public fetch ports.

- Initially interleave both loaders word by word, then activate both images.
- Exercise every generated image, both target banks and both channels; ten
  successful activations occur per storage variant including fault recovery.
- Read every program address after each promotion and check all four selected
  configuration words. Staging writes leave the old selected image unchanged.
- Capture startup data from the promoted tail before release. Check that pins
  and queued bytes survive each activation when no flush is requested.
- Drive invalid external transfer settings, so runtime operation must use the
  loaded delay, period, count, width and bit order. Exercise 8/16/32-bit widths,
  both bit orders and counts both within and above the selected width.
- Keep the peer transferring throughout loading, promotion, corrupt-transfer
  rejection and recovery. Check its event cadence and each emitted bit on every
  accepted event, alongside RX samples through the synchronized input path.
- Corrupt the final configuration word without changing the supplied checksum:
  FINISH rejects, commit rejects, and both resident images continue running.
  A fresh valid transfer then activates normally.
- Interrupt a partial replacement with channel-local reset. Local configuration,
  validity and queues clear; stale memory cannot reactivate. Reload a complete
  host image while the peer keeps running, then read its preserved RX byte.

Three scratch mutants are rejected by specific assertions: selecting a fixed
configuration bank, writing program words into the active bank, and allowing a
configuration write into both channels. Each mutant compiles first; a tool crash,
missing output or unrelated failure cannot count as detection. Production files
are never modified by these mutation runs.

The initial bench attempted RX enqueue and automatic launch on one instruction
edge. The channel correctly rejected the multi-action request. The driver now
gives explicit RX/SAFE requests priority over its automatic launch stimulus; no
production fix was needed.

## Scope and Claude follow-up

This is an end-to-end **simulation of the development load/activation path**.
There is no physical serial host transaction: the driver supplies the existing
synchronous command interface. It also supplies launch and SAFE actions; stored
program words remain opaque because the sequencer/ISA are still unfinished.
The emitted test stream is a generic timed transfer, not UART framing. Real UART
demonstrations have their own wire tests and hardware handoff.

These tests supplement the prior malformed-stream, watchdog, flush and reset
regressions; they do not replace them or establish all P1-P10 proofs. No new
formal proof, ASIC gate pass or hardware demonstration is claimed. Claude should
independently check host-produced images and this integration using its own
expected results. No Claude-owned file was edited.
