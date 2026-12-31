# Packet instructions and the line engine

This extends the base [instruction set](instruction-set.md) for packet protocols. It is present when the
core is built with `EXTENDED=1`, as the chip is. The assembler, `tools/assembler/proto_asm.py`,
is the reference for encodings.

## Who does what

| Part | Job | Changed by |
|---|---|---|
| Line engine | Symbols, line code, bit stuffing, CRC, sync, end marker | Host settings |
| Program | Which packets to accept, what to reply, retries, framing bytes | Uploading a program |
| Host software | Meaning of the data | Host code |

The hardware contains no USB or Ethernet names, packet types or state machines.
A new packet protocol needs new settings and a new program, not new hardware,
provided it fits the limits at the end of this page.

## Queues with undo

A program can take or store bytes tentatively, then confirm or undo the group.

| Instruction | Effect |
|---|---|
| `POPT` | Take a byte from the send queue, but keep its space |
| `KEEPTX` / `REWIND` | Release those bytes / make them available again for a retry |
| `PUSHT` | Store a received byte that the host cannot see yet |
| `KEEPRX` / `DROPRX` | Show the group to the host at once / discard it |

Plain `POP` and `PUSH` still act immediately and confirm any earlier tentative
bytes on their side. `PUSHT` never waits: if the queue is full the group is marked
bad and `GOOD` reads false. `KEEPRX` would still show the bytes that did fit, so test `GOOD`
first. `GOOD` always reads false with the line engine off. A program without the engine must start a group only when `RXEMPTY`
is true, and keep it to 2,040 bytes. Swapping programs undoes whatever is unconfirmed.

Each channel's queues hold 2 KB each way in one SRAM block. The host can count on room for 2,040 bytes to
send. A byte is ready a few clocks after it is written; programs simply wait, as for any byte.

With "counted" set in the engine's control word, each group the program keeps reaches the host with its
length in front: two bytes, low byte first. The host can then tell frames apart.

## The channel link

With "link" set in a channel's control word, the bytes it receives go to the other channel's send queue
instead of to the host. The programs do not change: one stores bytes, the other sends them. The link works
in either direction or both, moves a byte in a few clocks, and stops while the other queue is full.
Meanwhile the host's reads of the one queue and writes to the other answer `WOULD_BLOCK`, and its other
commands work as usual. `SpiClient.link()` and `line_setup(link=True)` set it.

The link holds one byte of its own. Turning it off, or clearing the send queue (`0x32`), discards that byte.
Replacing a program while a frame is crossing can leave part of the frame in a queue. To start clean, turn
the link off, replace the programs with their queues flushed, and turn it on again.

## Line instructions

Each channel has its own line engine, which the host must switch on first. With it off they
stop the program with a fault.

| Instruction | Effect |
|---|---|
| `LNEXT` | Wait for the line engine to be idle, discard old input, clear the accumulator |
| `LGET` | Wait for a byte and shift it into the accumulator, or for the packet's end |
| `LPUT n` / `LPUTA` | Send a constant / the accumulator's low byte |
| `LEND` / `LENDCRC` | End the packet without / with its CRC |

If the program supplies a byte too late, the packet is cut short, the rest of it is
ignored up to its `LEND`, and `UNDERRUN` reads true. `SAFE` waits until the line
engine has finished sending, so a program is never replaced during its own packet.

## Decisions

`SKEQ n` and `SKNE n` skip the next instruction if the accumulator's low byte is, or
is not, `n`. `SETLOOPA` loads the loop counter from the accumulator's low byte.
`POP`, `POPS`, `SETLOOPW` loads it from a two-byte length in the send queue, up to 2047. `JIF` and `JNOT`
branch on a condition:

| Condition | True when |
|---|---|
| `END` | The last `LGET` found the end of the packet |
| `GOOD` | That packet passed its CRC, stuffing and length checks, and every `PUSHT` fitted |
| `PACKET` | The send queue holds a length byte and that many bytes after it |
| `TXDATA` / `RXEMPTY` | The send queue has a byte / the host has read everything |
| `UNDERRUN` | The last packet sent was cut short |
| `MATCH0` / `MATCH1` | The accumulator's low 16 bits equal a word the host set |

