# USB Power Delivery sink on the CC wire

`programs/usbpd_sink.asm` (36 + 47 words), `tools/host/usbpd.py`, `tests/chip/test_usbpd.py`. 60 MHz, one channel.
RTL simulation only, digital levels. Needed outside: a CC driver for about 1.1 V, off when released (pin 0), a
comparator (pin 1), Rd and VBUS circuits.

The chip samples three quarters into each bit, and BMC-encodes what it sends. The host does 4b5b, CRC-32 and
meaning. The chip cannot check CRC-32 on decoded bits, so GoodCRC waits for the host: a microcontroller beside
the chip, **not** a USB-to-SPI adapter.

| Measured at the pins | Value | Limit |
|---|---|---|
| Message end to GoodCRC (SPI 7.5 MHz, ideal host) | 36 to 38 us | at most 195 us (1) |
| Same, host adds 100 us / 200 us | 137 / 237 us | the second fails, as it should |
| Bit sent | 3.33 to 3.45 us | 3.03 to 3.70 us (2) |
| Source rates received | 270, 300, 330 kbit/s | 270 to 330 (2) |
| Gap before sending | at least 26 us | 25 us (2) |
| Hold low; let go after end | 1.7 us; 5.0 us | 1 to 23; at most 23 us (2) |

(1) onsemi FUSB302B data sheet. (2) TI TUSB422 timing table. The specification itself was not read; message
formats and retry counts come from knowledge of it.

**Does not work.** No collision detection, SinkTx check or sending of Hard Reset. Sends at most four objects.
Resends and timers are the host's (the resend is untested). A swap waits for a message to end; while the second
half then loads, the chip cannot answer. A host that queues half a reply costs one preamble, and the chip hears
nothing until the rest arrives or is cleared.

**Awkward.** Sending needs a second half. With no exclusive-or or pin toggle, the bit coder appears twice, and
decoding received bits is left to the host. One first delay serves both the receive timeout and the gap between
`XFER`s.

**Documents.** They do not say on which clock a transfer counts as finished, which seamless `XFER`s depend on.
