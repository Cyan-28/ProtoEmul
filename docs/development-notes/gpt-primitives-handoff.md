# GPT handoff: DIV, CNT and EDGE primitives

24 September 2026. These generic primitives extend the existing SHIFT without
choosing an instruction encoding, protocol program or storage depth. Independent
verification and physical measurement remain Claude's work. Sources are identified
by [`primitives-sources.sha256`](../../archive/docs/primitives-sources.sha256).

## Delivered blocks

| Module | Function | Provisional default |
|---|---|---|
| [`pe_div`](../../src/pe_div.v) | First-delay/repeating event timer with pause and backpressure | 16-bit delays |
| [`pe_cnt`](../../src/pe_cnt.v) | Count accepted events and identify the final event | 6-bit count |
| [`pe_edge`](../../src/pe_edge.v) | Observe rising/falling transitions on synchronized inputs | 4 pins |

[`primitives.f`](../../archive/primitives.f) contains these three files. The existing SHIFT
and fixed storage benchmark are unchanged. These primitives are additional costs
in the complete-channel ledger, not additions to the six-equivalent benchmark.
Their parameter defaults are development choices, not frozen host/image fields.

All sequential logic uses the system clock. Outputs called events are synchronous
enable handshakes, **never generated clocks**. Reset asserts asynchronously;
synchronize its release externally. Start acceptance, event acceptance, completion
and edge outputs must be consumed at the rising edge, not sampled afterward.

## DIV: timing contract

Launch requires an idle timer, nonzero `first_delay_i`, and nonzero `period_i` when
`periodic_i` is set. An invalid or busy launch reports `start_reject_o`. Launch
captures delay, period and periodic mode; later changes to those inputs have no
effect. Launch itself emits no event. Start is independent of `enable_i`, allowing
an accepted operation to be armed while timing progression is paused.

For first delay D, launch is edge 0 and the first event becomes eligible on the
D-th subsequent enabled edge. `enable_i=0` freezes the remaining delay and masks
the event. With continuous enable/permission and period P, subsequent accepted
events are P system edges apart. Values of one are valid.

| Condition | Behavior |
|---|---|
| Remaining delay greater than one, enabled | Decrement by one |
| Remaining delay equals one, enabled | Assert `event_valid_o` |
| Event valid but `event_ready_i=0` | Hold at one until permission arrives |
| Event accepted, periodic and not last | Reload the captured period |
| Event accepted, one-shot or `last_event_i=1` | Deliver the event and become inactive |
| `stop_i=1` | Suppress even a due event, cancel the timer, reject a simultaneous start |

Backpressure stretches timing; there is no catch-up burst for missed periods.
The next period starts at the **accepted** event. `last_event_i` is sampled only
when an event is accepted, so it may remain asserted through a stall. It allows
the final bit event to complete while terminating a periodic timer on the same
edge. A stop cancels that event instead. Busy starts do not prevent an existing
timer event from being accepted.

`event_valid_o` can stay high while blocked. With period one and continuous
permission, `event_accept_o` is high on successive edges: each edge is one event.
No output pulse-width assumption should be used in place of that edge contract.
WIDTH supports 1 through 32; the 16-bit default permits delays 1 through 65,535.

## CNT: progress contract

An idle counter accepts nonzero `count_i`, captures it, and becomes active.
An offered event on the launch edge is ignored. Each later `event_i` while active
decrements the count once and asserts `event_accept_o`. Gaps between events leave
the count unchanged. The accepted event with remaining count one asserts `done_o`
and leaves the counter inactive with zero remaining; further idle events cannot
underflow it.

Stop cancels outstanding work, suppresses event/done, and wins over start.
Invalid/busy starts are rejected; a rejected busy start does not suppress a valid
old event. There is no same-edge restart on the final event: wait for the next
edge, when the counter is idle. WIDTH supports 1 through 32; the default six bits
can count 1 through 63 accepted events, including 8/16/32-bit transfers.

## EDGE: observation and rearming

`levels_i` must already be synchronized to the system clock. This module contains
**no synchronizer**, metastability model or pulse stretcher. It compares the
current levels against the last enabled sample and exposes per-pin rising/falling
events for the upcoming sampling edge.

- The first enabled sample after reset establishes history without emitting an
  edge, preventing a false rising event from a pin already high at reset release.
- Disabled sampling emits no events and retains history. Resuming compares with
  the last enabled sample; transitions that occur and reverse between samples are
  not recoverable.
