# Protocol Emulator ASIC

A programmable protocol engine (UART, SPI, I2C, low-speed USB, 10BASE-T transmit) for the IHP 130 nm CMOS5L
process via Tiny Tapeout, built for the
[Jane Street protocol emulator competition](https://blog.janestreet.com/protocol-emulator-asic-competition/).
Load a program over SPI and four pins become a UART, an I2C controller, a USB keyboard or an
Ethernet transmitter. Load another while the chip runs and they become something else, without
disturbing the other four.

It uses 8×4 tiles and one 20 MHz clock. **[Read the write-up](docs/write-up.md)** for how it works, how it
was checked and what it cannot do.

![Pin recording: channel 1 changes from UART to I2C to an LED driver while channel 0 keeps sending](docs/live-swap.svg)

This was recorded and checked by [tests/chip/demo_live_swap.py](tests/chip/demo_live_swap.py).

## The idea: swap one channel while the other keeps running

Programmable I/O blocks such as the RP2040's PIO can already reload one state
machine while others run. That alone isn't new. The hard part is knowing *when*
it is safe to swap. A stalled FIFO doesn't mean a transaction is finished: an
I2C program can sit between START and STOP waiting for its next byte, and
replacing it there would corrupt the bus.

This design makes the boundary explicit:

- **`SAFE`.** A program marks transaction boundaries with a `SAFE` instruction.
  The flag persists while the channel waits, so an idle transmitter or receiver
  can be swapped without dummy traffic.
- **Guarded activation.** A new image is written into a private staging bank
  while the old one keeps running. Hardware only promotes it while `SAFE` holds,
  and before the next externally visible operation is accepted.
- **Held pins.** During activation the channel holds its last pin values *and*
  output enables. Forcing a UART TX line low would look like a start bit.
- **Bounded waiting.** If the program reaches no safe boundary in the time the host allows, the host's
  choice applies: cancel the swap and leave the old program running undisturbed, or stop the
  channel with a sticky `ERROR` flag, which can cut a transaction short.
- **Isolation.** Loading or swapping channel *i* must not change channel *j*'s
  outputs, output enables or timing.

`SAFE` is still a software assertion. Hardware can't tell whether a program
placed it after a real STOP. What the hardware does enforce is that no swap
happens unless the program has declared the boundary.

How far each of these is tested or proven is in the [Status](#status) table and in the
[verification plan](docs/verification-plan.md). The full argument and comparison with
PIO are in the [proposal](docs/development-notes/protocol-emulator-proposal.md).

## Architecture

```
          SPI host (CS_N, SCK, MOSI → MISO)
                       │
              command / status / queues
                 │                 │
        ┌────────┴───────┐ ┌───────┴────────┐
        │   Channel 0    │ │   Channel 1    │
        │ active │staging│ │ active │staging│   48-word image banks
        │ sequencer      │ │ sequencer      │
        │ DIV CNT EDGE   │ │ DIV CNT EDGE   │   timing / counting / input
        │ SHIFT  FIFOs   │ │ SHIFT  FIFOs   │   autonomous bit movement
        │ SAFE guard     │ │ SAFE guard     │   per-channel watchdog
        └───────┬────────┘ └────────┬───────┘
          4 pins (UIO 0–3)    4 pins (UIO 4–7)
```

- **Two channels**, each with an active and a staging bank of 48 words, so
  four private banks in total. A long program can use both banks of its channel. Programs are
  stored in latches.
- **Sequencer** executing uploaded programs ([instruction set](docs/instruction-set.md)), with generic primitives for clock
  division, event counting, synchronized input observation and shifting.
- **Packet line engine**, one for each channel, for NRZ, NRZI and Manchester lines, with bit
  stuffing and CRC, all set by the host. Receiving Ethernet needs a 40 MHz clock. See
  [docs/packet-instructions.md](docs/packet-instructions.md).
- **Loader** with streaming CRC and per-bank tag and validity, so a bad or
  partial image is never activated.
- **TX/RX FIFOs** that survive a swap, with an explicit flush and explicit
  `RETRY_FLUSH` responses.
- **Local reset** for either channel in any activation phase, while its peer
  continues.
- **SPI host interface** for loading images, activation, status and data.
  A [Python client](tools/host/README.md) drives it.

The pin map and top level are in
[src/tt_um_hsyad_protocol_emulator.v](src/tt_um_hsyad_protocol_emulator.v)
and [info.yaml](info.yaml). Design decisions and proof obligations are in
[docs/architecture.md](docs/architecture.md).

## Status

Evidence includes simulation, formal component checks and CMOS5L synthesis. Commit
`7b58b6d` (listed as `3eb2c3e` on GitHub's build pages, before the history was tidied), with the packet hardware and a 20 MHz clock, passes the Tiny Tapeout `ttihp27a`
8×4 layout build, precheck and gate-level test. The hardware has changed since, and the
current version has no such result yet. The gate-level test checks function, not speed: it runs at
10 MHz with cells that have no delay. That build's test also did not include
the packet protocols; it now does. A board demonstration remains pending.

| Area | State |
|---|---|
| UART TX/RX programs | Pass, including back-to-back RX and live baud-rate swap with an unchanged peer stream |
| SPI controller programs | Mode 0 with fixed bursts of 1–255 bytes in 13 words; modes 1, 2 and 3 one byte at a time in 19 or 20 words. Full-duplex |
| SPI device programs | Fixed-byte push-pull reply and [two-register open-drain ID/status device](docs/development-notes/gpt-spi-register-pair-handoff.md), each 31 words; wire tests and Python-host swaps pass; electrical constraints apply |
| I2C programs (up to 43 words) | Write, multi-byte read, combined write + repeated-START read, bounded bus clear. In simulation, write, single-byte read and a combined register read meet the Standard and Fast mode limits checked by `tests/chip/test_i2c_speed.py`: 90 and 351 kHz with the slowest edges allowed, 100 and 392 kHz with sharp ones. Data is held 350 ns after the clock falls |
| Low-speed USB device | Enumerates against an independent host model in simulation, 34 and 23 words in two halves. With host code only, the same program is a USB keyboard. Not yet tried on real hardware |
| 10BASE-T transmit | Valid frames and link pulses in simulation at 20 MHz, 33 of 48 words. Transmit only, and one kind of frame: minimum size, broadcast, up to 15 bytes from the host. Not yet tried on real hardware |
| 10BASE-T, both directions | At a 40 MHz clock, in simulation: receives frames and answers them, 45 and 28 words in two halves. With up to 9 ns of random shift on every edge, 0 of 40 frames were lost. No 40 MHz layout has finished yet, so the chip may only support sending |
| Other protocols | [Eleven programs for 1-Wire, WS2812, JTAG, SWD, NEC infrared, PS/2, MDIO and part of CAN](docs/surprise-protocols.md), first written without changing the hardware. Simulation only |
| Live swap | Peer pin timing checked through load, activation, timeout and reset |
| Host path | Python client → pin-level SPI → RTL: UART regression (seven uploads, 26 frames) and [SPI-device scenario](docs/development-notes/gpt-spi-device-client-handoff.md) (five uploads, seven peer frames), swap, timeout and recovery |
| Formal | Isolation, guard, sequencer and storage properties; limits listed in [judge readiness](docs/development-notes/gpt-judge-readiness.md) |
| Area | The Tiny Tapeout 6×4 wrapper mapped to 202,874 µm² in the CMOS5L library before the packet hardware and larger banks. The current design maps to 368,393 µm² in the similar SG13G2 library. Both are cell area only, not routed fit or timing |

Open work:

- A physical SPI adapter and board demonstration.
- Independently establish the SPI device programs' rate limits and electrical
  contracts; the two-register variant needs a pull-up and has read-only image constants.
- Multi-byte combined I2C reads, and target reset/power control.
- A frozen instruction set. The current encoding is provisional.
- Complete, independent proofs.

## Running the checks

Requires the OSS CAD Suite (Icarus Verilog, Yosys, SymbiYosys) on Windows with
MSYS2.

```sh
. flow/env.sh && sh flow/run_all.sh     # formal, block and prototype checks
bash tests/run_all_chip.sh              # chip-pin, packet engine and USB host-code tests
```

The second command needs only Python with cocotb 2.1.0 and Icarus Verilog. It is what runs
the USB, Ethernet, packet and added-protocol tests; the first one does not. The chip-pin
tests replace the latch program store with flip-flops (`PE_SIM_FLOP_STORE`), so they say
nothing about the latches. That rests on the formal checks and the gate-level test.

Individual simulations have their own `run-*.ps1` script in the repository
root, for example `run-programmable-proto.ps1` or `run-spi-host.ps1`. Groups
whose tools can't run on the host are reported as skipped, never as passed.

## Repository layout

| Path | Contents |
|---|---|
| `src/` | RTL. `src/bench/` has testbenches and fixtures; `src/demo/` and `src/fpga/` have the demo tops |
| `programs/` | Assembly for UART, SPI, I2C, USB, Ethernet and the [other protocols](docs/surprise-protocols.md) |
| `model/` | Executable Python model of the sequencer, checked against the RTL |
| `formal/` | SymbiYosys and EQY properties |
| `flow/` | Check, synthesis, area and mutation-test scripts |
| `tools/host/` | Host client, image packer and UART checker |
| `test/` | The Tiny Tapeout cocotb test: UART and SPI at the chip pins, on RTL and on the hardened netlist. Its Makefile adds short USB and Ethernet checks from `tests/chip/` |
| `tests/chip/` | Chip-pin cocotb tests of the other protocols, SPI modes and I2C timing, random programs and packets, and planted faults. RTL only, except `test_packets_gate.py` |
| `tests/line/` | Tests of the packet line engine on its own |
| `tests/` | Independent decoders and checks used by `flow/`, and the USB host-code tests |
| `docs/` | Design notes and per-milestone handoffs |
| `reports/` | Verification status and deliverable manifests |

## Documents

- [Write-up](docs/write-up.md): **start here**
- [Instruction set](docs/instruction-set.md) and [packet instructions](docs/packet-instructions.md)
- [Protocols it was not designed for](docs/surprise-protocols.md)
- [Architecture](docs/architecture.md)
- [Verification plan and state](docs/verification-plan.md) and review findings from the [first two](docs/review-findings.md) and [third](docs/review-findings-3.md) reviews
- [Host software](tools/host/README.md)

Working notes from each step are listed in [how the design got here](docs/history.md).

## Background

The swap lifecycle (drain accepted work, isolate the boundary, change the
implementation, check identity, resume) comes from the author's MSc thesis on
a reconfigurable accelerator slot. Wire protocols need these mechanisms
re-derived, which the proposal does for drain completion, boundary isolation,
identity and timeout.

## Licence

Copyright 2026 Sasank Yadavalli. Licensed under the [Apache License 2.0](LICENSE).
