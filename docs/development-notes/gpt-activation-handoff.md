# Activation controller handoff

24 September 2026. Local implementation and developer evidence; no publication,
physical result, full-channel proof or area/depth decision is implied.

## 1. Delivered scope

`src/pe_activation.v` connects the existing SAFE/drain guard to one channel's bank
promotion, initialization pulse, resident selection/tag check and release. The
store still owns the pointer. This controller has no ISA or program-depth dependency.
`TAG_WIDTH=16` and `WATCHDOG_WIDTH=16` are provisional defaults.

The integration regression connects **two controllers to the actual four-bank
program store**, actual queues and actual four-pin registers. It exercises all
three planned storage variants. Resident metadata is a per-bank test fixture;
instruction/effect requests are stimulus, not a sequencer.

This closes the ordering between existing blocks. It does **not** yet implement
the image loader/CRC, banked configuration, execution-state initialization logic,
host SPI framing, UART image swaps or the programmable execution engine. The
existing UART demo is unchanged and still uses external completion stubs.

Follow-up: the [runtime handoff](gpt-runtime-handoff.md) now implements the
one-cycle initialization of existing DIV/CNT/SHIFT/EDGE resources and tests it
with this controller. Sequencer/PC initialization and loader state remain absent.

The subsequent [loader handoff](gpt-loader-handoff.md) supplies actual program-only
transfer validation and resident metadata/reset invalidation to this controller.
Complete configuration/startup fields and sequencer integration remain open.

## 2. Edge contract

All handshakes are combinational values consumed on the rising edge; inspect them
before the edge. State and output-register checks inspect after the edge.

| Edge / phase | Action |
|---|---|
| Commit acceptance | Freeze `!active_bank_i` and expected tag; queue block separately freezes the same command's flush mask. Lock staging immediately, including this edge |
| Unsafe drain | Old execution continues under the existing system-cycle watchdog; no promotion or flush |
| Boundary edge B | Veto old effects, assert pin hold, invalidate execution image status |
| B+1, PROMOTE | Request exactly one pointer toggle from the store. A rejected promotion is an activation failure |
| B+2, INIT | Pulse `initialize_o` for one edge, while drivers and execution remain held |
| B+3, CHECK | Require actual selection equal to frozen target, resident validity and tag match. On success, release guard and consume frozen queue policy on this edge |
| B+4 | Earliest new execution effect; releasing hold did not itself write any driver |

No sequencer enable gates the activation phases. Failed promotion is **not** a
ready/valid wait: the local store interface is fixed-latency. A final accepted
write immediately preceding commit settles before promotion; a same-edge new
write is rejected by the combinational commit lock. The future loader must freeze
the image and metadata with that lock and may assert `image_ready_i` only after a
complete accepted transfer and matching CRC. Arbitrarily asserting this input
cannot establish image integrity.

`initialize_o` must initialize PC, primitive state and stale event history at its
edge. That operation must complete in one cycle, and must **not** reset pins,
FIFOs, this controller, the guard or bank pointers. Multi-cycle initialization
would require a different handshake; it must not silently be attached here.

Resident tag/valid inputs must come from the bank actually selected by the store,
not from live host command fields. Program, configuration and metadata must later
share this pointer. A matching tag establishes identity comparison, not CRC or
authentication. `activation_fault_i` can fail any of PROMOTE/INIT/CHECK; it wins
over success and suppresses a not-yet-requested promotion.

## 3. Reset, validity and failure

- Reset enters a distinct COLD bootstrap phase, leaves both execution grants off,
  and holds pins at their separately reset high-impedance state. This phase may
  capture a complete first image without an instruction SAFE or execution enable.
  Only reset can regain bootstrap; a disabled/idle live channel cannot use it.
- Bootstrap assumes the channel's runtime resources were also reset/quiesced.
  It suppresses old effect inputs and does not expose an instruction SAFE retirement.
  `safe_o` is raw guard status and may become set in COLD; it is not image validity.
- `active_valid_o` stays set during unsafe drain, clears at capture/expiry/failure,
  and sets only after successful resident checks. No execution is allowed while
  invalid. The actual pointer remains separately visible through the store.
