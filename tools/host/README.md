# Host software

Python for whatever drives the chip's SPI port. It needs no packages. You supply one function that
swaps 17 bytes over SPI:

```python
def exchange(frame):            # 17 bytes in, the 17 received at the same time out
    ...                         # one chip select, mode 0, most significant bit first
```

SCK can be at most an eighth of the chip's clock: 7.5 MHz at 60 MHz. Nothing here opens a real adapter, and no
adapter has been tried yet. The tests use a simulated one.

## Load a program and use it

This sends one DMX512 frame from channel 0 (see [Adding a protocol](../../docs/new-protocol.md)):

```python
import sys
sys.path[:0] = ["tools/host", "tools/assembler"]
from pathlib import Path
from proto_asm import make_images
from spi_client import SpiClient

client = SpiClient(exchange, depth=64)
client.control(0)                                      # release channel 0 from reset
bank = int(not client.status(0)["bank"])               # load the bank that is not running
text = Path("programs/dmx512_tx.asm").read_text()
client.start(make_images(text, 64, 0, bank, tag=1, period=240))
client.send(0, [0, 255, 128, 0])                       # start code, then three slots
```

To replace the program while it runs, look up `bank` again and call `start` with a new tag. It
handles programs of one or two halves.

| Call | Does |
|---|---|
| `send(channel, data)` | Queues any number of bytes, waiting for space |
| `queues(channel)` | How many bytes wait in each queue, and the packet engine's flags |
| `get_bytes(channel, n)` | Reads `n` bytes that `queues` says are waiting |
| `basic_status(channel)` | `sequencer_fault` and `error`, among others |
| `commit(channel, timeout, keep=True)` | Swaps by hand after `upload`. If no safe point comes in time, the old program carries on |
| `line_setup(words, channel)` | Sets up the packet engine with `line_config.words(...)` and switches it on |
| `clear_tx(channel)` | Discards bytes the program has not taken |

`CommandRejected` means that the chip refused a command and nothing changed. `OutcomeUnknown` means that
no valid reply came, so the command may or may not have happened: look at the status before
trying again. One client must own the link.

## Files

| File | For |
|---|---|
| `spi_client.py`, `spi_host.py`, `dev_image.py` | The client, the 17-byte frames, program images |
| `line_config.py` | Packet engine settings for USB and Ethernet |
| `usb_firmware.py`, `usb_keyboard.py` | The host's part of a USB device, and of a keyboard |
| `can_frame.py`, `lin.py` | CAN bit stuffing and CRC; LIN identifiers and checksums |
| `i2c_read.py`, `i2c_read1.py`, `i2c_combined1.py` | Sessions for the I2C controller programs |

[Older helpers](../../docs/development-notes/host-helpers.md) describes the I2C sessions and an FPGA echo check. Run the unit
tests with `python -m unittest` in this folder.
