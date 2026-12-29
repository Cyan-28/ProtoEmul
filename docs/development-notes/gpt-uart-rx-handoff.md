# UART receive framing and recovery handoff

25 September 2026. **Fixed 8N1 UART reception now passes developer simulation**:
external pin input, start validation, eight data samples, stop validation and
complete-byte delivery through the real RX FIFO. A separate UART TX/RX pair runs
through the main receiver's commits, failures and local resets.

`src/demo/pe_uart_rx_demo.v` joins the existing input synchronizer, EDGE, DIV,
CNT, SHIFT, SAFE/drain guard and channel queues using a fixed framing controller.
Like the TX demo, it does not execute a program or select a stored image. Activation
completion/failure and image readiness are external test inputs. The actual
loader/bank/activation assembly remains separately tested; connecting receive
framing to the programmable channel is still required.

## 1. Framing and timing contract

The development format is eight bits, LSB first, no parity, one stop bit. The
period B is an integer number of system clocks, with **B >= 8**. Smaller values
report `invalid_baud_o` and cannot arm/start reception. This minimum is a demo
constraint, not a target-silicon maximum baud claim.

An armed receiver offers a launch on a synchronized falling edge. The guard must
accept that complete launch; a stored SAFE boundary can capture instead. Starting
a frame invalidates SAFE and starts the shared-style DIV/CNT/SHIFT resources.

For an accepted launch at edge K, let H = floor(B/2):

| Edge | Action |
|---|---|
| K | Clear RX SHIFT, start DIV and a ten-event CNT |
| K+H | Validate that the start bit is still low; otherwise abort as a false start |
| K+H+B through K+H+8B | Sample data bits 0 through 7 into SHIFT |
| K+H+9B | Check stop high; enqueue the completed byte or report an error/overrun |

All samples use the second synchronizer stage. Timing is relative to the detected
synchronized start, not the raw pad edge. The timer captures its delay/period at
launch; changing `bit_clocks_i` during a frame does not retime it. A changed period
requires idle reacquisition before another frame. `invalid_baud_o` describes the
current setting and does not abort an already accepted frame using its old rate.

Sampling is autonomous once launched, even if instruction execution stops. SAFE
retirement still requires execution enable. A drain can therefore time out with
execution disabled even after autonomous reception becomes quiescent, if no SAFE
has retired. Timeout/capture veto effects on their exact system edge.

The receiver checks one sample per bit, including the stop midpoint; it does not
validate the entire stop interval or implement majority-vote oversampling.
Successful stop validation returns to the armed state, allowing normal back-to-back
frames without a recovery gap.

## 2. Recovery and permitted loss

Cold startup, held activation/release, a false start, a bad stop, a changed baud,
or a start missed while execution was disabled require reacquisition. The receiver
waits for **ten complete bit periods of continuously observed idle high**, then
waits for a fresh synchronized falling edge. It cannot start on an already-low
line. Settling and idle qualification are passive and do not make the channel unsafe.

The qualifier counts N+1 high observations to span N=10*B complete system-clock
intervals. A low observation resets it. With matched 8N1 timing, even an all-ones
payload followed by stop supplies only nine high bit periods; a data transition
inside such a frame cannot satisfy the recovery rule. Tests explicitly exercise
that case and the exact qualification boundary.

**A continuous stream without the recovery gap can remain discarded indefinitely.**
The sender must provide the idle gap when reacquisition is required. The demo
does not infer framing from arbitrary waveforms or another protocol/rate, and
does not promise lossless reception across activation. A rate change also needs
the sender to establish a gap at the new rate. There is no per-frame notification
for traffic ignored while unarmed or held.

A valid stop with no FIFO capacity drops the entire new byte and pulses
`overrun_o`; existing queued bytes remain unchanged. A simultaneous host pop can
provide capacity on the stop-sample edge. The receiver remains aligned/armed after
overrun. False starts and bad stops never enqueue data, and have separate event
pulses. These pulses are development observations, not implemented sticky SPI
status registers or command responses.

RX FIFO contents survive activation by default. Explicit flush policy freezes at
commit and applies once on successful completion; a conflicting host read receives
retry. Failure wins simultaneous completion and cannot flush queued data. Reset
clears this receiver and its queues. Neither the raw input nor this demo drives a
protocol output pin.