Bytes taken with `POPT` do not count for `TXDATA` or `PACKET`. After a `POP`, allow three clocks before testing `PACKET`: it reads false
for a moment while the queue fetches the next byte.

All of them work with the line engine off, except `END`, `GOOD` and `UNDERRUN`, which describe its packets.

## A check over single bits

Protocols that are not made of whole bytes, such as CAN, cannot use the line engine. A program can take their
line apart itself, a bit at a time, and leave the CRC and the stuffing to these. They work with the engine off.

| Instruction or condition | Effect |
|---|---|
| `CHECKNEW` | Start again: the CRC at its starting value, and no bits seen |
| `CHECKBIT` | Take the accumulator's lowest bit. A stuffed bit is shifted back out; any other goes into the CRC |
| `READCHECK` | Copy the CRC into the accumulator, with the bit to send first at the bottom |
| `JIF STUFFED` / `JNOT STUFFED` | Whether the last bit taken was a stuffed one |
| `JIF CHECKED` / `JNOT CHECKED` | Whether the CRC equals the residue, and no run of equal bits was too long |

The host sets the polynomial, starting value, residue and run length with the same words as for the line engine
(`line_config.can()` is an example). The CRC has up to 16 bits, and the polynomial has its highest power at the
bottom. A run length of `n` means that after `n` equal bits, of either level, comes one of the other level; 0 turns
that off. With the polynomial 1 the CRC is even parity.

## Host commands

| Command | Effect |
|---|---|
| `0x40` | Write setting 0-10 of a channel's line engine; see `tools/host/line_config.py` |
| `0x34`-`0x37` | Queue 1 to 4 bytes. They fill the low end of the argument, first byte highest; the rest must be 0 |
| `0x38`-`0x3b` | Read 1 to 4 bytes, returned in the same order |
| `0x3c`-`0x3f` | Queue 1 to 4 bytes as `0x34`-`0x37` do, but hide them from the program |
| `0x33` | Show the program all hidden bytes at once. An ordinary write does so too |
| `0x32` | Discard bytes waiting in a channel's send queue |
| `0x00`, page 2 | Queue levels and line engine flags, including a long both-low condition (USB reset). Levels stop at 63 here |
| `0x00`, page 3 | Full queue levels: received in bits 16 to 31, waiting to be sent in bits 0 to 15 |

Reads and writes of several bytes do all or nothing: without enough space or data the
answer is `WOULD_BLOCK` and nothing has moved. If a program change empties the queue during
one, the result is as if the change came just before or just after it, never a mixture.
At the 7.5 MHz limit of a 60 MHz clock they carry a byte about every 5 us, against 19 us for the single-byte commands.

Settings can change only while the engine is off. The exceptions are the two match
words (settings 8 and 9) and the control word (setting 10). Its bits are: 0, engine on; 1, counted;
2, clear the both-low flag; 3, link. The last three work with the engine off too.

## Status wires

Three outputs for each channel let the host wait for a wire instead of asking over SPI:

| Pins | High when |
|---|---|
| `uo[2]`, `uo[3]` | Channel 0, 1 has a received byte for the host to read |
| `uo[4]`, `uo[5]` | Channel 0, 1 has nothing left in its send queue |
| `uo[6]`, `uo[7]` | Channel 0, 1 has stopped with a fault or a failed program change |

## Examples

