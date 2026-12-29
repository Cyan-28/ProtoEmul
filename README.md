# Protocol Emulator ASIC

A small chip whose serial interfaces are programs. It has two channels of four pins. Load a program over
SPI and a channel becomes a UART, an I2C controller, a USB keyboard or a 10 Mbit/s Ethernet link for short messages. Load another
while the chip runs and it becomes something else, without disturbing the other channel.

It is built for the
[Jane Street protocol emulator competition](https://blog.janestreet.com/protocol-emulator-asic-competition/)
on IHP's 130 nm CMOS5L process through Tiny Tapeout, in 8x4 tiles with one 60 MHz clock.

**[Read the write-up](docs/write-up.md)** for how it works, how it was checked and what it cannot do.

![Pin recording: channel 1 changes from UART to I2C to an LED driver while channel 0 keeps sending](docs/live-swap.svg)

This was recorded and checked by [tests/chip/demo_live_swap.py](tests/chip/demo_live_swap.py).

## What it does

- **Runs any of [these protocols](docs/write-up.md#what-it-does) as programs:** UART, SPI, I2C, USB at low and full
  speed, 10BASE-T Ethernet, JTAG, SWD, PS/2, 1-Wire, MDIO, WS2812, infrared, LIN, DMX512, MIDI, Modbus RTU and part of CAN.
- **Keeps protocols out of the hardware.** Each channel has a small processor, a timer, a shift register and a packet
  line engine for line codes, bit stuffing, clock recovery and CRCs. The engine was built with USB and Ethernet in
  mind, but it is set with numbers, such as a polynomial, and contains no packet types or protocol states.
- **Swaps programs safely.** A program marks the points between transactions with a `SAFE` instruction, and
  hardware lets a new program take over only there.
- **Runs two packet protocols at once.** In simulation a full-speed USB device keeps answering while the other
  channel changes from Ethernet to CAN and back.

## Swapping one channel while the other keeps running

Programmable I/O blocks such as the RP2040's PIO can already reload one state machine while others run. The
hard part is knowing *when* that is safe. An empty queue doesn't mean a transaction is finished: an I2C program
can sit between START and STOP waiting for its next byte, and replacing it there would corrupt the bus.
Software can arrange a handover. Here the hardware enforces it:

- **Safe points.** The new program is loaded and CRC-checked in a spare memory bank while the old one runs. It
  takes over only while the old program declares `SAFE`.
- **A time limit.** If no safe point comes in time, the swap is cancelled and the old program carries on, or the
  channel stops with an error. The host chooses which. Stopping can cut a transaction short.
- **Held pins.** Levels and output enables do not move during the change.
- **Isolation.** The other channel's timing does not change by a single clock.

`SAFE` is a promise made by the program. The hardware can't tell whether it was put in the right place.

## Status

Everything here is simulation, proof and layout. No chip has been made, and nothing has been connected to real
equipment.

| Check | Result |
|---|---|
| Tiny Tapeout layout, precheck and gate-level test | Pass for commit `31b741e`, whose hardware is the same as this version's |
| Timing at 60 MHz | Met in every corner: setup 2.94 ns to spare, hold 0.005 ns |
| Area | 57% of 8x4 tiles used |
| Tests at the chip's pins | Pass: every protocol, random programs and swaps, poor USB and Ethernet signals |
| Outside judges | sigrok decodes 16 protocols from recorded pins; Wireshark accepts the Ethernet frames |
| Formal proofs | Swap guard, loader, storage, timer and queues. The line engines and the whole chip are not proven |

The gate-level test checks function, not speed, because its cells have no delay. The
[verification plan](docs/verification-plan.md) says what each check covers and what it does not.

Main limits: Ethernet messages carry at most 31 bytes to or from the host, CAN cannot acknowledge, and programs cannot
compute a CRC themselves. The [full list](docs/write-up.md#known-limits) is in the write-up.

## Try it

You need Python with the packages in [test/requirements.txt](test/requirements.txt), and Icarus Verilog. From the
repository root, on Linux or in Git Bash:

```sh
pip install -r test/requirements.txt
python tests/chip/run.py out/demo demo_live_swap     # record the picture above
bash tests/run_all_chip.sh 4                         # every chip, engine and host-code test, 4 at a time
```

The formal proofs also need the OSS CAD Suite: `. flow/env.sh && sh flow/run_all.sh`. That script was written for
Windows with MSYS2, and reports tools it cannot find as skipped.

These tests replace the latch program store with flip-flops, so they say nothing about the latches. That rests on
the proofs and the gate-level test.

To write a program for a new protocol, start with [Adding a protocol](docs/new-protocol.md), a worked example.
[Protocols added after the hardware was fixed](docs/surprise-protocols.md) has more, with their pitfalls.
[tools/host](tools/host/README.md) loads it.

## Where things are

| Path | Contents |
|---|---|
| `src/` | The hardware. `src/bench/`, `src/demo/` and `src/fpga/` are not part of the chip |
| `programs/` | A program for each protocol |
| `tools/` | The assembler and the host software |
| `test/` | The Tiny Tapeout test, also run on the finished gates |
| `tests/chip/`, `tests/line/` | Tests at the chip's pins, and of the line engine alone |
| `formal/`, `flow/` | Proofs, and scripts for proofs, synthesis and planted faults |
| `model/` | A Python model of the processor, checked against the hardware |
| `docs/` | The documents below |

- [Write-up](docs/write-up.md): **start here**
- [Architecture](docs/architecture.md)
- [Adding a protocol](docs/new-protocol.md)
- [Instruction set](docs/instruction-set.md) and [packet instructions](docs/packet-instructions.md)
- [Protocols added after the hardware was fixed](docs/surprise-protocols.md)
- [Verification plan](docs/verification-plan.md), and what the [first two](docs/review-findings.md) and
  [third](docs/review-findings-3.md) reviews found
- [Host software](tools/host/README.md)
- [How the design got here](docs/history.md): older working notes

## Background

The way a swap works (finish accepted work, hold the boundary, change the logic, check its identity, resume)
comes from the author's MSc thesis on a reconfigurable accelerator slot.

## Licence

Copyright 2026 Sasank Yadavalli. Licensed under the [Apache License 2.0](LICENSE).
