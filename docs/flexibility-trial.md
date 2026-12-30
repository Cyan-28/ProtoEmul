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
