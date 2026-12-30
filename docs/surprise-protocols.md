# Protocols the chip was not designed for

Protocols added after the hardware was fixed, with programs and settings only (CAN only in
part). The [I2C target](#i2c-target) and [LIN](#lin-from-the-documents-alone) came last and have their own sections.
DMX512 is the worked example in [Adding a protocol](new-protocol.md). MIDI and Modbus RTU needed no program of their own:
they are the UART programs at 31,250 and 115,200 baud, with messages and checksums made by the host (`test_uart_family`).
Nothing in `src/` changed for them. Three of the instructions they suggested (`JPIN`, a
timed pin wait with `STOP`, and `POPS`) were added afterwards, and the PS/2 and infrared
receivers now use the first two. So were host commands that move four bytes. Each has a chip-pin test in `tests/chip/` against a peer
written from the published protocol. Everything here is simulation with the RTL; nothing has
been tried on real devices or on the hardened netlist. The table was measured at 20 MHz except
for WS2812; the next section covers the faster clocks.

## Results

| Protocol | Program | Words of 48 | Measured at the pins | Published limit |
|---|---|---|---|---|
| 1-Wire controller | `onewire_controller.asm` | 29 | Reset 500.2 us; write-0 low 65.5 us; write-1 low 5.2 us; read sampled about 10 us after the edge; shortest slot 70.7 us; recovery at least 5.2 us | 480-960; 60-120; 1-15; before 15; 60 or more; 1 or more (DS18B20) |
| WS2812, 8-bit colour | `ws2812_24bit.asm` | 26 | At 60 MHz: high 317 / 683 ns with no jitter, low 833-933 / 467-567 ns for 0 / 1 | High 250-500 / 650-850, low 700-950 / 450-600 (common to WS2812 and WS2812B) |
| WS2812, 4-bit colour | `ws2812_12bit.asm` | 43 | The same | As above |
| JTAG controller | `jtag_controller.asm` | 28 | TCK 2.5 MHz at most; TMS and TDI setup 150 ns, hold 200 ns; works with TDO 90 ns late | Set by the target; no common figure |
| SWD host | `swd_host.asm` | 48 | At 60 MHz SWCLK up to 6 MHz, phases of 33 ns or more, setup 100 ns, hold 33 ns; works with SWDIO 60 ns late; longest pause inside a transfer 330 us | Phases 10 ns to 500 us (ADIv5) |
| NEC infrared, send | `nec_ir_tx.asm` | 45 | Carrier 37.88 kHz; every mark and space within 1.6% of nominal | 38 kHz; 9, 4.5, 2.25, 1.6875 and 0.5625 ms |
| NEC infrared, receive | `nec_ir_rx.asm` | 34 | Accepts a remote 5% slow with marks 0.1 ms long, and 5% fast with marks 0.05 ms short | As above |
| PS/2 host, both ways | `ps2_host.asm` | 45 | Clock held 107 us to ask for the bus; data changed only with the clock low; device clock 12.5 kHz | At least 100 us; only while the clock is low |
| MDIO controller | `mdio_controller.asm` | 34 | MDC 1.18 MHz, low 400 ns, high 450 ns, setup 350 ns, hold 500 ns; works with a PHY 300 ns late | 2.5 MHz; 160; 160; 10; 10; 300 (802.3 clause 22) |
| CAN 2.0A sender | `can_tx.asm` | 36 | 125 and 500 kbit/s, edges within 0.1% of a bit; sampled 76% / 65% into the bit by design | See below |
| CAN 2.0A listener | `can_listen.asm` | 20 | Same rates | See below |

## At other clocks

The same programs were run again from a 60 MHz clock, the one that full-speed USB and Ethernet
can share. 1-Wire, PS/2 and MDIO needed only their settings scaled, because they take
every delay from the timer. JTAG, SWD and WS2812 had counted instructions as delays and failed. They
now use the timer too. CAN needed settings worked out again, as part of each bit is instructions.
The lesson for a new program: use `QUALIFY` or `RXFER` for a delay, never `NOP`.
The I2C programs, which are older, held data with `NOP`s too. They and `ethernet_10base_t_tx.asm`
now take every delay from the timer, and are tested at 20 and 60 MHz.

A faster clock also speeds up the host link. At 40 and 60 MHz the 8-bit WS2812 program sent
24 LEDs with no pause.

What the tests also show, and what each one does to prove that it can fail:

| Test | Also covered | Deliberate faults that it notices |
|---|---|---|
| `test_onewire` | ROM and scratchpad CRC, slots of 3 and 5 bits, early, late and missing presence, 2 us rise time | Short write-0, long write-1, short reset, late sampling |
| `test_ws2812` | Several frames, a strip that latches after 50 us | A slow edge, half the bits missing, giving up when the host is late |
| `test_jtag` | IDCODE, instruction scan, a 37-bit register, bypass, the whole TAP state machine | TMS never raised, TMS wired to TDI's bit, TDO later than half a cycle |
| `test_swd` | JTAG-to-SWD switch, writes, WAIT, FAULT, bad parity both ways | No line reset, missing turnaround, host holding SWDIO during the reply |
| `test_nec_ir` | Repeat code, interference, both directions at once | Short leader sent, short leader received, late sampling, wrong carrier |
| `test_ps2` | Ten keys with nobody reading, a command during a key, clock interference | Bus asked for too quickly, data moved with the clock high, a refused byte |
| `test_mdio` | An absent PHY, a write to another PHY | 31-bit preamble, short clock low, PHY too slow |
| `test_can` | See below | Arbitration ignored, a clock 0.4% fast against the listener |

## What did not fit, or needs care

**WS2812.** The wire takes a byte every 10 us. Commands that queue four bytes deliver one
every 14 us at the host link's 2.5 MHz limit. (These tests first used one byte per command,
56 us each: strips longer than 10 LEDs then had pauses of up to 47 us.) So, at 20 MHz:

