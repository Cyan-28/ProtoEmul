# Write-up

A chip that becomes a different serial interface when a different program is loaded. Three things set it apart:

- **It changes only when it is safe.** Programs mark the points between transactions. A new program waits in spare memory, and the hardware lets it take over
  only at such a point. The other channel does not move by a single clock.
- **It runs two packet protocols at once.** A full-speed USB device and a two-way 10 Mbit/s Ethernet link share the chip and
  one 60 MHz clock. In a test, the Ethernet side becomes CAN and then Ethernet again while the USB device keeps answering.
- **It handles network traffic by itself.** Another computer can ping it, and the chip answers with its host doing nothing. With another
  program it joins two Ethernet networks, also alone.

Everything here is simulation, proof and finished layout. No chip or board has been built.

## What it does

The chip has two channels of four pins. Each runs a program of up to 58 instructions, or 116 in two halves, that a
host uploads over SPI. The program decides what the pins are: a UART, an I2C controller, a
USB keyboard. Nothing in the hardware knows any of these protocols by name.

Everything runs from one 60 MHz clock, in 8x4 Tiny Tapeout tiles on IHP CMOS5L.

| Protocol | Role | Words of 58 | Handled by |
|---|---|---|---|
| UART | Send, receive | 12 | Program |
| MIDI, Modbus RTU | Send, receive | 12 | The UART programs with other settings, and the host doing messages and checksums |
| SPI | Controller in all four modes, simple device | 11 to 31 | Program |
| I2C | Controller: write, read, register read, bus recovery | 27 to 34 | Program |
| I2C | Target with one address, at 100 and 400 kHz | 48 + 48 | Program |
| USB, low and full speed | Device: enumeration, and a keyboard | 36 + 23 | Program and line engine |
| 10BASE-T Ethernet | Send and receive, one at a time: messages of up to 255 bytes, sent as broadcasts | 46 + 32 | Program and line engine |
| 10BASE-T Ethernet, whole frames | The chip and its host answer ARP and ping, with frames up to the longest allowed | 38 + 19 | Program and line engine, with the host writing the replies |
| 10BASE-T Ethernet, alone | A computer on the network that answers ARP and ping by itself, once its host has loaded it | 56 + 55 receiving, 20 + 56 sending | Program, line engine and channel link |
| 10BASE-T repeater | Joins two networks, one on each channel, without a host | 29 + 17 on each | Program, line engine and channel link |
| JTAG, SWD | Controller, host | 28, 48 | Program |
| PS/2 | Host, both directions | 45 | Program |
| 1-Wire, MDIO | Controller | 29, 34 | Program |
| WS2812 LEDs, NEC infrared | Send; send and receive | 26 to 45 | Program |
| LIN 2.x | Responder, commander | 39 + 45, 44 + 19 | Program, with the host doing parity and checksums |
| DMX512 | Send | 19 | Program |
| CAN 2.0A and 2.0B | Node: receive, acknowledge, send, arbitrate and repeat, at 125 and 500 kbit/s | 56 + 56 | Program and single-bit check, with the host preparing what is sent |

### One chip, two networks

![Ethernet frames over time: the chip answers a ping, then passes a ping between two computers](network-demo.svg)

