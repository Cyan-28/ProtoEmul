# GPT handoff: working UART TX integration demonstration

24 September 2026. **FIFO-fed 8N1 UART transmission now passes developer simulation.**
This milestone connects the real generic blocks to a registered output and exercises
the safety guard with complete frames. It uses a small fixed framing controller
under `src/demo/`; it is **not** the eventual programmable sequencer or a complete
image-swap implementation. No storage-depth decision or physical-fit claim follows.

## Sources and reproduction

- [`pe_uart_tx_demo.v`](../../src/demo/pe_uart_tx_demo.v): fixed framing demo joining
  queues, guard, DIV, CNT, SHIFT and the registered TX output.
- [`pe_pin_bank.v`](../../src/pe_pin_bank.v): reusable fixed-width local pin registers,
  write masks, hold priority, high-impedance reset and open-drain write handling.
- [`uart-demo.f`](../../archive/uart-demo.f): complete source list.
- [`uart-demo-sources.sha256`](../../archive/docs/uart-demo-sources.sha256): source and test identities.

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File ./run-uart-demo.ps1 `
  -IcarusBin .local-tools/iverilog/ucrt64/bin -RuntimeBin C:/msys64/ucrt64/bin -Trace
```

Omit path arguments when the same Icarus/runtime environment is already on PATH.
`-Trace` additionally writes `build/uart-demo/uart_tx.vcd`, about
10 MB, for GTKWave or another VCD viewer. It is generated evidence in ignored
`build/uart-demo/`, not a source dependency. Logs are in that directory too.

Icarus Verilog 13.0 compiled without warnings and reported:

```text
PASS pin_bank checks=8195: masks, open drain, held data/OE, reset
PASS uart_tx_demo frames=1071 checks=139294: 8N1, all bytes, drain offsets, stalls, preserve/flush, held errors
```

## UART behavior and exact timing

The line is idle high, with one low start bit, eight data bits least-significant
bit first, and one high stop bit. `bit_clocks_i=B` specifies integer system clocks
per bit. DIV captures B at frame launch, so a mid-frame input change cannot alter
that frame. Zero prevents launch without popping the FIFO or clearing SAFE.

| Edge relative to frame launch | Operation |
|---|---|
| 0 | Atomically pop one byte, load SHIFT, start DIV/CNT, register TX low |
| B through 8B | Register data bits 0 through 7; shift after each sampled outgoing bit |
| 9B | Register TX high for the stop bit |
| 10B | Complete the full stop interval; finish DIV and CNT together |
| 10B+1, if instruction execution enabled | Retire SAFE; a pending update can capture here |
| 10B+2, if no update captures and data is queued | Earliest next frame launch |

The two extra idle clocks between frames are deliberate demo-controller overhead,
not part of the bit period. Once launched, bit timing continues while instruction
execution is disabled. SAFE retirement still requires instruction execution, so
a permanently stalled controller may finish its byte and then time out waiting
to declare SAFE. The independent system-cycle watchdog remains active throughout.

`frame_start_o` and `frame_done_o` are edge handshakes, not registered notifications.
The wire checker does not consume them. The host queue interface remains the
synchronous accepted/retry/would-block interface from the queue handoff; no SPI
command transport is implemented here.

## Atomic launch and registered pins

The demo offers a launch only with a nonempty TX FIFO, nonzero B, idle timer and
counter, and its framing controller in WAIT_BYTE. Count ten and SHIFT width/direction
are fixed legal values. The guard's instruction-effect grant drives the FIFO pop,
SHIFT load, DIV/CNT launch and start-bit pin update on the same edge. This is a
validated launch bundle for this demo, not a general image-configured launch arbiter.

The reusable pin bank has a fixed local port width, with no cross-channel address
selector. Reset clears every OE to zero; reset data is a parameter. Accepted masked
writes update both data and OE registers. For selected open-drain pins, written data
is forced to zero and OE explicitly controls pull-low versus release. Mode inputs
do not affect outputs until an accepted write. Hold vetoes all writes, including
mode changes. Reset takes priority over hold.

The demo uses one push-pull TX pin with reset data one and reset OE zero. Its test
environment supplies an external pull-up, so reset resolves to idle high; hardware
without a pull-up must not assume a defined level while high impedance. Initialization
explicitly enables idle-high drive before declaring SAFE. SHIFT's combinational
serial output only feeds the pin register input, never the pad directly.