- With 4-bit colours a queued byte lasts 20 us. 30 LEDs go out with no pause, and longer
  strips should too, as long as the host keeps up.
- With 8-bit colours, 8 LEDs go out with no pause. 24 LEDs had nine pauses of up to 18 us,
  below the 50 us after which some parts latch.
- If the host stops for more than about 100 us in a frame, the program ends it. The host must
  then clear the send queue.

**JTAG.** Commands cover four cycles or whole bytes, so odd lengths are padded in
Run-Test/Idle. The host link, not TCK, limits throughput.

**SWD.** The program decides whether to clock the data phase from the ACK, but the host
checks parity and sends a write's data. That round trip is the 330 us pause. A slower host
would pass ADIv5's 500 us.

**PS/2 and infrared receive.** A device that disappears in the middle of a frame no longer
matters: both programs drop the part they had after a time limit and take the next frame
correctly, which the tests check. A PS/2 command sent with no device attached still waits
for ever. The host must give up and swap the program with a deadline.

A keyboard giving way in the middle of a byte did not occur in the PS/2 test.

**1-Wire.** Standard speed only. No strong pull-up for parasite-powered conversions. A ROM
search is possible with one-bit slots but was not tested.

**CAN.** The listener here cannot acknowledge. `can_node.asm`, written later with the instructions for a check over
single bits, can: see below.

## I2C target

`programs/i2c_target.asm` makes the chip an I2C device with one 7-bit address, at 100 and
400 kHz. It fills both halves of a program: 48 and 48 words. It was written later than the
rest of this page, for a 60 MHz clock. The first half waits for a START and compares the
address, and the second is the whole of a transaction with us.

| Measured at the pins, UM10204 table 10 | Standard mode | Fast mode | Limit |
|---|---|---|---|
| SDA held after SCL falls | 418 to 666 ns | 419 to 581 ns | At least 300 ns, bridged by the device (note 3) |
| Data and acknowledgement valid after SCL falls, with the slowest rise allowed | 1,483 ns | 748 ns | 3,450 / 900 ns |
| Set-up before the clock is let go, after a wait for the host | 1,450 ns | 550 ns | 250 / 100 ns |
| The program lets go of the clock when the host keeps up | 2,116 ns | 1,131 ns | 4,700 / 1,300 ns, or the clock is stretched |

The controller in `test_i2c_target.py` follows the shortest low time by the shortest high time,
which is 526 kHz in Fast mode and 115 kHz in Standard mode, so it is harsher than a legal bus.

**What the host sees.** Two bytes for each event: a value, then what it is. The events are a
write or a read beginning, a byte written, and the end. Bytes to be read are queued, and one
leaves the queue only when the controller asks for it.

**When the host is late** the program holds the clock low: before it acknowledges a byte if the
receive queue is full, and before a data bit if the send queue is empty. It does not refuse
instead, because a register read needs the host to see the register number first, and
that takes tens of microseconds. Nothing limits the wait. If the host stops for good, the bus hangs
until it resets the channel, which releases both wires. A time limit did not fit.

**Swapping.** SAFE is declared only while the program watches for a START, so other targets' traffic
does not delay a swap. During a transaction with us the chip refuses to start loading. Once loading
has started, our address is not acknowledged until the new program is complete, about 2 ms with
the test's host.

