# DShot600, from the documents alone

`dshot600.asm` (43 of 48 words) sends and repeats. `dshot600_bidir.asm` (47) reads the eRPM reply but does **not** repeat.

| Simulated, 60 MHz | Measured | Published ([brushlesswhoop](https://brushlesswhoop.com/dshot-and-bidirectional-dshot/)) |
|---|---|---|
| High for a 0 | 617 ns | 625 ns |
| High for a 1 | 1283 ns (+2.7%) | 1250 ns |
| Bit | 1650-1683 ns | 1667 ns |
| Frame to frame, repeating | 98-99 us | gap required, no figure |
| Reply rate accepted | 10% slow to 10% fast | 750 kbit/s |
| Reply delay accepted | 20-45 us | 30 us |

No tolerance is published for sent bits; the tests allow 5%.

**If the host stops.** Plain: the last throttle is held for 255 frames (25 ms), then motor stop is sent for ever. Only a stop frame re-arms (pin 1 shows armed). Reset, load and swap start disarmed. A dead chip or wire is left to the speed controller's signal-loss timeout, which is not modelled. Bidirectional: frames simply cease.

**Does not fit: repeat with telemetry.** `READRX` overwrites `A`, the only place a frame can be kept. `POPT` with `REWIND` could keep it in the queue, but returns one byte and replaces `A`; splitting the send into two halves was not tried. A second 16-bit register would fix it.

**Awkward.** When repeating, the loop counter counts repeats, so the CRC unit counts the 16 bits (the host loads check words). The reply is oversampled, 112 samples, and `tools/host/dshot.py` fits the bit length.

**Documents.**
- `PACKET` reads false just after a `POP`: three `NOP`s are needed. "A byte is ready a few clocks after it is written" does not say this.
- Which bit `XFER` sends first with MSB first (bit width-1) is not stated.
- Nothing warns that receiving costs the accumulator.
- The published page says the reply checksum is not inverted; Betaflight's decoder expects it inverted, as used here.

Not tried on a real speed controller.
