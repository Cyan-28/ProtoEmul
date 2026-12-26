<!---
This file is used to generate the Tiny Tapeout datasheet.
-->

## How it works

This chip emulates serial protocols in software. It has two independent channels,
each with four bidirectional pins and its own small processor. The host uploads a
program of up to 32 instructions to a channel, and that program decides whether
the pins behave as a UART, an SPI controller, an SPI device or an I2C controller.

Each channel holds two program images. The host can write a new image into the
spare bank while the current program keeps running, then ask for a swap. A program
marks the points between transactions with a `SAFE` instruction, and the hardware
only swaps while that marker holds. If the program does not reach a safe point
before a host-set deadline, the channel stops and reports an error. The other
channel keeps running throughout.

Uploads carry a CRC-16, so the hardware refuses to activate an incomplete or
corrupted image. Each channel also has four-byte transmit and receive queues, a
programmable bit-rate timer, a shift engine and open-drain output support.

Instruction encodings are in `tools/assembler/proto_asm.py`, example programs are
in `programs/`, and the design is described in `docs/architecture.md`.

## How to test

The host interface is SPI mode 0, most significant bit first. SCK high and low
times must each be at least four system clocks. At 10 MHz that allows up to
1.25 MHz.

1. Apply a 10 MHz clock and hold `rst_n` low, then release it.
2. Release a channel from reset, upload a program image, commit it and enable the
   channel. `tools/host/spi_client.py` implements these steps in Python over any
   function that performs one 17-byte SPI exchange.
3. For a UART transmitter, load `programs/uart_tx_8n1_proto.asm` into channel 0
   with a period of 87 clocks. This gives about 115200 baud on `uio[0]`.
4. Queue bytes with the client's `put_byte` and watch them on a serial terminal.

The program memory is lost when the design is deselected or powered off, so upload
the programs again after selecting it.

`test/test.py` runs the whole sequence in simulation: it loads both channels, reads
an emulated SPI device, and replaces that device's program while the other channel
transmits.

## External hardware

- An SPI host to load programs, such as the microcontroller on the demo board.
- Pull-up resistors on I2C lines, and on MISO for the open-drain SPI device program.
- `uo[0]` always drives. If the host's MISO line is shared with other devices, add a
  tristate buffer enabled by `uo[1]`.
