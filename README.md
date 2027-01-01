# Protocol Emulator ASIC

[![Tests](https://github.com/Cyan-28/ProtoEmul/actions/workflows/test.yaml/badge.svg)](https://github.com/Cyan-28/ProtoEmul/actions/workflows/test.yaml) [![Layout](https://github.com/Cyan-28/ProtoEmul/actions/workflows/gds.yaml/badge.svg)](https://github.com/Cyan-28/ProtoEmul/actions/workflows/gds.yaml) [![Proofs](https://github.com/Cyan-28/ProtoEmul/actions/workflows/proofs.yaml/badge.svg)](https://github.com/Cyan-28/ProtoEmul/actions/workflows/proofs.yaml) [![sigrok and Wireshark](https://github.com/Cyan-28/ProtoEmul/actions/workflows/decode.yaml/badge.svg)](https://github.com/Cyan-28/ProtoEmul/actions/workflows/decode.yaml)

A small chip whose serial interfaces are programs. It has two channels of four pins. Load a program over
SPI and a channel becomes a UART, an I2C controller, a USB keyboard or a 10 Mbit/s Ethernet port that answers ping. Load another
while the chip runs and it becomes something else, without disturbing the other channel.

It is built for the
[Jane Street protocol emulator competition](https://blog.janestreet.com/protocol-emulator-asic-competition/)
on IHP's 130 nm CMOS5L process through Tiny Tapeout, in 8x4 tiles (1.2 mm²) with one 60 MHz clock.

**[Read the write-up](docs/write-up.md)** for how it works, how it was checked and what it cannot do.

**Try the chip in a browser:** download [docs/try-it.html](docs/try-it.html) and open it. The page runs this chip's own Verilog,
translated by Yosys. Edit a program, load it into one channel, and watch the other keep sending. Or ping it, and watch the chip answer alone.

![Pin recording: channel 1 changes from UART to I2C to an LED driver while channel 0 keeps sending](docs/live-swap.svg)

One chip, two more jobs. First it answers a computer's ping, with its host writing the replies. Then it is reloaded, and joins two Ethernet networks with no help from its host:

![Ethernet frames over time: the chip answers a ping, then passes a ping between two computers](docs/network-demo.svg)

Both pictures are drawn from the pins in simulation, after a test has checked what they show:
[demo_live_swap.py](tests/chip/demo_live_swap.py) and [demo_network.py](tests/chip/demo_network.py). Wireshark opens
[the recorded pings](docs/network-demo.pcap).

## What it does

- **Runs any of [these protocols](docs/write-up.md#what-it-does) as programs:** UART, SPI, I2C, USB at low and full
  speed, 10BASE-T Ethernet, JTAG, SWD, PS/2, 1-Wire, MDIO, WS2812, infrared, LIN, DMX512, MIDI, Modbus RTU and CAN.
- **Keeps protocols out of the hardware.** Each channel has a small processor, a timer, a shift register and a packet
  line engine for line codes, bit stuffing, clock recovery and CRCs. The engine was built with USB and Ethernet in
  mind, but it is set with numbers, such as a polynomial, and contains no packet types or protocol states.
- **Swaps programs safely.** A program marks the points between transactions with a `SAFE` instruction, and
  hardware lets a new program take over only there.
- **Joins its two channels.** With the link on, what one channel receives is sent by the other, with no host involved. Two
  copies of one program make the chip a repeater between two Ethernet networks.
- **Answers a ping alone.** With both channels on the job, one receives and the other replies, and the host is silent. A program can
  call subroutines and has 58 instructions, or 116 in two halves.
- **Holds whole packets.** Each channel has 2 KB of SRAM each way, so the longest Ethernet frame fits.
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
| Tiny Tapeout layout, precheck and gate-level test | [Pass](https://github.com/Cyan-28/ProtoEmul/actions/runs/52912938365), commit `6bb765b`. The hardware has not changed since |
| The same netlist with real cell and wire delays | [Pass](https://github.com/Cyan-28/ProtoEmul/actions/runs/52912938365), in the same build, in the slow, typical and fast corners at 60 MHz: a live swap, full-speed USB, USB beside Ethernet, two joined channels, and a CAN node |
| Timing at 60 MHz | Met in every corner: setup 2.51 ns to spare, hold 0.18 ns. [Every corner](docs/layout-results.md) |
| Area | 81% of 8x4 tiles used: 56% cells, 24% the two queue memories |
| Tests at the chip's pins | Pass: every protocol, random programs and swaps, poor USB and Ethernet signals |
| Other people's decoders | sigrok decodes 16 protocols from recorded pins; Wireshark accepts the Ethernet frames and matches the pings with their replies |
| [Formal proofs](https://github.com/Cyan-28/ProtoEmul/actions/workflows/proofs.yaml) | Swap guard, loader, program store, timer, queues, and one channel at reduced size. The line engines and the whole chip are not proven |

The first gate-level test has no delays. The one with delays runs programs from the chip's real latches, but its simulator does not check
setup and hold; the timing analysis does. The
[verification plan](docs/verification-plan.md) says what each check covers and what it does not.

Main limits: nothing has been tried on real wires, Ethernet cannot receive while it sends, and the CAN node sends no
error frames. The [full list](docs/write-up.md#known-limits) is in the write-up.

## Try it

You need Python with the packages in [test/requirements.txt](test/requirements.txt), and Icarus Verilog. From the
repository root, on Linux or in Git Bash:

```sh
pip install -r test/requirements.txt
python tests/chip/run.py out/demo demo_live_swap     # record the first picture above
python tests/chip/run.py out/network demo_network    # and the second
bash tests/run_all_chip.sh 4                         # every chip, engine and host-code test, 4 at a time
```

The demos take about two minutes, and all the tests about 45 minutes on four processors. On Windows, put Icarus Verilog's folder
ahead of Git's on `PATH`; otherwise it can crash on exit after a test has passed.

The formal proofs need the [OSS CAD Suite](https://github.com/YosysHQ/oss-cad-suite-build), and take about four minutes:

```sh
export OSSCAD_ROOT=/path/to/oss-cad-suite
python formal/prove.py             # each proof, with what it claims and how far
python formal/prove.py --faults    # plant faults in the hardware; the proofs must fail
```

On the chip, programs are stored in latches. The simulations use flip-flops there instead, so it is the proofs and the
gate-level test that check the latches.

To write a program for a new protocol, start with [Adding a protocol](docs/new-protocol.md), a worked example.
[Protocols added after the hardware was fixed](docs/surprise-protocols.md) has more, with their pitfalls. Four more were
[drawn at random](docs/flexibility-trial.md) and written from the documents alone: three worked at once, and the fourth after the chip gained longer programs.
[tools/host](tools/host/README.md) loads it.

## Where things are

| Path | Contents |
|---|---|
| `src/` | The hardware. `src/bench/`, `src/demo/` and `src/fpga/` are not part of the chip |
| `programs/` | A program for each protocol |
| `tools/` | The assembler and the host software |
| `test/` | The Tiny Tapeout test, also run on the finished gates |
| `tests/chip/`, `tests/line/` | Tests at the chip's pins, and of the line engine alone |
| `formal/` | Proofs |
| `docs/` | The documents below |
| `archive/`, `flow/` | Scripts and reports from earlier stages, and two that the tests still use |

- [Write-up](docs/write-up.md): **start here**
- [Architecture](docs/architecture.md)
- [Adding a protocol](docs/new-protocol.md)
- [Instruction set](docs/instruction-set.md) and [packet instructions](docs/packet-instructions.md)
- [Protocols added after the hardware was fixed](docs/surprise-protocols.md), and [four drawn at random](docs/flexibility-trial.md)
- [Verification plan](docs/verification-plan.md), and what the [first two](docs/review-findings.md) and
  [third](docs/review-findings-3.md) reviews and the [latest](docs/review-findings-5.md) found
- [Host software](tools/host/README.md)
- [How the design got here](docs/history.md): older working notes

## Background

The way a swap works (finish accepted work, hold the boundary, change the logic, check its identity, resume)
comes from the author's MSc thesis on a reconfigurable accelerator slot.

## Licence

Copyright 2026 Sasank Yadavalli. Licensed under the [Apache License 2.0](LICENSE).
