# Assembled channel handoff

24 September 2026. The loader, activation controller, transfer engine, queues and
pin registers now connect in `src/pe_channel.v`. A two-channel fixture connects
both assemblies to the actual four-bank program store, with independent reset.

**This remains an event-interface assembly, not an executing programmable channel.**
Loaded words are stored, checked and selected correctly, but there is no sequencer
to fetch/decode/execute them. Test inputs issue execution actions. Banked routing
and final startup configuration, complete-image encoding, host SPI framing and
protocol programs remain outstanding. Later configuration and input extensions
are linked below.

## 1. Assembly boundaries

| Block / interface | Implemented connection |
|---|---|
| Loader | Actual accepted store writes, final-write completion, CRC, tags and bank validity |
| Activation | Real loader readiness/identity, actual store promotion, real runtime quiescence/effects |
| Runtime | Guard grants, synchronous initialization and registered validity hold |
| Queues | Frozen commit policy, success/abort, explicit host accept/retry/block outcomes |
| Pins | Registered instruction/autonomous writes, held data and OE through activation/error |
| Local reset | Common local reset to loader, controller, runtime, queues, pins and the corresponding store channel |

The program store stays outside `pe_channel` because its captured host-write
payload is shared between the two private bank pairs. The channel exports its
write request/index/data, pending-write input, promotion handshake and staging
lock. Only the shared host command's addressed channel may offer a store write;
the fixture demultiplexes that command and returns acceptance to the same channel.

`src/bench/pe_system_fixture.v` implements these connections for two channels.
The previous loader-only and runtime-only fixtures remain as focused regressions.
All existing block RTL and fixed benchmark sources are unchanged.

25 September extension: the fixture now optionally includes a
[four-word configuration/startup tail](gpt-config-image-handoff.md), selected by
the program pointer and covered by the loader CRC. `CONFIG_WORDS=0` retains the
program-only behavior documented here; its regression still passes. The shared
fixture/filelist hashes changed for that extension.

The subsequent [input-path extension](gpt-input-handoff.md) changes `pe_channel`
to add optional raw-pin synchronization, serial-input selection and readiness.
`INPUT_SYNC=0` preserves the supplied-input behavior described here. The new mode
holds transfer launch and refreshes EDGE history through post-activation settling.
Its production RTL, fixture and source-list hashes are included in this manifest.

## 2. Instruction admission and FIFO-backed launch

The temporary execution interface offers five separate actions: SAFE, launch,
TX pop, RX push and pin write. At most one may be requested per edge. Multiple
requests assert `instruction_invalid_o` and produce no instruction effect or new
SAFE declaration. Existing autonomous work can still progress. These are
interconnect signals, not a frozen instruction encoding.

Launch can load a supplied 32-bit word or one zero-extended TX FIFO byte:

```text
FIFO source has data AND complete transfer bundle ready
    -> offered launch effect
    -> guard grants the instruction
    -> atomically pop FIFO, load SHIFT, start DIV/CNT
```

The queue pop depends on the **accepted complete launch**. Empty queues, illegal
transfer settings, busy engines, disabled instruction execution and SAFE capture
cannot consume a byte partially. Empty queues have no same-edge host-push bypass.
A full queue can accept a host push while the launch consumes its old head; SHIFT
receives the old byte and the new byte joins the queue tail. The standalone
`tx_pop_accept_o`/payload outputs refer only to a standalone pop; a FIFO-backed
launch reports acceptance through `launch_accept_o`.

Invalid transfer settings currently cause no launch; `instruction_invalid_o`
specifically diagnoses multi-action requests. The future decoder must define
retirement/error behavior for every encoding. This module neither queues rejected
actions nor identifies a stale external request held high after activation; the
initialized sequencer must replace old requests before release.

## 3. Pin arbitration and provisional routing

Instruction pin writes support a local four-bit mask, data, output enables and
open-drain settings through the existing pin register block. No selector can
address another channel's pin group.

