# Atomic transfer and activation initialization handoff

24 September 2026. Implements initialization of the existing DIV/CNT/SHIFT/EDGE
resources and their common launch path. No ISA, program depth or image-format
decision is made. Independent verification and physical measurement remain open.

## 1. Delivered scope

`src/pe_transfer_engine.v` composes the existing primitives without modifying them:

- One accepted launch starts DIV and CNT, loads SHIFT TX and clears SHIFT RX.
- An accepted timer event advances TX, samples RX and decrements CNT together.
- The final accepted event completes both timer and counter.
- `initialize_i` synchronously cancels work, clears both SHIFT registers and
  re-primes EDGE history on a single system-clock edge.
- Width and bit order are captured at launch, so live input changes cannot alter
  an in-flight transfer.

There is no protocol-specific framing or generated clock. DIV width defaults to
16, CNT width to 6 and EDGE pin count to 4. These remain provisional local
interfaces, not encoded image fields. This module adds bundle-control logic and
three captured format bits to the existing primitive costs.

The synthesizable `src/bench/pe_runtime_fixture.v` connects the engine to the real
activation controller/guard, real queues and a registered pin bank. Its pointer,
resident-tag and image-ready inputs are storage/loader stubs. The integration
bench instantiates two independent fixtures to check continued peer execution.
Real program-bank selection and local-reset storage tests remain in the separate
[activation handoff](gpt-activation-handoff.md).

The programmable sequencer and PC do not exist yet, so PC/entry initialization is
**not** implemented here. The subsequent [loader handoff](gpt-loader-handoff.md)
supplies program-only transfer/CRC and metadata in a separate integration fixture.
Banked routing/configuration, upstream pin synchronizers and host SPI framing
remain outstanding. The existing fixed
UART demo is unchanged; it has not been replaced by a programmable UART image.

## 2. Atomic launch and event contract

`launch_ready_o` requires both engines idle, a nonzero first delay, period and
count, and a supported SHIFT width (`00=8`, `01=16`, `10=32`). Reserved width `11`
or any zero numeric setting is invalid. Invalid and busy requests start no block
and cannot reload TX or clear RX. The timer is periodic; CNT's last event stops it.

The count is an event count, not an implicit width selector. It may differ from
the SHIFT width: short transfers deliberately leave partial data, while extra
events shift zeros into TX. Resource legality does not establish protocol validity.

| Signal | Meaning |
|---|---|
| `launch_ready_o` | Complete primitive bundle is valid and available, independent of safety grants |
| `launch_effect_o` | Launch requested and bundle ready; offered instruction effect for the guard |
| `launch_accept_o` | Offered launch plus instruction permission, with hold inactive |
| `launch_invalid_o` | Requested configuration is invalid; diagnostic, not an acceptance |
| `event_effect_o` | Timer event due and counter active; offered autonomous effect |
| `event_accept_o` | Due event receives autonomous permission while not held |
| `done_o` | The accepted event is the counter's final event |
| `quiescent_o` | Neither timer nor counter has pending work |

Busy or denied requests are not queued internally. The caller must retry or keep
the request pending. The future sequencer must discard old instruction requests
during initialization; this engine cannot identify a stale external launch held
high after release. Instruction permission must include the sequencer execution
enable; autonomous permission must not depend on it. The fixture uses the guard's
respective grants directly. FIFO operations are separate fixture requests: an
eventual instruction that combines a FIFO access with a launch must also include
FIFO readiness in its **whole-instruction** admission decision.

The existing DIV timing applies: launch edge 0, first event at the D-th subsequent
enabled edge, then every P enabled edges after each accepted event. Backpressure
holds a due event without shifting/counting; disabling timer progression masks and
freezes it. There is no same-edge restart on final completion. A busy launch does
not interfere with the existing transfer's allowed event.

`hold_i` must come from registered lifecycle status. The fixture uses
`!active_valid_o`, which reflects controller/guard registers. Do **not** substitute
`pin_hold_o`, combinational boundary capture, timeout or final execution permission:
those can depend on the offered event and create a combinational feedback path.
On capture/expiry, guard grants suppress the event at that edge; registered invalid
status holds the engine afterward. Timeout does not initialize or clear data.

## 3. Synchronous activation initialization

`initialize_i` has priority over all launches and events, independent of execution
enable, hold or timer pause. On its edge:

1. DIV and CNT use their synchronous stop inputs: inactive, zero remaining counts.
2. SHIFT TX loads zero at a known valid width; RX uses its clear input.
3. Captured width/direction return to defaults.
4. EDGE primes its history from current synchronized input levels and emits no edge.

No activation signal is combined into an asynchronous reset or used as a clock.
DIV's unused stored period/mode may retain their previous values while inactive;
every later valid launch overwrites them before use. The contract is cleared
observable execution state, not an assertion that every physical register is zero.

The activation controller already pulses initialization between promotion and
resident checks. Its successful release still occurs one edge later, and no pin
write follows merely from releasing hold. Initialization does not touch FIFO
contents, pointers, image metadata, controller/guard state, or driver data/OE.
The integration test starts with nonzero TX/RX residue to check actual clearing.

EDGE also re-primes on **every held edge**, including the release edge. Changes
observed during the hold cannot replay as the replacement image's first edge.
A fresh change after release can be observed normally, even if instruction
execution is paused. Observing an input is passive; acting on it still requires
the instruction/launch arbiter.

Inputs must already be synchronized. This does not flush an upstream synchronizer
or prove a start bit belongs to a fresh frame; the eventual UART receiver still
needs idle/start qualification. Frames arriving during activation may be lost.

## 4. Validation and reproduction

Files: `runtime.f`; hashes: [runtime-sources.sha256](../../archive/docs/runtime-sources.sha256).

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File ./run-runtime-smoke.ps1 `
  -IcarusBin .local-tools/iverilog/ucrt64/bin -RuntimeBin C:/msys64/ucrt64/bin
```

Icarus Verilog 13.0, `-g2012 -Wall`, no compiler warnings:

```text
PASS transfer_engine checks=19979 launches=299 events=5404
PASS runtime_activation checks=339
```

The engine bench exercises all width/zero-setting legality combinations and 288
complete transfers (three widths, two directions, periods 1/2/3, sixteen words).
Its wire oracle uses original word bit indices rather than internal shift state.
It changes live configuration after launch, stalls due events, offers busy
launches, pauses timing, initializes at each position of an eight-event transfer,
and checks hold/release input history. These simulations use DIV width 8, CNT
width 6 and four EDGE pins; no arbitrary-parameter proof is claimed.

The two-fixture integration checks bootstrap, a competing launch at persistent
SAFE capture, dirty SHIFT state cleared on the exact initialization edge,
CE-disabled initialization, FIFO payload and driver preservation, fresh edges
after release, peer autonomous progress, unsafe drain with CE disabled, timeout
against a due event, post-initialization failure and local reset during peer work.

Yosys 0.69+150 checks both `pe_transfer_engine` at default parameters and the
flattened `pe_runtime_fixture` with:

```text
read_verilog src/pe_div.v src/pe_cnt.v src/pe_shift.v src/pe_edge.v src/pe_transfer_engine.v src/pe_safe_drain.v src/pe_activation.v src/pe_fifo.v src/pe_channel_queues.v src/pe_pin_bank.v src/bench/pe_runtime_fixture.v
hierarchy -check -top pe_runtime_fixture
proc; flatten; opt
check -assert
select -assert-none t:$dlatch t:$adlatch
scc -expect 0
```

Both pass: no structural problems, inferred latches or combinational loops.
Logs are in `build/runtime/`. Use isolated PATHs for Icarus and OSS CAD Suite Yosys.

Four temporary-source mutants are rejected by explicit simulation assertions:
partial launch without full validation, live rather than captured direction,
omitted initialization TX clear, and omitted held EDGE rearm. Production files
were not changed for mutation tests. These are developer checks, not independent
acceptance, formal proofs, technology-mapped area or physical timing evidence.

## 5. Claude follow-up

Please independently verify bundle atomicity, captured configuration, exactly one
count/shift per accepted event, final-event completion, synchronous initialization
priority and no stale EDGE indication after held release. Extend P9 through this
real engine/guard connection and P3/P4 through actual pending primitive work.
Check that initialization preserves queue payload/order and both driver registers.

Include this manifest and both tops in reproducible structural coverage. The
existing primitive and fixed benchmark source hashes are unchanged; the new
wrapper/control cost belongs in complete-channel projections. Loader invalidation,
program entry/PC initialization, complete-image activation and physical gates remain
the next dependencies, with ISA/serialization still subject to feasibility.
