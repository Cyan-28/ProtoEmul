# Flexibility trial: protocols drawn at random

How well does the finished chip take a protocol that nobody chose for it? Four protocols are drawn
at random from a list, and each is given to a fresh AI session that is asked to write it from the documents alone.
The list, the rules and the way of drawing were committed before the draw, and the draw before any program.

## Rules

1. The hardware is frozen at commit `c567b2a`. Nothing in `src/` may change.
2. Each session gets the documents, the assembler, the host software, the existing programs and the test bench.
   It is told not to open the hardware source. Published specifications may be read.
3. One session for each protocol. It works until its tests pass, or it can say why the protocol does not fit.
4. The peer in each test is written from the published protocol, and faults are planted to show that the tests can fail.
5. No second draw. Every result is reported here, including failures and partial results.

## The list

Protocols already in this repository are left out, and so are those that need more than the eight pins
(such as parallel displays). Nobody checked beforehand whether these fit, and some may not.

| No. | Protocol | No. | Protocol |
|---|---|---|---|
| 0 | SENT (SAE J2716) | 10 | DHT22 humidity sensor |
| 1 | DALI lighting (IEC 62386) | 11 | SD card, native 1-bit mode |
| 2 | DCC model railway | 12 | ARINC 429 |
| 3 | S/PDIF audio | 13 | MIL-STD-1553 |
| 4 | I2S audio | 14 | IrDA SIR |
| 5 | DShot600 motor control | 15 | USB Power Delivery (BMC) |
| 6 | RC-5 infrared | 16 | HDLC, bit-synchronous |
| 7 | Wiegand | 17 | Smart card, ISO 7816-3 T=0 |
| 8 | SDI-12 | 18 | MIPI RFFE |
| 9 | Nintendo 64 controller | 19 | TM1637 display driver |

## The draw

The random numbers are those of round 6773235 of the public [drand](https://drand.love) beacon (default chain), which had
not been published when this was committed. `tools/draw_protocols.py` sorts the 20 numbers by
SHA-256 of the round's `randomness` text, a colon and the number. The first four are drawn.

Round 6773235 gave `ed72c3f5ce6935d3870c3a70d67f4e7abe4850c8343994856edd38b9b49f6a46`, so the four are:

- **19**, TM1637 display driver
- **9**, Nintendo 64 controller
- **5**, DShot600 motor control
- **15**, USB Power Delivery (BMC)

## Results

Three of the four work and the fourth works in part. All in RTL simulation at 60 MHz: no real device was tried.

| Protocol | Result | Words of 48 | Versions | Measured, against published |
|---|---|---|---|---|
| [TM1637](flex-tm1637.md) | Works: display writes, key reading | 46 + 40 | 2 | Clock 4.2 us, at least 2; set-up and hold over 1 us, at least 0.1 |
| [Nintendo 64](flex-n64.md) | Works at both ends: console and controller. Not the accessory port | 48; 46 + 30 | 1 of each | Pulses 1.03 and 3.02 us, 1 and 3; reply in 1.4 to 1.8 us, within 7 |
| [DShot600](flex-dshot.md) | **In part.** Sends and repeats throttle, or reads the motor's speed reply, but not both in one program | 43; 47 | about 7 in all | Pulses 0.62 and 1.28 us, 0.625 and 1.25 |
| [USB Power Delivery](flex-usbpd.md) | Works as a sink, up to an agreed contract. The host checks the CRC, so it must be a microcontroller beside the chip | 36 + 47 | 2 | Acknowledges in 36 to 38 us with an ideal host, at most 195 |

Each session said that it had not opened the hardware source, which is its own account. Afterwards all the tests were run again in full
by the session that set the trial, with the programs unchanged.

**What limited them.** Space, first: five of the six programs use over 90% of a bank or need two. Two sessions wrote the same few
instructions several times for want of a call. Two wanted a second register or counter, and that is why DShot600 is only partial. One wanted exclusive-or.

**What the trial does not show.** Four is a small sample, and all from one family of AI model. The peers were written by the same sessions
as the programs, so a misread specification would be wrong in both. The Power Delivery session worked from data sheets of
other chips, not from the specification itself.

**What the documents lacked**, now added: a wait with a time limit, how long `QUALIFY` really takes, the first bit of `XFER`, and what
`TXDATA`, `PACKET` and `LOOP` do in corner cases.

## What we changed because of it

The trial ran on the chip as it stood. Afterwards the hardware gained what the sessions had missed, none of it tied to a protocol: 64 words a bank in place of 48,
one level of call and return, a spare register (`COPY`, `SWAP`), and `ADDI` and `XORI`.

`programs/dshot600_full.asm` then does what did not fit before, in 58 words: it repeats the throttle without the host and reads the motor's speed after
each frame. If the host goes silent, the motor is stopped after 38 ms. It was written by the session that designed the changes, so it shows
that the gap is closed, not that a newcomer would close it. If the host takes over 100 us to read a reply, the next one is skipped.