- Failure before promotion retains the old pointer; failure afterward retains
  the new pointer, held and invalid. Neither rolls back. ERROR and the staging
  lock remain until reset, even if the fault/tag inputs are repaired.
- Watchdog expiry still occurs on edge T, with SAFE winning a tie. Queue abort
  uses **registered ERROR**, clearing the pending flush policy on T+1 without
  flushing. Feeding combinational timeout into queue abort recreates a loop.
- Held-phase failure may abort policy on its own failure edge: this path depends
  on pointer/tag/fault inputs, not queue readiness. Failure never applies a flush.
- Pins must use `pin_hold_o`, and all execution effects must use the grants.
  Driver data and OE survive capture, initialization, release and ERROR. Reset
  overrides hold and releases OE; physical glitches remain a timing obligation.

The [local-reset extension](gpt-local-reset-handoff.md) now supplies an integrated
store with separate resettable pointers and pending-valid bits. The regression
uses it with per-channel controller, queue and pin resets, including peer traffic
and activation while reset is held. Loader/metadata invalidation is still a
fixture, and complete-channel runtime reset remains to connect.

## 4. Reproduction and evidence

Source list: `activation.f`. Hashes: [activation-sources.sha256](../../archive/docs/activation-sources.sha256).

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File ./run-activation-smoke.ps1 `
  -IcarusBin .local-tools/iverilog/ucrt64/bin -RuntimeBin C:/msys64/ucrt64/bin
```

Icarus Verilog 13.0, `-g2012 -Wall`, no compile warnings:

| Variant | Result |
|---|---|
| 32 words, latch | PASS, 8,711 checks |
| 16 words, latch | PASS, 8,711 checks |
| 16 words, DFF | PASS, 8,711 checks |

These are the extended local-reset runs; the initial controller handoff passed
3,973 checks per variant. The same runner additionally executes store differential
and reset-race tests described in the local-reset handoff.

Checks include bootstrap rejection, CE-disabled bootstrap, real stored-word
selection, simultaneous two-channel activation, same-edge write fencing, peer
traffic while held, repeated commit rejection, frozen tag and all four flush
policies, preserved TX order/RX payload, explicit affected-queue host retries,
unsafe-drain FIFO consumption, SAFE exactly at deadline, a stalled watchdog,
peer activation during ERROR, rejected promotion, faults at every activation
phase, bad resident tag/valid/selection, sticky failure and reset in each phase.

Yosys 0.69+150 structural check passes on the synthesizable
`src/bench/pe_activation_fixture.v`, containing the controller, guard, actual
store, queues and pins. It uses 16-word DFF storage for the no-latch check:

```text
read_verilog src/pe_program_bank.v src/pe_program_store.v src/pe_program_store_local.v src/pe_safe_drain.v src/pe_activation.v src/pe_fifo.v src/pe_channel_queues.v src/pe_pin_bank.v src/bench/pe_activation_fixture.v
hierarchy -check -top pe_activation_fixture
proc; flatten; opt
check -assert
select -assert-none t:$dlatch t:$adlatch
scc -expect 0
```

Result: zero structural problems, no unintended latches, zero combinational loops.
Use the OSS CAD Suite `bin` and `lib` on PATH for Yosys, in a separate process from
Icarus. Logs are under `build/activation/`.

Temporary-source mutations removing the resident-tag comparison, unlocking during
activation, and removing held-phase `pin_hold_o` all fail explicit test assertions.
The third initially survived because effect arbitration still protected the pin
registers; the test now also asserts the required hold signal itself on every
capture/held/expiry edge. No production source was mutated.

## 5. Claude follow-up

Please independently verify this controller and its real connections, including
P3/P4/P6/P8/P9/P10 component obligations. Add source-manifest and structural coverage
without changing the fixed storage/SHIFT area benchmark. Prove successful release
requires the frozen target and resident checks, promotion/init/success occur once,
failure keeps the actual pointer held invalid, and no queue flush occurs on error.
Audit reset assumptions and the one-cycle initialization contract explicitly.

This extends the block set; it does not close the area or program-fit gates.
The review of your preceding deliverables and proof-log issues is recorded in
[gpt-review-claude-2026-09-24.md](gpt-review-claude-2026-09-24.md).