- `rearm_i` captures the current levels without emitting an edge, even when
  sampling is disabled. Rearm wins over ordinary sampling and discards old history.
- Rearming does not flush an upstream synchronizer. Integration must account for
  that pipeline when preparing replacement execution, including UART resynchronization.

Observation alone is not an externally effective operation and need not invalidate
SAFE. Accepting an edge as a receive-start or primitive-launch action must pass
through the guard and clear SAFE. Do not treat a raw edge indication as permission
to start work while HELD or ERROR.

## Tested autonomous transfer connection

The developer integration test connects the real DIV, CNT and existing SHIFT:

```text
one accepted launch -> timer start, counter start, SHIFT TX load / RX clear
timer event_valid   -> offered autonomous bit operation
effect permission AND counter active -> timer event_ready
timer event_accept  -> counter event + SHIFT TX advance / RX sample
counter remaining=1 -> timer last_event
```

The final event shifts/samples the final bit and makes both timer and counter
quiescent on the same edge. Cancellation suppresses the event and stops both.
Do not feed `counter.done_o` into timer `stop_i`: that would cancel the final
event and can create a combinational feedback loop. Use the last-event input.

Full integration must validate the **entire launch bundle** before granting it:
all required blocks idle, legal delays/count/width, and safety arbitration passed.
Blindly feeding a raw request into several blocks could partially launch them if
one rejects it. The test uses known-valid launch settings; a common launch arbiter
and image-config validation remain to implement. SHIFT width and direction must
stay stable throughout a transfer; they are not internally captured by SHIFT.

The integration test uses permission/backpressure stimulus, not the actual SAFE
guard. The eventual guard must see accepted launches and autonomous effects, and
its quiescence input must include timer/counter and any other pending work. An
execution stall must not gate the guard's independent system-cycle watchdog.

This proves neither UART framing nor SPI/I2C edge timing. The next protocol layer
still needs phase selection, sample/advance scheduling, registered pin drivers,
I2C stretch qualification and the sequencer/programs. Loopback serial data in the
test is not a final pad connection.

## Validation and reproduction

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File ./run-primitives-smoke.ps1 `
  -IcarusBin .local-tools/iverilog/ucrt64/bin -RuntimeBin C:/msys64/ucrt64/bin
```

Using Icarus Verilog 13.0, both benches compiled without warnings and passed:

```text
PASS primitives checks=69998: DIV timing/pause, CNT completion, EDGE rearm
PASS autonomous_shift checks=571: six formats, pauses, backpressure, final event, cancellation
```

The primitive test sweeps first/reload periods 1 through 5, holds pauses and due
events under backpressure, checks latched configuration, invalid and busy starts,
one-shot completion, stop priority, a full 65,535-clock delay, all counts 1 through
63 with bubbles, and EDGE first-sample/transition/rearm behavior. The transfer test
covers all six SHIFT width/direction combinations with independent pauses and
permission stalls, final-event completion, stable post-completion data, and cancel
while an event is due. These are GPT developer tests, not independent acceptance.

Logs are in ignored `build/primitives-smoke/`. The runner checks exit status,
explicit tool errors and PASS markers. Its tool paths use the existing Icarus
installation; avoid mixing OSS CAD Suite DLLs into that simulator's runtime path.

Yosys 0.69+150 structural checks also passed for each new default-parameter top:

```text
read_verilog src/pe_div.v src/pe_cnt.v src/pe_edge.v
hierarchy -check -top <pe_div|pe_cnt|pe_edge>
proc
check -assert
select -assert-none t:$dlatch t:$adlatch
```

Each reported zero problems with no inferred latches. Logs are
`build/primitives-smoke/yosys_pe_*.log`. These checks establish neither mapped area
nor timing or formal correctness. Parameter extrema beyond the tested defaults
need additional verification.

## Claude's next checks

- Independently check DIV edge counts, pauses/backpressure, cancellation versus
  last-event completion, period one, zero/busy launches and configuration freezing.
- Prove CNT cannot underflow and issues done only on its last accepted event.
- Check EDGE suppression/rearm and document synchronization/sample-rate assumptions.
- Extend P9 through actual primitive launches/events and quiescence; do not assume
  away launch/capture races or stopped execution. Check atomic multi-block launch.
- Measure these blocks separately in the complete-channel ledger. Do not modify
  the fixed storage/SHIFT benchmark or infer full-chip fit from generic counts.

Claude's files and previously delivered RTL were not changed by this milestone.