The pin test covers every four-pin write mask, data pattern and open-drain mask,
including held changes and reset. It checks registered behavior; physical output
skew/glitches, pad characteristics and open-drain timing remain unverified.

## Drain, hold, flush and failure

- An idle persistent SAFE wins over a ready next-byte launch. The byte stays queued.
- A request during a frame permits that frame to finish through its entire stop
  interval, then captures the next SAFE. No next byte starts before capture.
- The guard suppresses all pin effects on capture and expiry edges. Data and OE
  remain registered and held through held activation or sticky ERROR.
- Default completion preserves queued bytes. Explicit TX flush occurs only at
  successful release; a conflicting host enqueue returns retry without acceptance.
- Activation completion/failure and image readiness are **external test inputs**.
  Release resumes the same framing controller. No banks, tags or replacement
  instructions are selected by this demo.
- A short deadline may freeze a partial frame, including TX low. ERROR does not
  promise a completed frame or automatic return to idle. Local reset returns OE
  to zero and clears the local queues/controller.

### Integration correction: use registered ERROR for queue-policy abort

Flattened Yosys analysis found a combinational feedback path in the earlier
guard/queue wiring: timeout fed queue abort/flush, affecting program readiness,
which fed the guard's fresh SAFE and timeout decisions. Simulation passed because
the enabling lifecycle states are mutually exclusive, but the structural loop
was unacceptable.

The corrected connection is:

```verilog
activation_abort = guard_error || (guard_held && activation_failed);
```

`guard_error` is registered. The guard still blocks effects and enters ERROR on
edge T; queued flush policy is cancelled on T+1. No flush can occur in between
because sticky ERROR forbids successful release. The earlier queue integration
test and [handoff](gpt-queues-handoff.md) were corrected and its 29 checks rerun
successfully. Its source manifest changed; queue and guard production RTL did not.

## Evidence and limits

The developer UART checker observes only the resolved TX pin, expected bytes and
expected bit duration. It checks every system-clock sample in the full start,
data and stop intervals and reconstructs bytes at data-bit midpoints. It neither
reads internal DUT state nor uses launch/completion events to decide frame timing.

Coverage includes:

- All 256 byte values at B=1, 2, 7 and 16, exercising FIFO backpressure and byte order.
- Commit offsets 0 through 39 after launch of a B=4 frame, and a SAFE declaration
  exactly coincident with the watchdog deadline after the stop interval.
- Zero-baud launch rejection, changing baud after launch, disabled instruction
  execution during autonomous transmission, idle capture while execution is disabled.
- Queued bytes preserved across hold/release, host access during hold, explicit
  flush and successful retry, timeout-held pins and activation-failure preservation.

Two deliberately defective copies were caught by the wire check: a low stop bit
and reversed data-bit order. They compiled successfully and failed the expected
`UART pin level/bit duration` assertion. Production source was not mutated. Logs
are `build/uart-demo/bad_stop.log` and `build/uart-demo/bad_bit_order.log`.

Yosys 0.69+150 passed the corrected flattened demo check:

```text
read_verilog <all files listed in uart-demo.f>
hierarchy -check -top pe_uart_tx_demo
proc
flatten
opt
check -assert
select -assert-none t:$dlatch t:$adlatch
scc -expect 0
```

It reported zero problems, no inferred latches and zero combinational loops.
See `build/uart-demo/yosys_check.log`. This is structural validation, not mapped
area/timing, formal proof or evidence of physical glitch freedom.

## Claude's next checks and remaining implementation

Claude should independently decode the TX waveform, verify whole stop duration
before SAFE/capture, sweep deadlines and byte values, and check atomic launch and
registered data/OE hold. Include zero baud, same-edge queue readiness/commit,
short-deadline failure and reset. Recheck the registered-error queue-abort wiring
and final flattened dependency graph; simulation alone missed the original loop.

Still missing: the programmable sequencer/ISA and UART program, complete image
loader/CRC/tag checks and activation controller, real SPI host responses, UART RX,
SPI/I2C framing, two-channel integration, independent full-channel proofs and
physical feasibility. Do not substitute this hardwired demo for the planned common
programmable architecture. The fixed storage/SHIFT area benchmark is unchanged.