**What the tests cover.** Both modes, with data that moves in the same instant as the clock falls and
as late as the set-up time allows; refused addresses; register reads; STOP and repeated START
after every number of bits; a full and an empty queue; three program changes during another
target's messages. A 50 ns spike was put at 100 places in the clock cycle and after a START, on
each wire. They notice eleven faults planted in the program: short hold, wrong address, STOP, repeated START or NACK
ignored, no acknowledgement, short set-up, bytes dropped when full, SAFE inside a transaction, data
taken for a START, and no clock filter.

**Limits.**

- Two weak places for spikes, of up to about 70 ns each: SDA is looked at once in each bit, and SCL
  once straight after the first START. A spike there costs that message. The next one works.
- At most 16 events fit in the receive queue: an address and 15 bytes, if nobody is reading.
- One address, set by two constants in the program. No general call, 10-bit addresses, device
  ID or SMBus time limit. Fast mode Plus was not tried.
- After the last byte of a read the end is reported at the controller's NACK, not at the STOP.
- RTL simulation at 60 MHz only, on channel 1.

**Effort.** The first version passed the basic transfers at its first run, and stretched a Fast mode clock
by 25 ns. Four more changes followed: timing (one), and spikes (three). The spike sweep found
faults that a random test had only hinted at: a filter's leftover timer delayed the next look
until a START had passed. What was awkward:

- There is no call and return, so the code that takes one bit and watches for START and STOP is in both
  halves, over 20 words each time.
- There is one timer and no wait for "either pin changes". Watching two wires is a polling loop, and
  each filter needs four words.
- No condition tells whether the receive queue has room, so refusing a byte when it is full
  was not possible without the packet engine. Holding the clock was.
- The state is kept in spare bits of `A` that move along with the data, as there is no other
  register.

## LIN, from the documents alone

Everything else on this page was written by sessions that knew the hardware. To see whether these documents are enough,
a fresh AI session was asked to add LIN 2.x, the low-cost car bus. It had the documents, the assembler, the host software,
the older programs and the test bench, and was told not to open the hardware source. By its own account it did not.

It succeeded. `lin_responder.asm` (39 + 45 words) answers one identifier and receives another, and
`lin_commander.asm` (44 + 19 words) runs the bus. The responder took four versions. The commander passed at its first run. `tools/host/lin.py`
works out parity and checksums. The bus model in `test_lin.py` was written from the LIN 2.2A specification by the same session, but
shares no code with the helper. The tests notice 15 of 15 faults planted in the programs.

The session also listed what the documents got wrong or left out: operand limits, where received bits land in
`A`, that `XFER` cannot drive an open-drain wire, when `GOOD` is meaningful, and how to use the bench. Those are now corrected,
and the page on [adding a protocol](new-protocol.md) exists because of it.

**Limits.** Most tests run at 200 kbit/s, ten times the real rate, to save time. One runs at 20 kbit/s. There is no automatic baud rate
detection and no sleep or wake-up. A frame takes longer than the longest swap deadline, so ask with `keep=True`.
Simulation only, and one session is one trial, not a measurement.

## CAN 2.0 in detail

### What works today

*Sending.* The host works out the CRC and stuffs the bits (`tools/host/can_frame.py`), and
queues the frame as line bits. The program waits for the bus to be idle, sends, reads every bit
back, and stops at the first that differs. A sender puts out recessive bits in the ACK slot
and in the part of the identifier where it can lose, so that one rule gives both arbitration
and ACK detection. The position it reports tells the host which it was. Bits are placed by the
timer, so the program adds no jitter.

*Listening.* The other channel passes on raw line bits. The host removes stuffing and checks
the CRC.

Tested at 125 and 500 kbit/s with two model controllers whose clocks were 0.1% fast and slow:
frames of 0 to 8 bytes, one with 22 stuffed bits, losing and winning arbitration on the last
identifier bit after a simultaneous start, and a frame nobody acknowledged.

Limits of these two programs:

- The listener aligns only to the start bit. It samples 68% (125 kbit/s) or 75% (500 kbit/s)
  into a bit, so over the 130 bits of a long frame it tolerates about 0.2% of clock difference.
  Crystals are far inside that; ceramic resonators are not.
- At 500 kbit/s a byte arrives every 16 us, close to the 14 us the host needs to read one.
  Three short frames back to back are received; a bus kept full of traffic was not tested.
- If another node starts first, the sender waits rather than joining arbitration late.
- 11-bit identifiers only were tested. 29-bit frames are longer than the queue
  scheme was checked for. Remote frames were not tested.

### A node that acknowledges