In the first half the chip has an address, and its host writes each reply. In the second it has been reloaded with a repeater program on both
channels and the *link* turned on, which feeds what one channel receives to the other's send queue. A frame goes on only after its checksum is found good,
so a damaged one stops at the chip. In simulation computer A gets its reply through the chip in under half a millisecond.
`tests/chip/demo_network.py` draws this from the pins, and Wireshark opens [what crossed A's cable](network-demo.pcap).

## Swapping while running

Programmable I/O is not new; the RP2040's PIO is a well-known example, and it can also reload one
state machine while others run. What it leaves to software is knowing *when* that is safe.
An idle queue proves nothing: an I2C program waiting for its next byte may be in the middle
of a transaction, holding the bus.

Here the program says so. `SAFE` marks a point between transactions, and the hardware
enforces the rest:

1. The host writes the new program into a spare memory bank while the old one runs. A CRC-16
   must match before the bank can be used.
2. The host asks for the swap and gives a time limit.
3. The swap happens only while `SAFE` holds and the channel's transfers and packets have
   finished. We call the logic that checks this the guard. The pins hold their levels throughout.
4. If no safe point comes in time, the host's choice applies. Either the swap is cancelled and the old
   program carries on as if nothing had been asked, or the channel stops with an error, which can
   cut a transaction short. A new program never takes over in the middle of one.

What the guard buys can be measured. We asked for a swap at 40 moments spread over one I2C write, in simulation:

| | Write completed | Write cut off | Bus left stuck |
|---|---|---|---|
| Without the guard | 0 of 40 | 40 | 1 of those |
| With the guard | 40 of 40 | 0 | 0 |

![The same swap request in the middle of an I2C write: without the guard the bus is stuck, with it the write completes](unguarded-swap.svg)

At all 40 moments the send queue was empty, so a host that took an empty queue for an idle channel would have been wrong every time.
"Without the guard" is emulated: the same chip runs a copy of the program that declares `SAFE` everywhere. All 40 moments are inside the
write, so the first row shows what the harm is, not how often it would happen. Careful software can avoid it too. Here
the hardware enforces it. `tests/chip/demo_unguarded_swap.py` repeats the measurement.

And a swap of one channel while the other works:

![Pin recording: channel 1 changes from UART to I2C to an LED driver while channel 0 keeps sending](live-swap.svg)

The other channel's timing does not change. The gate-level test measures this: a UART on
channel 0 keeps exactly the same spacing between bytes while channel 1 is loaded and swapped.

`SAFE` is a promise made by the program. The hardware cannot know that it was put in the right place.

The same idea appears in the queues. A program can read bytes *provisionally* and put them back
if the packet must be repeated, or write received bytes that the host cannot see until
the checksum is known to be good. USB needs both.

## Can it run a protocol it was not designed for?

This is the question that matters most, so we tested it. After the instruction set and the
packet hardware were fixed, we wrote programs for eight more protocols (JTAG, SWD, PS/2, 1-Wire, MDIO, WS2812,
NEC infrared and CAN) with **no hardware changes**. The competition page suggests four of them, but the
hardware had been designed for UART, SPI, I2C, USB and Ethernet.
Seven worked, though the PS/2 and infrared receivers could not recover from a frame cut off halfway. CAN worked in part: it can send, arbitrate and listen, but a receiver must
acknowledge within a few microseconds of the checksum, and the chip cannot check a CAN checksum itself.

The exercise also showed what was awkward. Four small additions followed, which are general
rather than tied to one protocol: branch on a pin, wait for a pin with a time limit (which cured those two receivers), shift a
queued byte into the accumulator, and move four bytes per host command. The measurements,
the limits and the ideas we rejected are in [protocols it was not designed for](surprise-protocols.md).

CAN's missing piece came later, and it did need new hardware: a small block that checks stuffing and a CRC one bit at a time, for any polynomial of up to
16 bits. With it, a program is a CAN node that acknowledges in time. So of eight protocols, one was beyond the original chip.

Later we asked a harder question: can someone who did not build the chip do it? A fresh AI session, given the
documents but told not to open the hardware source, wrote a LIN responder and a LIN commander that work in simulation. It also found
gaps in the documents, which are now filled. See [the LIN trial](surprise-protocols.md#lin-from-the-documents-alone) and
[how to add a protocol](new-protocol.md).

Then we took the choice of protocol out of our own hands. Twenty were listed, and a public random number that did not exist yet picked four.
Four fresh sessions wrote them from the documents. The TM1637 display, both ends of the Nintendo 64
controller bus and a USB Power Delivery sink work in simulation. DShot600 motor control works in part: it can repeat the throttle, or read the motor's
speed, but not both. [The trial](flexibility-trial.md) has the rules, the draw and what limited each one.

Those limits led to the last change to the instruction set: 58 words a bank in place of 48, one level of call and return, a spare register, and adding
and inverting with constants. None of it is tied to a protocol. DShot600 then does both jobs in one program, and the chip can answer a ping alone.

As a rough guide to a new protocol:

- **Fits a program alone** if it needs a few instructions per bit. An instruction takes
  17 ns, so this suits rates up to a few Mbit/s when the timer or shift register moves the
  bits, and a few hundred kbit/s when the program decides on every bit.
- **Needs the line engine** if it is faster, or sends packets with stuffing and a CRC. The engine
  is set up with numbers, not modes: line code, stuffing length, CRC polynomial and width,
  sync pattern and end marker.
- **Does not fit** if it needs more than four pins per channel, symbols under 33 ns,
  or an answer that depends on a checksum other than a CRC.

## How it is built

```mermaid
flowchart TB
  host["Host over SPI: load, swap, queues, status"]
  host --> A & B
  subgraph A["Channel 0"]
    a1["Active and spare program, 58 words each"] --> a2["Sequencer, one instruction a clock"]
    a2 --> a3["Timer, counter, shift register"]
    a4["Send and receive queues, 2 KB each"] --- a2
  end
  subgraph B["Channel 1"]
    b1["Active and spare program, 58 words each"] --> b2["Sequencer, one instruction a clock"]
    b2 --> b3["Timer, counter, shift register"]
    b4["Send and receive queues, 2 KB each"] --- b2
  end
  lineA["Packet line engine: line code, stuffing, CRC, sync, end marker"]
  lineB["Packet line engine: the same"]
  A <-->|"link, if switched on"| B
  A <--> lineA
  B <--> lineB
  A --> p0["4 pins"]
  B --> p1["4 pins"]
```

- **Bits move on their own.** The timer and shift register run without the program, so
  a slow instruction path cannot add jitter to the wire.
- **Programs are stored in latches.** They are smaller than flip-flops and make two banks
  per channel affordable. They are also harder to get right, which is why they have their own proofs.
- **The queues are SRAM.** One 4 KB macro per channel holds both directions, so the longest Ethernet frame fits. The macro answers
  two clocks late, so the next four bytes always wait in registers.
- **The spare bank has a second use.** A program too long for one bank can keep its second
  half there. It can still be replaced while it runs: once loading starts, it carries on in its first half.
- **Each channel has its own line engine.** An earlier version shared one between them. A second
  lets USB run beside Ethernet, each replaceable on its own.
- **USB is split three ways.** The line engine handles bits, the program answers within the
  bus deadline, and the host decides what the answers say. That is why the same
  chip program is either a plain device or a keyboard.

More detail: [architecture](architecture.md), [instruction set](instruction-set.md),
[packet instructions](packet-instructions.md).

### Size and speed

| | |
|---|---|
| Clock | 60 MHz, the slowest that gives whole clocks for both a full-speed USB bit and a 10BASE-T half-bit |
| Time to spare, worst corner | Setup 2.51 ns, hold 0.18 ns |
| Area | 81% of 8x4 tiles, of which the queue memories 24% |
| Largest parts, before layout | Of the logic: program store 42%, two line engines 17%, queue control 13%. Two SRAM macros besides |

[Layout results](layout-results.md) has every corner. The queues are SRAM, but the program store is latches, so that a jump costs no extra clock. The architecture page has
[the comparison](architecture.md#why-programs-are-not-in-sram).

### Two timing rules of our own

The timing analysis is told two things that it cannot work out for itself, both about the program latches. A wrong rule
of this kind would hide a real fault, so neither rests on trust.

| Rule | Why it is true | How it is checked |
|---|---|---|
| A word just written has one extra clock to reach the instruction register | Only the bank that is not running can be written, and it cannot start running until a whole clock after the write | Formal proof that no bank becomes active in that time, and another for programs that use both banks |
| The word need not be held past the edge that closes its latch | The store refuses a new word while one is being written, so the old one stays still for another clock | Formal proof that no second write is accepted |

These paths are still analysed, with a clock more allowed. The proofs cover the control logic with flip-flops in place of latches. The
latches themselves run in the real-delay tests below. [The architecture page](architecture.md#timing-exceptions) has the details.

## How it was checked

No single method was trusted. In rough order of how much each one found:

- **Tests at the chip's pins.** Each protocol talks to a simulated device at the other end, its peer, written from the published
  protocol and not from our program. The USB peer enumerates the device at 1.5% fast
  and slow, damages packets and loses acknowledgements. The I2C tests measure every edge of the
  five transfer programs against the specification's limits, in both modes and at 20 and 60 MHz.
- **Other people's decoders.** Peers that we wrote could share our misunderstandings. So the wires are also recorded and decoded by
  [sigrok](https://sigrok.org), logic analyser software we had no part in. It reads the right data from UART, SPI, I2C, both USB speeds, CAN, JTAG,
  SWD, 1-Wire, MDIO, PS/2, WS2812, infrared, LIN, DMX512, MIDI and Modbus. `tests/decode.py` compares it with what each test sent. It has no
  10BASE-T decoder, so for Ethernet we turn the wire into bytes ourselves and [Wireshark](https://www.wireshark.org) judges the frames:
  it finds the right addresses, type, message and checksum in ten frames the chip sent and six it accepted, and refuses copies with
  a wrong bit.
- **Random tests.** Random programs, inputs, packets, resets and swaps are compared with a separate
  model. The USB host code runs against 2,000 random timings.
- **Formal proofs.** The program store and the basic instructions are proven at the chip's 58 words, with no time limit.
  So are the swap guard, loader, timer, pin driver and packet queue, and one whole channel, but with
  shorter counters, queues and programs than the chip's. The full instruction set is checked only for 10 clocks from reset.
  In the packet engine, the sender and the receiver are proven for any settings: the wires carry exactly the bytes and their CRC, and every
  byte and verdict is right once the wires are sampled. So is their handshake with the program: no byte is lost, repeated or joined to another packet
  without the program being told. The sampling itself and the whole chip are not proven. `python formal/prove.py --list` gives every claim.
- **Planted bugs.** A test that cannot fail is worth nothing, so faults are planted in the
  hardware, the programs and the peers to see that the tests and proofs object.
- **Independent review.** Five times, a separate AI session was asked to break the design with
  tests of its own. The section below has the worst of what they found.
- **The finished netlist.** The Tiny Tapeout flow runs UART, SPI and a live swap on the gates, and
  full-speed USB beside Ethernet in both directions, joined channels and a CAN node, all at 60 MHz. These cells have no delays, so this checks function only.
- **The finished netlist, with delays.** The live swap, full-speed USB, USB beside Ethernet, a serial line joined to
  Ethernet, and a CAN node also run at 60 MHz with the delay of every cell and wire
  taken from the layout, [in all three corners](https://github.com/Cyan-28/ProtoEmul/actions/runs/52912938365). This is the only test in which programs run from
  the chip's latches with real timing, so it tries out what the timing analysis is told to assume about them. The simulator has no setup and
  hold checks; those rest on the timing analysis. As a control, the live swap still passes in the slow corner at 11 ns a clock and [fails at 8 ns](https://github.com/Cyan-28/ProtoEmul/actions/runs/52472569022).

- **A second toolchain.** Altera's Quartus also turned this Verilog into an FPGA netlist, for an Arria 10. That netlist and the source ran side by side in one
  simulation, compared at every half clock through the whole browser demo and through 33 million clocks of random programs, inputs and swaps, with
  no difference. A single wrong bit planted in the netlist is caught at once. This shows that two unrelated tools read the source the same way. It
  says nothing about the chip's latches, because an FPGA build uses flip-flops, and the design has not run on a board.

### What went wrong

- The second review found four serious bugs in the packet engine after everything above had passed. One came
  from our own fix for the first review. Most involved something arriving one clock early or late: a byte, an
  end marker or a swap. Our tests had never placed events that precisely. The random
  packet test now does, and catches 13 of 13 bugs planted for it.
- The third review found that a transfer started straight after `STOP` could be lost without a trace, and that
  a host cut off in the middle of a command could disturb the other channel. A proof had covered `STOP`, but asked only that
  the old transfer ended, which a lost new one satisfies. It now also asks that every accepted transfer runs.
- A last bug hunt, by another fresh session, found two faults in Ethernet reception. A good packet was reported as bad if the program
  looked one bit time late, and the end of a quiet line could be taken for the end of the next packet. Our Ethernet program was
  written in a way that avoided both, so every test had passed. Two lines of hardware fixed them, and the layout was done again.
- The review of the newest parts, the SRAM queues, the channel link and the CAN check, found no hardware fault. It did find seven in the CAN program and the
  host software: a ping one byte too long stopped the host. Four are fixed and [three are listed as limits](review-findings-5.md).
- The proof of the guard did not notice when we made the guard ignore `SAFE`. It covered deadlines, pins and vetoes, but nobody had
  written down the main rule. The loader's proof had a similar hole: it trusted the CRC that it was meant to check. The hardware was
  right in both cases. Both rules are now proven, and 40 planted faults check the proofs.
- The motor-control program declared `SAFE` just before the pause between two frames, so a swap there cut the pause from 74 us to as little as
  1.6 us. Its test swapped at one moment, which happened to be a harmless one, until a change in program length moved it. `SAFE` now follows the pause,
  and the test swaps at five moments. The hardware did as told: it cannot know whether a `SAFE` is in the right place.
- A formal check found that a conditional jump could overwrite the loop counter. No
  simulation had noticed.
- The I2C programs passed every functional test while changing data 50 ns after the clock fell, where
  the specification asks for 300 ns. We fixed that by counting instructions, then made the clock three times faster, and the
  fault came back. The programs now take every delay from the timer. The tests measure 400 ns or more, at both clocks.

Full lists: review findings [one and two](review-findings.md), [three](review-findings-3.md) and [five](review-findings-5.md), and the [verification plan](verification-plan.md),
which starts with what is and is not done.

## How AI was used

AI tools wrote nearly all of the hardware, programs, tests and documents. The author set the goals,
chose the protocols and trade-offs, and decided what to keep. The central idea, a safe point before
replacing running logic, comes from the author's MSc thesis on a reconfigurable accelerator.

- OpenAI Codex led the early architecture and hardware. Anthropic's Claude wrote an
  independent set of tests and proofs for it, then led the later work: the packet engine, USB,
  Ethernet and the added protocols.
- Keeping writer and checker apart was the most useful habit. Reviews by a fresh session with its own tests
  found bugs that the session which wrote the code had missed twice.
- AI-written claims needed checking as much as AI-written code. Several documents were out
  of date or too optimistic, and the second review lists and corrects them.

## Known limits

- Simulation only. No board, no real USB port, no real Ethernet link.
- The CAN node sends no error frames and keeps no error counters.
  A wrong last stuffed bit can deliver a frame twice. 1 Mbit/s is too fast for it.
  USB has two endpoints.
- Ethernet has no collision detection or resend, and does not receive while it sends. The host software
  answers ARP and ping, but there is no TCP.
- The I2C target has one address and holds the clock for as long as the host is late. A 50 ns spike at two particular
  moments can cost it a message.
- The test peers are our own models of the published standards. sigrok and Wireshark check that data can be read, not every timing limit,
  and the Ethernet line code has only our own check. Real devices may differ.
- Continuous UART reception at 32 clocks per bit tolerates 2% of speed difference, and
  3% at 115,200 baud.
- The host link carries a byte about every 5 us at best, roughly 200 kB/s.

## Try it

With Python, `cocotb` 2.1.0 and Icarus Verilog. All but the last take one to five minutes each, and the last about 45 minutes on four processors:

```sh
python tests/chip/run.py out/usb test_usb_keyboard      # the chip as a USB keyboard
python tests/chip/run.py out/can test_can               # CAN arbitration
USB_CLOCK_HZ=60000000 python tests/chip/run.py out/demo demo_live_swap  # draws the live swap above
python tests/chip/run.py out/network demo_network       # draws the two networks above
# A PC reads a full-speed USB device throughout, while the other channel goes from Ethernet to CAN and back:
USB_SPEED=full USB_CLOCK_HZ=60000000 ETH_CLOCK_HZ=60000000 python tests/chip/run.py out/showcase test_showcase
bash tests/run_all_chip.sh                              # every chip-level test
```
