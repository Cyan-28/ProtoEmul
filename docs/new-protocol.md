# Adding a protocol

This page adds DMX512, the stage-lighting protocol, from nothing. It is a real program in the
repository with a real test. The chip's hardware was finished before it was written.

## 1. Write down the wire

| DMX512-A sender | Limit | Chosen |
|---|---|---|
| Bit | 4 us | 4 us |
| Break: line low | At least 92 us | 30 bits, 120 us |
| Mark after break: line high | At least 12 us | 5 bits, 20 us |
| Slot | Start bit 0, 8 data bits, least significant first, two stop bits 1 | The same |
| Frame | A start code and up to 512 slots, with the line high for up to 1 s between slots | The host's choice |
| From one break to the next | At least 1.2 ms | Left to the host: at least 24 slots, or a pause |

## 2. Divide the work

| Work | Where | Here |
|---|---|---|
| Timing of single bits | Timer and shift register | Period of 240 clocks at 60 MHz |
| Order of events | Program | Break, mark, slots, end |
| Meaning, checksums, parity | Host | Start code and levels |
| Fast line codes and CRC | Packet engine | Not needed: see [Packet instructions](packet-instructions.md) |

## 3. Write the program

`programs/dmx512_tx.asm`, 19 of 48 words:

```
; DMX512-A sender: the host queues a start code and up to 512 slots; the chip adds the break and the framing.
; Settings: delay = period = one bit (4 us: 240 clocks at 60 MHz), width 16, LSB first.
; A frame ends when the queue has been empty for 63 bits (252 us).
; The host must leave 1.2 ms from one break to the next: at least 24 slots, or a pause.
    PIN 1, 1, 1
frame:
    SAFE                    ; between frames the program may be replaced
idle:
    JNOT TXDATA, idle
    PIN 1, 0, 1             ; break: 30 bits, 120 us
    RXFER 30                ; used as a timer, it leaves the pins alone
    WAIT
    PIN 1, 1, 1             ; mark after break: 4 bits, and the first delay of XFER adds a fifth: 20 us
    RXFER 4
    WAIT
slot:
    POP
    SHL 1                   ; bit 0 = 0 is the start bit
    ORI 0x600               ; bits 9 and 10 are the two stop bits
    XFER 11
    WAIT
    JIF TXDATA, slot
    RXFER 63                ; a late host only stretches the mark between slots
    WAIT
    JIF TXDATA, slot
    JMP frame
```

The habits that matter:

- **Take every delay from the timer.** `RXFER n` and `WAIT` wait `n` periods without touching the pins. A delay made of `NOP`s
  changes with the clock. The first event comes a whole first delay after the instruction, so `XFER` adds one bit of the
  old level: a fifth bit of mark here, and one more bit between slots.
- **Put `SAFE` where a replacement does no harm.** Here that is between frames. A declaration stays in force while the program
  only waits, so one is enough before `idle`. The first `PIN` ends it.
- **Decide what happens when the host is late.** `POP` waits for ever. Here a late byte stretches a gap that DMX allows to be
  long, and 252 us with no byte ends the frame.
- **Fit long protocols to the swap deadline.** A frame of 513 slots takes 23 ms, but a deadline is at most 1.09 ms. Pause the
  data, or ask for the swap with `keep=True` until it is accepted.

The [instruction set](instruction-set.md) has every instruction. The program does not know which pins it is on: channel 0
uses `uio[0]` to `uio[3]` and channel 1 `uio[4]` to `uio[7]`. A DMX line needs an RS-485 driver outside the chip.

## 4. Check it assembles

```
python tools/assembler/proto_asm.py programs/dmx512_tx.asm --out-dir out \
    --depth 48 --channel 0 --bank 1 --tag 1 --period 240
```

## 5. Test it at the pins

`tests/chip/surprise.py` is the shared bench: it resets the chip, plays the host over SPI, models the wires, and records every
edge. `tests/chip/test_dmx.py` is the full test. The least that works, saved as `tests/chip/test_mine.py`, is this:

```python
import cocotb
from cocotb.task import bridge
from cocotb.triggers import Timer
from surprise import boot, healthy, load, program, put


@cocotb.test()
async def sends_a_frame(dut):
    pads, client = await boot(dut)                # reset the chip; the client is the host's software

    @bridge                                       # host calls block, so they run outside the simulation
    def host():
        load(client, 0, program("dmx512_tx"), 1, first=True, period=240, exact=True)
        put(client, 0, [0, 255, 128, 0])
        healthy(client, 0)                        # no fault, no error

    await host()
    await Timer(300, unit="us")
    low, high = (time for time, level in pads.edges(0)[:2])
    assert high - low >= 92_000                   # ns: the break that starts a frame
```

`USB_CLOCK_HZ` sets the clock of every test, despite its name. `exact=True` says that the settings are already for that clock.

```
USB_CLOCK_HZ=60000000 python tests/chip/run.py out/mine test_mine      # yours
USB_CLOCK_HZ=60000000 python tests/chip/run.py out/dmx test_dmx
```

This needs Python with cocotb 2.1.0 and Icarus Verilog. Expect about a minute for each 5 ms of chip time.

Two rules caught most of the mistakes in this project's own programs:

- **Write the receiver from the published protocol, not from the program.** This one takes its limits from the table above.
- **Plant faults.** `mistakes_are_noticed` shortens the break, shortens the mark and drops a stop bit, and requires the receiver to
  object for the right reason each time.

## 6. Use it

[Host software](../tools/host/README.md) loads this same program.

## When it does not fit

| Trouble | What to try |
|---|---|
| More than 48 words | A second half: [Long programs](instruction-set.md#long-programs) |
| Open-drain wire | `ODBIT` in a loop, not `XFER` |
| Bits faster than a few clocks each, or a CRC checked on the chip | The packet engine |
| A decision that needs arithmetic | Let the host decide, if the protocol allows about 20 us |

[Protocols the chip was not designed for](surprise-protocols.md) records how each earlier one went, including those that did not fit.
