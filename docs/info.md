<!---
This file is used to generate the Tiny Tapeout datasheet.
-->

## How it works

This chip emulates serial protocols in software. It has two independent channels,
each with four bidirectional pins and its own small processor. The host uploads a
program of up to 56 instructions, or two halves of 56, to a channel, and that program decides whether
the pins behave as a UART, an SPI controller, an SPI device, an I2C controller or target, a USB
device (low or full speed) or a 10BASE-T Ethernet port.

Each channel holds two program images. The host can write a new image into the
spare bank while the current program keeps running, then ask for a swap. A program
marks the points between transactions with a `SAFE` instruction, and the hardware
only swaps while that marker holds. If the program does not reach a safe point
before a host-set deadline, either the swap is cancelled and the old program carries on, or
the channel stops and reports an error, as the host chose. The other
channel keeps running throughout.

Uploads carry a CRC-16, so the hardware refuses to activate an incomplete or
corrupted image. Each channel also has 2 KB transmit and receive queues in SRAM, a
programmable bit-rate timer, a shift engine and open-drain output support.

Each channel also has a packet line engine. It handles the parts of
a packet protocol that are too fast for instructions: line coding (NRZ, NRZI or
Manchester), bit stuffing, CRC up to 32 bits, sync detection and end-of-packet
markers. Receiving 10BASE-T Ethernet needs a 40 or 60 MHz clock; sending works at 20 MHz. All of these are host settings, so USB and Ethernet use the same hardware.
Packet contents, replies and retries stay in the program.
Protocols not made of whole bytes, such as CAN, use a separate check over single bits.

The host can link the two channels, so that what one receives the other sends. With the program
`ethernet_repeater.asm` on both, the chip joins two Ethernet networks by itself.

`docs/packet-instructions.md` has the details.

The instruction set is in `docs/instruction-set.md`, example programs are
in `programs/`, and the design is described in `docs/architecture.md`.

## How to test

The host interface is SPI mode 0, most significant bit first. SCK high and low
times must each be at least four system clocks. At 60 MHz that allows up to
7.5 MHz.

1. Apply a 60 MHz clock and hold `rst_n` low, then release it.
2. Release a channel from reset, upload a program image, commit it and enable the
   channel. `tools/host/spi_client.py` implements these steps in Python over any
   function that performs one 17-byte SPI exchange.
3. For a UART transmitter, load `programs/uart_tx_8n1_proto.asm` into channel 0
   with a period of 521 clocks. This gives about 115200 baud on `uio[0]`.
4. Queue bytes with the client's `put_byte` and watch them on a serial terminal.

The program memory is lost when the design is deselected or powered off, so upload
the programs again after selecting it.

`test/test.py` runs the whole sequence in simulation: it loads both channels, reads
an emulated SPI device, and replaces that device's program while the other channel
transmits. `tests/chip/` does the same for USB enumeration, a USB keyboard, Ethernet frames and SPI modes 1 to 3.

## External hardware

- An SPI host to load programs, such as the microcontroller on the demo board.
- Pull-up resistors on I2C lines, and on MISO for the open-drain SPI device program.
- For USB, a 1.5 kohm pull-up to 3.3 V and series resistors. The pull-up goes on `uio[1]` (D-) for low speed
  and on `uio[0]` (D+) for full speed.
- For Ethernet, a 10BASE-T transformer and matching network on `uio[0]` and `uio[1]` to send, and a line receiver
  that turns the incoming pair into logic levels on `uio[2]` and `uio[3]`.
- Optional: `uo[2]` and `uo[3]` are high when channel 0 or 1 has a received byte waiting, `uo[4]` and `uo[5]` when
  its send queue is empty, and `uo[6]` and `uo[7]` when it has stopped with a fault.
- `uo[0]` always drives. If the host's MISO line is shared with other devices, add a
  tristate buffer enabled by `uo[1]`.