The development autonomous route drives serial TX onto **local pin 0, push-pull**,
on each accepted bit event, preserving the other three pin data/OE registers.
This is a testable route for generic transfers, not final programmable routing or
UART/SPI/I2C framing. A direct pin-write request stalls on an offered autonomous
event, avoiding a misleading instruction acknowledgement whose write would be
overwritten. The final routing/phase design must revisit resource conflicts.

The guard sees offered effects before granting them. Runtime hold comes from
registered invalid status (and input settling in synchronized mode); pin hold includes capture/expiry. Queue abort retains
the registered-ERROR rule. These choices keep the combined readiness and safety
paths free of combinational feedback.

## 4. Reproduction and evidence

Source list: `channel.f`. Hashes: [channel-sources.sha256](../../archive/docs/channel-sources.sha256).

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File ./run-channel-smoke.ps1 `
  -IcarusBin .local-tools/iverilog/ucrt64/bin -RuntimeBin C:/msys64/ucrt64/bin
```

Icarus Verilog 13.0, `-g2012 -Wall`, no compiler warnings:

| Storage variant | Result |
|---|---|
| 32-word latches | PASS, 3,166 checks |
| 16-word latches | PASS, 2,006 checks |
| 16-word DFFs | PASS, 2,006 checks |

The oracle tracks original launched words and every accepted event's exact system
cycle, then checks the registered output bit. It checks peer cadence while the
other channel loads words, activates, enters ERROR, resets and reloads. Thus peer
continuity is checked beyond a final byte count. This is generic transfer timing,
not a complete UART continuity demonstration.

Other checks cover FIFO empty/full exchange, busy/invalid/disabled launches,
multi-action rejection, persistent SAFE beating a queued launch, actual program
selection before initialization, runtime clearing, FIFO payload preservation,
held input history, all four frozen flush masks and same-edge host retries, unsafe
autonomous drain, watchdog expiry, full assembled-channel reset and pin-write
collision arbitration.

Yosys 0.69+150 passes `proc; flatten; opt; check -assert; scc -expect 0` on the full
fixture for all three store variants and on standalone `pe_channel`. Latches are
required in latch-store fixtures and forbidden in the DFF fixture and standalone
channel. Logs are in `build/channel/`. Example using all files in `channel.f`:

```text
read_verilog <contents of channel.f> src/bench/pe_system_fixture.v
chparam -set DEPTH 16 -set USE_LATCHES 0 pe_system_fixture
hierarchy -check -top pe_system_fixture
proc; flatten; opt; check -assert
select -assert-none t:$dlatch t:$adlatch
scc -expect 0
```

Temporary mutants omitting runtime initialization, overwriting the other local
pins on a bit event, and accepting a conflicting manual pin write each fail an
explicit regression assertion. No production source was mutated.

## 5. Claude follow-up and remaining work

Independently extend P1/P2/P3/P4/P6/P8/P9/P10 through this assembled path. In
particular, prove the FIFO pop and primitive launch cannot partially commit,
check active fetch and peer event cadence during staging writes/promotion/reset,
and verify initialized runtime, selected validated bank, FIFO policy and held
drivers agree on the activation boundary. Include pin-write conflicts and
multi-action requests in the environment rather than assuming them away.

This assembly supplies a more complete input to area estimation, but is **not a
full-chip area gate result**. `pe_channel` defaults to 16-bit DIV and watchdog;
the test fixture uses 8-bit versions for short simulations. Do not use that reduced
fixture as a production-area proxy. Include private storage, reset distribution,
sequencer/PC, banked configuration, synchronizers, real host front end and routing
allowances in the projection. The fixed six-equivalent benchmark is unchanged.

Banked configuration/startup data and optional input synchronization are now
implemented in the linked extensions. The next dependencies are receive framing
and sequencer/host contracts, with final ISA/image serialization still gated on physical
feasibility. No mapped area, timing, hardening or complete-channel formal pass is
claimed here.
