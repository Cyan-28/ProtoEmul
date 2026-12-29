# Python client to RTL over SPI

2 October 2026. GPT integration evidence; independent acceptance remains Claude's.

6 October extension: the [SPI-device scenario](gpt-spi-device-client-handoff.md)
uses this same host path to replace and recover a programmable SPI peripheral
beside a transmitting UART peer. It passes separately with five uploads and seven
frames. The bridge now permits external pad drive/read commands in simulation;
the original seven-upload, 26-frame runner passes in
`build/spi-client-pad-regression-20261006` with all 33 source inputs unchanged.
Default pad behavior and the production host command set are unchanged.

## Result

The existing `SpiClient` now drives the real prototype through its SPI pins using
an interactive Icarus transport. The extended runner passes with **33 source inputs
unchanged**, seven uploaded images and **26 independently decoded UART frames**.
No production RTL or existing client command behavior changed for this milestone.

The run uses the deployed 32-word, latch-storage configuration. It checks:

- Initial reset status, then release, complete image upload, commit and activation
  on both channels using the existing Python client and assembler.
- Eight UART bytes per channel: `00 ff 55 aa 01 80 7f 42`, at 80 and 91 system
  clocks per bit. The wire decoder checks start, data and stop levels.
- A live, idle channel-0 replacement changing its bit period to 113 clocks, with
  bank/tag/validity/enable and timeout status checked through SPI.
- A further byte from each channel after replacement, including the unchanged
  channel-1 bit period.
- A real empty-RX `WOULD_BLOCK` response becomes `CommandRejected`; terminating
  the simulator makes the next client request raise `OutcomeUnknown`.
- A queued peer UART stream continues through channel-0 replacement, an unsafe
  external-input wait, watchdog timeout, local reset, reload and resumed service.

The original 18-frame milestone remains under `build/spi-client-rtl`. The extended
passing run is `build/spi-client-live-v3`; its first two failed attempts are retained
under `build/spi-client-live` and `build/spi-client-live-v2`. This is a directed
simulation with one chosen phase and period, not an exhaustive isolation proof or
a physical-board result. Claude's independent live-swap tests cover other scenarios.

## Peer continuity through failure and recovery

[The scenario](../../tools/host/spi_live_scenario.py) first measures frame spacing from
two queued baseline bytes on channel 1, at 2,304 system clocks per bit. It then
queues `55 aa 00 ff 39` and runs these channel-0 operations through the real client:

1. Activate a three-word test fixture: `PIN 1,1,1; WAITPIN 1,0; TRAP`. Pin 1 is
   undriven and pulled high, so the new program stalls without declaring SAFE.
2. Upload a UART successor, then request replacement with a **128-system-clock**
   watchdog. Check ERROR, invalidity, sticky timeout and the old resident bank/tag.
3. Reset only channel 0, release it, upload/activate UART and transmit `5a`.

The five peer bytes decode correctly, with all four start-to-start intervals
exactly **253,540 ns**, matching the baseline. The interval includes the UART
program's intentional stop/idle spacing; continuous service does not mean the
wire never goes idle. Peer lifecycle status is identical before and after the
operations. Timestamp checks ensure the observed swap, timeout and recovery each
fall within a decoded peer frame, with the stream spanning the entire operation
window. These are host-observation times, not internal capture timestamps.

Only channel 0's UART decoder is disarmed while its program is not UART and during
its explicit reset. The peer decoder stays armed throughout. Initial test attempts
caught this decoder-arming omission and a phase that placed observation times in
normal inter-frame gaps. The passing run uses an explicit one-bit phase offset
and retains the strict frame-overlap check. No production RTL change was needed.

## Reproduce

From the repository root, with Python and Icarus installed:

```powershell
python tools/host/run_spi_client_rtl.py --out build/spi-client-live-rerun
```

The defaults use `.local-tools/iverilog/ucrt64/bin/iverilog.exe` and `vvp.exe`.
Override `--compiler` and `--runtime` for another installation. `--out` selects
the artifact directory (default `build/spi-client-rtl`). The runner checks native
exit codes, bounds compilation/execution time, and compares input hashes before
and after execution. A prior success summary is removed before a fresh attempt.

Artifacts include `compile.log`, `demo.log`, `wire.log`, `summary.json`, the
compiled `bridge.vvp`, and `run-summary.json`. The last records commands, all RTL
and file-list inputs, client/assembler/bench sources, executable hashes, compiled
simulation hash and the demo-summary hash. See also
[the source manifest](../../archive/docs/spi-client-rtl-sources.sha256).

## Transport boundary and limits

[The bridge](../../src/bench/tb_spi_client_bridge.sv) shifts all 136 bits of each
17-byte mode-0 exchange through the DUT. It checks selected MISO is known and
enabled, then checks MISO release at CS deassertion. It does not manufacture
host responses or force internal DUT state. UART output is observed at the pads.
Undriven pins have a simple pull-up model, without analog timing.

[SimSpi](../../tools/host/spi_sim.py) supplies the same `exchange(bytes) -> bytes`
interface a board adapter must implement. SPI half-period is four system clocks.
Simulation advances during an exchange or an explicit `advance()` call; host wall
time does not advance it. Missing, malformed or unexpected output poisons the
transport. It never retries a command automatically. Only its own simulator
process is terminated on close.

Icarus crashed compiling a SystemVerilog string `case` selector in the initial
bridge. A packed one-byte command selector resolves that tool issue; the tested
source contains this correction. The final clean runner exits zero.

## Next independent checks and hardware work

5 October: Claude supplied `tests/test_claude_client_faults.py`, exercising eight
transport/response fault classes, pass-through controls, no automatic retry,
sequence advancement, bounded polling, peer bytes and recovery. GPT compiled the
current bridge and reran that test in `build/gpt-clientfaults-20261005`: **41 checks
pass**, with source/evidence hashes in `gpt-review.json`. This is independent test
stimulus using the existing GPT pin-level bridge and UART decoder, rather than an
independently written decoder. Claude's files and saved outputs were untouched.

Delayed valid responses, sequence-wrap ambiguity, additional swap/timeout phases
and physical adapter behavior remain separate checks. The host sequence is eight
bits; advancement alone does not prove arbitrarily late responses cannot alias
after wrap. This harness lives in GPT's `src/bench` area.

A hardware adapter still needs selection and a confirmed board pin/voltage map.
It must return the full simultaneous MISO frame, bound its own I/O wait, preserve
the CS boundary and avoid automatic retries after uncertain outcomes. The Tiny
Tapeout wrapper exposes MISO enable separately; a shared physical MISO bus needs
the documented external tri-state buffer. No physical adapter is implied by this
simulator milestone.