## 3. Open-source reproduction and evidence

Sources: [uart-rx-demo.f](../../archive/uart-rx-demo.f).
Exact source/test identities: [uart-rx-sources.sha256](../../archive/docs/uart-rx-sources.sha256).

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File ./run-uart-rx-demo.ps1 `
  -IcarusBin .local-tools/iverilog/ucrt64/bin -RuntimeBin C:/msys64/ucrt64/bin `
  -Mutations
```

Omit `-Mutations` to run only the positive regressions. Mutations use generated
copies under `build/uart-rx-demo/mutations/`; production source is not edited.
Logs are under `build/uart-rx-demo/`. Icarus Verilog 13.0 compiles with
`-g2012 -Wall` without warnings.

| RX FIFO depth | Checks | Main bytes accepted | Peer bytes received | Result |
|---|---:|---:|---:|---|
| 1 | 1,142,350 | 963 | 2,536 | PASS |
| 3 | 486,082 | 964 | 1,075 | PASS |
| 4 | 486,409 | 965 | 1,076 | PASS |

These counts include repeated per-clock assertions, not distinct scenarios or
formal proof obligations. Depth 1 additionally exercises B=8193, whose idle
qualification exceeds 65,535 clocks. All depths exercise B=257 as well.

The main wire generator supplies every byte value at B=8, 9 and 16 without gaps,
eight input phases at B=31, and selected B=31 receiver cases with wire periods
30 and 32. Those mismatch cases establish only the tested combinations, not a
general baud-tolerance guarantee. Further cases cover live divisor changes,
false starts, bad stop/break, execution stalls, missed starts, invalid divisors,
full FIFO drop/exchange, preserve/flush/failure, and reset during reception.

An 85-case sweep moves commit through each system-clock offset across a frame
at B=8. A frame whose start was accepted drains before SAFE capture; early capture
discards the unaccepted frame. Subsequent idle qualification and reception are
checked in every case. A three-system-clock deadline with execution disabled
checks timeout, no partial byte, and sticky ERROR until local reset.

The host-byte scoreboard uses transmitted payloads and FIFO ordering, rather than
reading internal SHIFT state. The peer is driven by the existing real TX demo;
its independent oracle records accepted TX host bytes and compares received host
bytes in order. No private DUT state is referenced by either scoreboard.

Four negative controls fail at explicit assertions: reversed receive bit order,
accepting a bad stop, reducing recovery to one idle bit, and gating sampling with
execution enable. The runner requires successful compilation and the intended
assertion failure, rejecting crashes or missing output as evidence.

Yosys 0.69+150 passes the following structural flow for FIFO depths 1, 3 and 4:

```text
# Read the files listed in uart-rx-demo.f, then:
chparam -set FIFO_DEPTH 4 pe_uart_rx_demo
hierarchy -check -top pe_uart_rx_demo
proc; flatten; opt
check -assert
select -assert-none t:$dlatch t:$adlatch
scc -expect 0
stat
```

All have zero combinational loops and no inferred latches. False-start timer
termination uses `last_event_i`; feeding the same event back into DIV's `stop_i`
would introduce a readiness loop. These checks establish digital structure, not
metastability reliability, physical CDC signoff or routed timing.

## 4. Claude handoff and remaining integration

Independently check wire-to-byte framing, event timing, complete-byte queue
admission, no start without qualification, the missed-start/held recovery rules,
full FIFO exchange, failure/flush ordering, and peer independence. Extend the
open-source runner and manifests to these sources; preserve explicit proof widths,
environment assumptions and reachable covers in any formal result.

The 20-bit idle counter and fixed framing control are demonstration logic. The
final sequencer may express qualification using generic resources; that design
and program-fit evidence remain outstanding. Do not sum this whole demo on top
of `pe_channel` for area: it duplicates existing DIV/CNT/SHIFT/guard/queue/input
resources. Measure any final incremental control/storage cost explicitly.

Existing production primitives, channel assembly, storage benchmark and their
hashes are unchanged. This milestone adds a separately runnable RX demonstration;
it does not establish programmable or simultaneous TX/RX operation within one
channel, real banked UART program execution, host SPI framing, or a passed
target-process area/timing gate. Those remain integration work.