`programs/can_node.asm` came later, with one addition to the hardware: the
[check over single bits](packet-instructions.md#a-check-over-single-bits), which is item 3 of the list at the end of this page.
It fills both halves of one channel. It receives, removes the stuffing, checks the CRC, acknowledges in time, aligns itself to every edge
from recessive to dominant, and sends with arbitration. It takes 11 and 29-bit identifiers, and when
another node wins it receives and acknowledges that frame, then sends its own. The host part is `tools/host/can_node.py`.

It is tested as the only node that acknowledges, and beside another one. Limits:

- It sends no error frames and keeps no error counters. A damaged frame is left unacknowledged, and its sender repeats it.
- It sends its own frame again for as long as nobody acknowledges it. The host can stop that by loading the program again.
- One rare way to get a frame twice is in the [latest review](review-findings-5.md#limit-of-the-can-program).
- Bit rates of 50, 100, 125, 250, 400 and 500 kbit/s are tested. `can_timing` refuses those that the program cannot keep up with, such as 1 Mbit/s.
- The host still stuffs the bits and works out the CRC of what it sends.

### What a full CAN node needed

This was written before that program. It is the case for the hardware that was added.

| Need | Today | Missing |
|---|---|---|
| Stuffing after five equal bits of either level | Host, when sending. The line engine inserts a 0 after 1s only | A run counter over equal bits, both ways |
| Bit-by-bit arbitration | Works in the sender program | Nothing for sending. Taking over as receiver of the winning frame needs the second channel |
| Seeing the ACK | Works | Nothing |
| Giving the ACK | Impossible | CRC and stuffing removed on the chip: the answer is due about 1.25 bits after the last CRC bit is sampled, 2.5 us at 500 kbit/s, and one host command takes 56 us |
| Resynchronisation | Start bit only | Realignment on later falling edges. The line engine has it, but see the next two rows |
| CRC-15 | Host. Instructions have no exclusive-or, and can set but not clear a bit | Access to a CRC register. The line engine's CRC can be set to this polynomial |
| Lengths | The line engine works in whole bytes | A CAN header is 19 bits and the CRC 15, so a frame is never whole bytes |
| One-wire receive | The line engine reads a pair, and takes both-low as the end of a packet | A single-ended mode, with the end given by a run of 1s |
| Listening while sending | The line engine ignores its input while it sends | Comparison of sent and received bits |
| Error flags and counters | Not done. A sender only lets go of the bus | A program could send the six dominant bits; counters belong in host software |

A receiver that acknowledges is therefore not a small change to the line engine: it needs
the last four rows of hardware work together, and a one-bit start marker instead of eight.
The cheaper route is changes 1 to 3 below, which would let a program at 125 kbit/s (160
instructions a bit) attempt it. Whether that fits in 48 words has not been shown.

## Hardware changes worth considering

Items 1, 2, 4 and 5 have since been added, item 4 for reading as well; the rest have not. None was required: all of the
above first ran without them. They are ranked by how many protocols
they help for their cost. Flip-flop counts are estimates from reading the RTL; nothing was
synthesised. "0" means decode logic only.

| Rank | Change | Helps | Flip-flops |
|---|---|---|---|
| 1 | Branch on a pin's level without using `A` (`JPIN p, v, t`). The space under opcode `f` with bit 11 set is free and large enough | PS/2, NEC receive, CAN | 0 |
| 2 | A wait that ends at the pin level or when the timer runs out, using a free code next to `SAMPLESHIFT`, plus a way to stop the timer. With 1, the program can tell which happened | PS/2, NEC receive, 1-Wire, I2C clock stretching, CAN resynchronisation | 0 |
| 3 | An instruction that feeds one bit of `A` into a CRC register, and a condition for zero, sharing the line engine's polynomial setting and its idle sending register | CAN, 1-Wire (CRC-8), SWD and PS/2 (parity is a one-bit CRC), and any other protocol with a CRC | About 2 shared, but then not while the other channel runs a packet protocol; about 64 with a 32-bit register in each channel |
| 4 | A host command that queues up to four bytes | WS2812 (no pauses at any length with 4-bit colours, and up to about 17 LEDs with 8-bit), CAN at 500 kbit/s, JTAG and SWD throughput | About 3: a byte counter, as the request is already held |
| 5 | A `POP` that shifts the byte into `A` instead of replacing it, as `LGET` does | WS2812, SWD writes, MDIO, CAN | 0 |
| 6 | One level of call and return | WS2812 4-bit, SWD and NEC send, which are within three words of full and repeat code | 14 (a 6-bit address and a flag in each channel) |
| 7 | Stuffing of either level in the line engine, and single-ended receive ended by a run of 1s | CAN and HDLC-like links | About 6, but CAN needs more than this |

Items 1, 2 and 5 are the best value. Item 4 was the only one that removed a limit seen in
these tests on a protocol that otherwise worked. Item 7 is not worth doing on its own.