| Program | Size | Tested in simulation |
|---|---|---|
| `usb_device.asm` | 36 and 23 of 56 (two halves) | Low speed, 1.5 Mbit/s, at 20, 40 and 60 MHz, and full speed, 12 Mbit/s, at 48 and 60 MHz. At low speed: enumeration by an independent host model at -1.5%, 0 and +1.5% bit rate, with a damaged packet, a lost acknowledgement, a bus reset, an abandoned request, a live program swap and a UART on the other channel. The same program as a USB keyboard: see below |
| `ethernet_10base_t.asm` | 46 and 32 of 56 (two halves) | Both directions at 40 and 60 MHz: messages of 1 to 255 bytes, in frames padded to anything up to the longest allowed, received with up to 9 ns of random shift on every edge and 200 ppm of clock error; damaged, cut, foreign and oversized messages refused; replies and link pulses sent in between; recovery from spikes and stuck wires |
| `ethernet_frames.asm` | 38 and 19 of 56 (two halves) | Whole Ethernet frames to and from the host at 60 MHz. With `tools/host/network.py` the chip answers ARP and ping, up to the longest frame, and ignores damaged, foreign and malformed packets |
| `ethernet_repeater.asm` | 29 and 17 of 56 (two halves) | On both channels with the link on: two Ethernet networks joined by the chip alone. A ping crosses and returns; frames of 60 to 1,514 bytes, several in a row, and both sides sending at once; damaged frames go nowhere |
| `can_node.asm` | 56 and 56 of 56 (two halves) | A CAN 2.0A and 2.0B node at 60 MHz, 125 and 500 kbit/s, against two independent controllers half a percent fast and slow. It receives and acknowledges frames with 11 and 29-bit identifiers back to back, alone or together with another node; sends, with every bit exact to the clock, and repeats a frame until it is acknowledged; receives and acknowledges the frame that beats it in arbitration, then sends its own; and does not acknowledge damaged frames |
| `ethernet_10base_t_tx.asm` | 37 of 56 | Sending only, at 20 to 60 MHz. Frames with valid CRC-32, link pulses, and a live program swap requested during a frame |

`tools/host/usb_keyboard.py` turns the same USB program into a keyboard, with only host
code added. The chip answers two endpoints: control, and one for reports to the PC. Tests
cover set-up, typing with a lost acknowledgement, a control transfer while a key waits,
the caps lock light, unknown requests, a program swap and replugging. `tests/test_usb_firmware.py` runs the
host code against 2,000 random timings of a simple PC model.

SPI modes 1, 2 and 3 (`spi_master_mode1_proto.asm` and so on, 19 or 20 words each) were
added without changing the hardware, using only the original instructions. A test loads
all three in turn into one running chip.

Neither packet example has been tested against real USB or Ethernet equipment yet.

Every instruction is also checked against a separate model of this page for all
instruction words and inputs, over runs of up to 10 clocks from reset
(`formal/seq_ext_fv.sv`). It found two bugs that the simulations had missed, both now
fixed: `JIF` and `JNOT` could overwrite the loop counter, and a `QUALIFY` directly after
another `QUALIFY` could finish without waiting.

## Limits

- Both channels can run packet protocols at once. A USB device beside Ethernet in both directions
  is tested at 40 MHz with low-speed USB, and at 60 MHz with full-speed USB.
- Ethernet receive needs a 40 or 60 MHz clock. At 20 MHz the signal is sampled too coarsely: in
  simulation 6 of 30 frames were lost even without jitter. Sending works at 20, 40 or 60 MHz.
- IEEE 802.3 allows each edge to move by 13.5 ns. At 60 MHz random shifts of that size lost no frames. With every
  edge moved by the full amount, 43 of 60 frames arrived.
- A Manchester message missing only its last bit is still accepted if that bit was a 1 after a 0,
  because the end marker looks the same. The missing bit is filled in correctly and the CRC still checks.
- The Ethernet programs cannot receive while they send.
- On a Manchester line `LGET` reports the end of a bad, empty packet whenever a whole bit passes
  without an edge, so a program should wait for the pin to move before `LNEXT`.
- A sent symbol takes exactly one system clock, or two or more. A received one needs at
  least two. Low-speed USB is tested at 20 and 40 MHz, full-speed USB at 48 and 60 MHz.
- Bytes are sent and received least significant bit first.
- The USB program has endpoint 0 and one endpoint to the PC. While its second half is
  being replaced it answers every read with NAK, so the PC waits and tries again.
- If a PC misses the acknowledgement of a SETUP and repeats it, one or two copies fit in the
  queue beside the first. After that the chip stays silent until the host software reads them.
- A queue holds 2 KB. A longer packet must be read, or written, while it passes.
- The Ethernet repeater hears nothing on a port while it sends there, so frames that cross in that time are lost.
- The Ethernet program sends every frame to the broadcast address, with a fixed source address and EtherType `88b5`,
  which is reserved for experiments.
