# Instruction set

Each channel runs one program of up to 64 instructions, or
[two halves of 64](#long-programs). Every instruction is one 16-bit
word and takes one clock unless it has to wait. An unknown word, a set reserved bit, a
branch outside the program memory, or running off its end stops the program with a fault.
The other channel is not affected.

Each program has:

- a 32-bit accumulator, `A`, a spare 32-bit register to keep a value in, and one 11-bit loop counter
- four pins, numbered 0 to 3, each driven high, driven low or released
- a queue of 2 KB from the host (send) and one to the host (receive)
- a timer and 32-bit shift register that move bits without the program's help
- settings loaded with it: first delay, period, bit count, width (8, 16 or 32) and bit order

In the tables, `n`, `p` (pin), `v` (level) and `t` (target) are operands. The examples are
checked against the assembler by `tools/assembler/test_instruction_set_doc.py`.

## Pins and time

| Instruction | Effect | Example | Word |
|---|---|---|---|
| `PIN mask, data, drive` | For each pin in `mask`, set its level and whether it is driven | `PIN 3, 1, 3` | `1313` |
| `ODBIT p, n` | Open drain: pull the pin low if bit `n` of `A` is 0, release it if 1 | `ODBIT 0, 8` | `0820` |
| `WAITPIN p, v` | Wait until the pin is at the level | `WAITPIN 1, 1` | `b105` |
| `WAITPINT p, v` | Wait until the pin is at the level or the timer has finished, whichever is first | `WAITPINT 1, 0` | `b119` |
| `QUALIFY p, v, n` | Wait until the pin has stayed at the level for `n` whole periods, 1 to 127 | `QUALIFY 1, 1, 1` | `b40d` |
| `SAMPLE p` | `A` = the pin's level | `SAMPLE 0` | `b108` |
| `SAMPLESHIFT p` | Shift `A` left by one and put the pin's level in bit 0 | `SAMPLESHIFT 2` | `b112` |

Inputs pass through two synchronizing flip-flops, so a program sees a pin two clocks late. `QUALIFY` adds that and a clock or two of
its own to the whole periods it counts.

To write a program for a new protocol, start with the [worked example](new-protocol.md).

## Timed transfers

These start the timer and shift register, then the program carries on. `n` is the number of
timer events; 0 uses the count loaded with the program.

| Instruction | Effect | Example | Word |
|---|---|---|---|
| `XFER n` | Shift `A` out on pin 0, one bit per period | `XFER 10` | `700a` |
| `RXFER n` | Shift pin 0 in, leaving the pins alone. Also useful as a plain timer | `RXFER 9` | `a009` |
| `PXFER n` | Clocked full duplex: data out on 0, clock on 1, data in on 2. `n` counts half cycles and must be even | `PXFER 16` | `7050` |
| `WAIT` | Wait for the transfer to finish | `WAIT` | `8000` |
| `STOP` | End a running transfer early. The pins stay as they are; `READRX` gives the bits so far. A transfer started straight after it waits one clock | `STOP` | `040a` |
| `READRX` | Wait for the transfer to finish, then `A` = the received bits | `READRX` | `b000` |

**Count.** `XFER` and `RXFER` take 1 to 63, or 0 for the loaded count. `PXFER` takes even numbers. A
transfer with a count, period or first delay of 0 stops the program with a fault.

**Time.** The first event comes the loaded first delay after the instruction, and each later one a period
after that. So `RXFER n` and `WAIT` together last the first delay, `n - 1` periods and a few clocks.

**Order.** With MSB first, `XFER` starts with the top bit of the loaded width: bit 7, 15 or 31 of `A`. With LSB first it starts with bit 0.

**A wait with a time limit** takes four instructions. `STOP` is there because the timer may still be running:

```
    RXFER 63                ; the limit, in periods
    WAITPINT 0, 0           ; the pin is low, or time is up
    STOP
    JPIN 0, 1, too_late
```

**Driving.** `XFER` drives pin 0 both high and low, and switches the drive on at each event even if the pin
was released (`PXFER` does so with pins 0 and 1). Do not use it on an open-drain wire: send those bits
with `ODBIT` in a loop.

**Received bits.** With MSB first, the last bit received is bit 0 of `A`. With LSB first, bits enter at the
top of the loaded width, so the last is the highest: 10 bits at width 16 are in bits 6 to 15, and need `SHR 6`.

## Accumulator and branches

| Instruction | Effect | Example | Word |
|---|---|---|---|
| `MOVI n` | `A` = a 12-bit constant | `MOVI 0xa5` | `40a5` |
| `ORI n` | `A` = `A` or a 12-bit constant | `ORI 0x401` | `5401` |
| `SHL n` / `SHR n` | Shift `A` left / right by 0 to 31, filling with 0 | `SHR 2` | `e002` |
| `COPY` | Keep a copy of `A` in the spare register | `COPY` | `0410` |
| `SWAP` | Exchange `A` with the spare register, which nothing else uses | `SWAP` | `040f` |
| `XORI n` | Turn over the bits of `A` that are 1 in an 11-bit constant | `XORI 0x81` | `e881` |
| `ADDI n` | Add a constant from -1024 to 1023 to all 32 bits of `A` | `ADDI -1` | `6fff` |
| `JMP t` | Go to `t` | `JMP 7` | `9007` |
| `JBIT n, v, t` | Go to `t` if bit `n` of `A` is `v` | `JBIT 0, 1, 40` | `d828` |
| `JPIN p, v, t` | Go to `t` if the pin is at the level; `A` is left alone | `JPIN 2, 1, 7` | `f947` |
| `SETLOOP n` | Loop counter = 1 to 255 | `SETLOOP 8` | `f108` |
| `SETLOOPA` | Loop counter = the low byte of `A` | `SETLOOPA` | `0409` |
| `SETLOOPW` | Loop counter = the low 11 bits of a two-byte length read with `POP`, `POPS`, low byte first | `SETLOOPW` | `040b` |
| `LOOP t` | Count down; go to `t` unless that was the last pass | `LOOP 10` | `f20a` |
| `SKEQ n` / `SKNE n` | Skip the next instruction if the low byte of `A` is / is not `n` | `SKEQ 0x2d` | `012d` |
| `CHECKNEW` | Start a check over single bits | `CHECKNEW` | `040c` |
| `CHECKBIT` | Put bit 0 of `A` into the check. If it is a stuffed bit, take it out of `A` instead | `CHECKBIT` | `040d` |
| `READCHECK` | `A` = the check's CRC so far, 16 bits | `READCHECK` | `040e` |
| `JIF c, t` / `JNOT c, t` | Go to `t` if condition `c` is true / false | `JIF GOOD, 12` | `f4cc` |
| `FJMP t` | Go to `t` in the program's other half, if that half is loaded; otherwise carry on | `FJMP 5` | `fa05` |
| `CALL t` | Go to `t` and remember the next instruction | `CALL 7` | `fd07` |
| `FCALL t` | From the first half: call `t` in the second half, if that half is loaded; otherwise carry on | `FCALL 5` | `fb05` |
| `RET` | Go back to the instruction after the last `CALL` or `FCALL`, in the half that it came from | `RET` | `fe00` |
| `NOP` | Nothing | `NOP` | `0000` |
| `TRAP` | Stop with a fault. Unused memory is filled with it | `TRAP` | `f000` |

The ten conditions are listed in [Packet instructions](packet-instructions.md#decisions).

A loop counter of 0 acts like 1: `LOOP` does not jump, so the body has run once.

One return address is kept, so a routine that calls another loses its own way back. `A`, the loop counter and the pins are
shared with the caller. A `RET` with no call before it goes to the start of the program.

`ADDI` and `XORI` take constants. Two numbers from outside can only be combined in a CRC. Programs have the packet CRC of the line engine
and the [check over single bits](packet-instructions.md#a-check-over-single-bits), which also does parity.
The host must work out other checksums.

## Queues and swapping

| Instruction | Effect | Example | Word |
|---|---|---|---|
| `SAFE` | Declare that the program may be replaced here. Waits until its own transfers and packets are done | `SAFE` | `2000` |
| `POP` | Wait for a byte from the host; `A` = that byte | `POP` | `3000` |
| `POPS` | Wait for a byte from the host and shift it into the low end of `A` | `POPS` | `3002` |
| `PUSH` | Give the host the low byte of `A`, waiting for space | `PUSH` | `c000` |
| `TRYPUSH` | The same, but if there is no space drop the byte and flag it | `TRYPUSH` | `c001` |
| `POPT` | Take a byte from the host, undoably | `POPT` | `3001` |
| `KEEPTX` / `REWIND` | Confirm / undo every `POPT` since the last one | `KEEPTX` | `0405` |
| `PUSHT` | Store a byte the host cannot see yet | `PUSHT` | `c002` |
| `KEEPRX` / `DROPRX` | Show / discard every `PUSHT` since the last one | `DROPRX` | `0408` |

`PIN` and `ODBIT` wait one clock if a timer event falls on the same clock.

A `SAFE` declaration lasts until the program next affects anything outside itself, so a
program that is waiting for work can still be replaced. How the hardware uses it is
described in the [architecture notes](architecture.md).

If a program can go longer than 65,535 clocks (1.09 ms at 60 MHz) between `SAFE` points, a swap
deadline can expire before it reaches one. Ask with `keep=True`, so that the old program
carries on if that happens, and ask again.

## Long programs

A program that needs more than 64 words can put the rest in the channel's other bank, the one
normally used to load a replacement. A line saying `SECOND` starts that half, and only `FJMP`, `FCALL` and the `RET` of an `FCALL`
cross between the two. The settings loaded with the first half apply to both.

- `FJMP` crosses only if both banks hold complete images with the same tag. Otherwise it does
  nothing, and the program carries on with the next instruction. A program can use that
  to wait (`FJMP` followed by a `JMP` back to it) or to do something simpler meanwhile. `FCALL` is the same.
- A routine that both halves need goes in the second: the first half uses `FCALL` and the second `CALL`. The second half cannot call
  the first, because its way back might have been replaced meanwhile. After an `FCALL`, do not leave the second half with `FJMP` and
  then `RET`: that goes to the remembered place in the first half only if it is reached from the second.
- The host loads and starts the first half, then loads the second.
  `SpiClient.start(make_images(...))` does both.
- While the second half runs, load commands for that bank are answered `RETRY_LOAD` and
  change nothing. The program should therefore return to its first half to wait for work.
- Give each new program a tag unlike the one it replaces. Until its second half arrives, the other bank
  still holds the old first half, and with equal tags `FJMP` would cross into that.
- A program that stops with a fault, or is disabled, in its second half blocks loading. Reset the channel first.
- Replacing a long program: as soon as loading starts, `FJMP` stops crossing. The old program
  runs in its first half until the new one takes over at a safe point.

`formal/long_program.sby` proves, with no time limit, that a running second half is always complete, has
the right tag and is never written. `tests/chip/test_long_programs.py` tests the same at the pins.

## Packets

These need the channel's packet line engine to be switched on.
[Packet instructions](packet-instructions.md) describes them in full.

| Instruction | Effect | Example | Word |
|---|---|---|---|
| `LNEXT` | Get ready for a new packet and clear `A` | `LNEXT` | `0400` |
| `LGET` | Wait for a received byte and shift it into `A`, or for the packet's end | `LGET` | `0401` |
| `LPUT n` | Send a constant byte | `LPUT 0x55` | `0355` |
| `LPUTA` | Send the low byte of `A` | `LPUTA` | `0402` |
| `LEND` / `LENDCRC` | End the packet without / with its CRC | `LENDCRC` | `0404` |

## Example

The whole of `programs/uart_tx_8n1_proto.asm`, which sends bytes from the host as UART:

```
; UART sender, 8 data bits, no parity, 1 stop bit. Pin 0 = data out.
; Settings: first delay = period = clocks in a bit, count 10, width 16, lowest bit first.
    PIN 1, 1, 1
    SAFE
next:
    POP
    SHL 1
    ORI 0x200
    XFER 0       ; count from loaded configuration: start + 8 data + stop
    WAIT
    MOVI 1
    XFER 1       ; keep stop high for at least one whole bit before SAFE
    WAIT
    SAFE
    JMP next
```

To assemble a program into an image the host can load:

```
python tools/assembler/proto_asm.py programs/uart_tx_8n1_proto.asm --out-dir out \
    --depth 64 --channel 0 --bank 1 --tag 1 --period 521
```

At 60 MHz a period of 521 clocks gives 115,200 baud.
