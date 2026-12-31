# Architecture

The chip has two independent channels of four pins. Each runs a small program that decides which
serial protocol those pins speak, and the host can replace either program while the other channel
keeps running. Three ideas carry the design:

- A program sets up a transfer, and a timer and shift register then move the bits without it.
- Work too fast for instructions, such as line coding and CRCs, is done by a packet engine that is
  configured with numbers and knows no protocol by name.
- A program is replaced only at a point it has itself declared safe. Hardware enforces that rule,
  and a deadline bounds the wait.

It runs at 60 MHz in 8x4 Tiny Tapeout tiles on IHP CMOS5L. File names below are in `src/`.

## The whole chip

```mermaid
flowchart LR
  host["Host<br/>SPI, 3 inputs and 2 outputs"] <--> spi["Transport and<br/>command decoder"]
  spi -->|"load, swap, queues"| c0["Channel 0"]
  spi -->|"load, swap, queues"| c1["Channel 1"]
  store["Program and configuration store<br/>two banks for each channel"]
  spi -->|"checked by each channel's loader"| store
  store -->|"private read ports"| c0
  store -->|"private read ports"| c1
  c0 <--> p0["uio 0 to 3"]
  c1 <--> p1["uio 4 to 7"]
```

The channels share only the clock, the reset, the host link and one write port into the store. The host can also
switch on a link that passes bytes from one channel's receive queue to the other's send queue.

| Block | File |
|---|---|
| Top level, reset synchronizer | `tt_um_hsyad_protocol_emulator.v` |
| Host transport, commands | `prototype/pe_spi_transport.v`, `prototype/pe_spi_host.v` |
| Connection of the two channels | `prototype/pe_spi_programmable_proto.v`, `prototype/pe_programmable_proto.v` |
| Store | `pe_image_store.v`, `pe_program_store_local.v`, `pe_program_bank.v` |
| Prefetch, sequencer | `pe_prefetch.v`, `prototype/pe_seq_proto.v` |
| Channel assembly | `pe_channel.v` |
| Loader, swap control | `pe_image_loader.v`, `pe_activation.v`, `pe_safe_drain.v` |
| Timer, counter, shifter | `pe_transfer_engine.v`, `pe_div.v`, `pe_cnt.v`, `pe_shift.v` |
| Queues | `pe_long_queues.v`, `pe_queue_front.v`, `pe_queue_memory.v` (the SRAM) |
| Channel link | `pe_channel_link.v` |
| Packet line engine | `pe_line_unit.v`, `pe_line_tx.v`, `pe_line_rx.v`, `pe_manchester_rx.v` |
| Check over single bits | `pe_bit_check.v` |
| Pins | `pe_pin_bank.v`, `pe_input_sync.v` |

## One channel

```mermaid
flowchart TB
  store["Its two program banks"] --> pre["Prefetch and early decode"]
  pre --> seq["Sequencer<br/>accumulator, loop counter"]
  guard["Swap control<br/>SAFE, deadline"] -->|"permission"| seq
  guard -->|"permission"| xfer
  seq --> xfer["Timer, counter,<br/>32-bit shift register"]
  seq <--> q["Send and receive queues<br/>2 KB each, in SRAM"]
  seq <--> line["Packet line engine"]
  seq <--> check["Stuffing and CRC<br/>over single bits"]
  q <--> host["Host commands"]
  xfer --> pins["Pin registers<br/>level and enable"]
  seq --> pins
  pins --> pads["4 pins"]
  line -->|"pins 0 and 1 while sending"| pads
  pads --> sync["Two-stage synchronizers"]
  sync --> seq & xfer & line
```

Pin writes, transfers and queue accesses are requests that the swap control must permit. That single
checkpoint makes a clean swap possible.

## Pins and the host link

`ui[0]` to `ui[2]` are chip select, clock and data from the host. `uo[0]` is data to the host. It
cannot float, so `uo[1]` says when an external buffer should drive a shared wire.

The link is SPI mode 0, most significant bit first. One exchange is 17 bytes: an 8-byte request, one
byte of turnaround and an 8-byte response. SPI signals are sampled by the system clock, so the host
clock's high and low times must each be at least four system clocks. At 60 MHz that allows 7.5 MHz.

A command acts once, after its last request bit, and the response reports what happened to that
command. Queue commands move one to four bytes, all or none.

Each protocol pin has a registered level and output enable. Inputs pass through two flip-flops, so a
program sees a pin two clocks late. The Tiny Tapeout `ena` signal only disconnects the outputs.

## The life of an instruction

Instructions are 16-bit words. The [instruction set](instruction-set.md) lists them.

**Fetch ahead.** While one instruction runs, `pe_prefetch.v` reads the two words that could follow
it: the next word, and the one other word it could go to by jumping or skipping. Each bank therefore
has two read ports.

**Early decode.** Both words are sorted into 17 bits describing what kind of instruction each is and
what it waits for. When the present instruction finishes, one word and its sorted bits are loaded
into registers.

**Execute.** The sequencer starts from those bits. An instruction *retires*, meaning it finishes and
the program counter moves, in the clock when what it needs is available:

- Arithmetic and jumps need nothing, and take one clock. A taken jump costs no extra clock.
- A pin write, queue access or transfer start retires when the effect is accepted.
- A wait retires when its pin level, timer or line engine condition holds.

An illegal word, or running past the last word, sets a fault flag and stops that program. The other
channel is not affected.

`formal/prefetch.sby` proves, at the full 58 words and with no time limit, that the instruction
being executed is always the word at the program counter.

## Timed transfers, and why programs add no jitter

A transfer instruction hands the accumulator to the shift register and starts the timer, in one
clock. The first delay and the period, each 1 to 65,535 clocks, come from the configuration loaded
with the program.

From then on the timer alone decides when bits move. Bit *n*, counting from 0, reaches the pin
register exactly `first delay + n x period` clocks after the start. If the program writes a pin in the same clock as a timer
event, the event wins and the program's write waits one clock.

So within a transfer the edges do not depend on the program. The gap *between* transfers does: it is
the instructions executed there, plus any wait for data.

The shifter handles 8, 16 or 32 bits in either order, sending and receiving on the same event. A
paired mode adds a clock on pin 1 for SPI.

## Program storage

Each channel has two banks: one runs while the other is loaded. A bank holds 58 program words and
four configuration words. A single pointer per channel selects the program and its configuration
together.

Program and configuration words are both held in latches. A write is registered on a
rising clock edge, and the selected latches are open during the low half of the clock that follows.
Only the bank that is not running can be written, one word at a time. Neither kind of
storage is reset; separate valid flags decide whether a bank may be used.

**Long programs.** A program can keep a second half in the other bank and cross with the `FJMP`
instruction. A crossing into the second half requires both banks to be complete and to carry the
same 16-bit tag. The second bank cannot be loaded while it is running. Once loading of a replacement
begins, `FJMP` no longer crosses, so the old program continues in its first half.
`formal/long_program.sby` proves these rules, on a store of 16 words.

## Swapping a program

1. **Load.** The host writes all 52 words, in order, into the spare bank. A CRC-16 covers the
   channel, bank, length, tag and every word. Any error makes the image unusable.
2. **Commit.** The host asks for the swap with a deadline of 1 to 65,535 clocks, up to 1.09 ms at 60
   MHz. It chooses what happens if time runs out and whether to empty either queue. The spare bank
   is now locked.
3. **Wait for SAFE.** The old program keeps running. The swap is taken in the first clock after the
   commit in which a `SAFE` declaration stands and the timer and the line transmitter are idle.
4. **Switch.** Old instructions have no effect from that clock on. Three more clocks change the
   bank, clear the program's state and check the new tag. The first new instruction can run in the
   clock after those, 67 ns after the switch began.

```mermaid
stateDiagram-v2
  [*] --> Empty: channel reset
  Empty --> Waiting: commit
  Running --> Waiting: commit
  Waiting --> Switching: safe and idle
  Waiting --> Running: deadline, cancel chosen
  Waiting --> Stopped: deadline, stop chosen
  Switching --> Running: tag matches
  Switching --> Stopped: check fails
  Stopped --> Empty: channel reset
```

An empty channel counts as safe, so its first program starts at once.

`SAFE` is a lasting declaration, not a pulse. It stands while the program merely waits, for example
on an empty queue or for a start bit. It ends when the program changes a pin, moves a byte through a
queue, starts a transfer or sends a packet. If such an effect and the swap fall on the same clock,
the swap wins and the effect does not happen. A byte about to be taken stays in the queue.

**On cancel**, the old program loses nothing and does not pause. The new image stays ready for
another commit.

**On stop**, the channel halts with an error flag until the host resets it. This can cut a transfer
short. Pin registers hold their last state, but a packet already in the line engine is still
finished or cut short by that engine.

### What the hardware guarantees

- A replacement starts only from a `SAFE` the old program declared, with no effect in between.
- The pin registers keep level and enable throughout the switch.
- The wait ends within the deadline, whatever the program does.
- An incomplete image, or one whose CRC did not match, cannot be started.
- Queue contents survive a swap unless the host asked to empty them.

### What it does not guarantee

- That `SAFE` was put in the right place. That is the programmer's promise.
- That nothing arriving is missed. The new program is not listening while it starts, and `SAFE`
  waits for a packet being sent, not for one being received.
- That old bytes in a queue make sense to the new program.
- That the line engine suits the new program. Its settings belong to the channel, not to the image,
  and most can be changed only while the engine is off.

The guard is proven without a time limit, with a shortened deadline counter. So is one
assembled channel, with a one-word program, two-byte queues and short timers. There is no proof covering the whole chip; the other
channel's undisturbed timing is tested in simulation. See the [verification
plan](verification-plan.md).

## Queues that can be undone

A packet's checksum comes last, so a receiver has to store bytes before it knows whether they are
good. A sender may have to repeat a packet that was never acknowledged.

Each queue has four pointers instead of two. On the receive side the program can write bytes
that stay invisible to the host until it keeps them, or drop them all. On the send side it can read
bytes whose space is not released until it keeps them, or rewind and read them again. A swap undoes
whatever is still unconfirmed.

If a provisional byte finds the queue full, the packet is marked as lost rather than silently
shortened.

**The memory.** Both queues of a channel share one 4096-byte SRAM macro, 2 KB each way. It does one thing a clock and answers
two clocks later, too late for an instruction that takes a byte. So up to four bytes wait in registers at each
reading end, and are fetched ahead. Writes from the program always go first. Programs see no difference
from a queue made of registers. The rules above are proven for the queues at their full size (`formal/long_queues.sby`).

**Whole packets.** The host can hide the bytes of a packet until the last one is in, and can have each received packet
begin with its length.

**The link.** `pe_channel_link.v` takes the host's place at one channel's receive queue and the other's send
queue, and holds one byte on its way. The programs cannot tell it from a host. Each direction is switched on its own.

## A check over single bits

The line engine works in bytes, so it cannot follow a protocol whose fields are not whole bytes. For those, a program takes the
line apart itself, a bit at a time, and hands each bit to `pe_bit_check.v`. That block spots stuffed bits and keeps
a CRC of up to 16 bits. The CAN node uses it to decide in time whether to acknowledge.

## The packet line engine

Each channel has its own engine, driving pins 0 and 1 as a pair. The host sets the symbol rate, line
code, stuffing length, CRC, sync pattern and end marker. The program supplies and consumes bytes,
using the [packet instructions](packet-instructions.md).

**Transmit.** Bytes leave least significant bit first. A stuffed 0 can be inserted after a run of
1s, a CRC of up to 32 bits appended, and the result coded as NRZ, NRZI or Manchester. The end marker
is a number of symbols with both wires low, then a number driven to a set level.

Symbol timing comes from a 24-bit fractional counter. If the program is late with a byte, the packet
is cut short, an underrun flag is set, and the rest of that packet is discarded so that it cannot go
out as a new one.

**Receive.** The engine looks for an 8-bit sync pattern, removes stuffed bits, checks the CRC and
delivers bytes. It can listen on pins 0 and 1, or 2 and 3. It ignores the wires while it sends.

**Clock recovery for NRZ and NRZI**, used for USB (`pe_line_rx.v`). Every transition restarts a
phase counter, so the next sample falls half a bit later. A fixed allowance covers the delay before
the transition was seen.

**Clock recovery for Manchester**, used for Ethernet (`pe_manchester_rx.v`). A half-bit is only
three clocks, so the wires are sampled on both clock edges. The first six edges of the preamble set
the phase outright. After that each edge corrects it by an eighth of the error, and from the 23rd by
a sixteenth, so one badly timed edge moves it little. A whole bit with no edge means that the signal
has ended.

## Clock and reset

There is one clock. At 60 MHz a full-speed USB bit, at 12 Mbit/s, is exactly 5 clocks. A 10BASE-T
bit is 6 clocks, and each Manchester half is 3. Both are therefore sent with symbols of equal
length. At 48 MHz, which also suits USB, an Ethernet bit would be 4.8 clocks.

Reset takes effect at once but is released through two flip-flops, so the whole chip leaves it on
the same clock edge. Each channel also has its own reset, controlled by the host. It releases that
channel's pins, empties its queues and invalidates its images. A chip reset leaves both channels
held in reset until the host releases them.

### Timing exceptions

`project.sdc` adds two rules to the standard Tiny Tapeout constraints, both for the program latches.

1. *A word read from a latch has one extra clock to reach the instruction register.* A latch opens
   halfway through a clock, so by default the tools assume the new word is needed at the end of that
   same clock. It never is, because the bank being written is not the one being run.
2. *The word being written need not be held past the edge that closes the latch.* The store accepts
   no new word while one is pending, so the data stays still for another whole clock.

`formal/latch_window.sby` proves that a bank cannot become active while its latches are open or in
the clock after, and that no second write is accepted while one is pending.
`formal/long_program.sby` covers the remaining case, a program crossing into or running from its
second half. Both prove the control rules on a flip-flop version of the store; layout analysis
checks the latches' own timing.

## How the timing was closed

The layout is constrained to 16.5 ns, slightly less than the 16.67 ns clock. Commit `6bb765b` passes
layout, precheck and the gate-level tests, with setup slack of +2.51 ns and hold slack of +0.18
ns. The [layout results](layout-results.md) include a run of the netlist with real delays. These choices removed long paths:

- **Prefetch** puts reading a program word and acting on it in different clocks.
- **Early decode** starts execution from a few registered bits instead of a 16-bit word.
- **Registered commit.** A swap is never taken in the clock of the commit, so the host's command
  bits do not feed the decision whether an instruction may finish.
- **Registered checks.** The new program's tag is compared one clock before the result is used. Host
  commands are also checked for validity a clock early.
- **Short wires.** The layout tools may not leave a wire longer than 400 um without a buffer. Before that,
  a few gates drove wires so long that their signals changed too slowly.
- **Input hold time.** While the layout is built, `project_pnr.sdc` takes inputs to change 0.4 ns earlier than
  they are really assumed to. The final check uses `project.sdc`, without that margin.
- **Hold time at the memories.** The queue memories need their inputs to stay longest after the clock, and the tools misjudged
  the crowded wires beside them. The same file asks for 0.9 ns there while the layout is built. `config.json` also keeps a strip beside one memory
  free of cells, so that wires can pass.
- **Selector cells.** Reading two of 58 words in every bank needs much wiring. The library's
  four-way selector cells need less than general gates. `formal/wide_select.sby` proves that they
  read the same words.

## Area

Utilisation of the 8x4 tiles is 80.6%: cells 56.3% and the two queue memories 24.2%. Logic area before layout divides roughly as follows:

| Part | Share |
|---|---|
| Program and configuration store | 42% |
| Two packet line engines | 17% |
| Queue control | 13% |
| Everything else | 28% |

The two SRAM macros take another 0.293 mm2, about 63% as much as all the logic together.

## Design choices

| Choice | Alternative rejected | Reason |
|---|---|---|
| Two private banks per channel | A spare bank shared by both | One channel's stuck swap would block the other's |
| Program declares `SAFE` | Swap when the queue is empty | An I2C program can wait for data in the middle of a transaction |
| Any 16-bit word is either defined or a fault | Scan a loaded image for bad instructions | No scan or extra read port; a bad word can stop only its own channel |
| Queues kept across a swap | Always empty them | Accepted data would vanish; the host can still ask for it |
| One line engine per channel | One shared engine | USB and Ethernet can run together, and be swapped separately |
| Engine set by numbers | USB and Ethernet blocks | The same hardware serves both |
| Program words in latches | Flip-flops | Latches are smaller, which makes two banks per channel affordable |
| Queues in SRAM | Registers | A 32-byte queue could not hold an Ethernet frame, and a macro is far denser |
| One single-port macro per channel | A two-port macro | Smaller; fetching ahead hides the waiting |

### Why programs are not in SRAM

The queues are in SRAM, but the programs are not. The figures below are the macro sizes
in the published IHP library; we have not tried a layout with programs in them.

| Store | Area |
|---|---|
| Store of the previous version: four banks of 48 words and configuration, two read ports on each bank | 162,000 um2 of cells |
| Eight 64x16 single-port macros, two copies of each bank so that two words can be read at once | 122,000 um2, plus spacing and the configuration words |
| Four 64x22 dual-port macros | 158,000 um2, plus the same |
| For comparison, one 256x16 single-port macro | 28,000 um2 |

So for short programs SRAM would save some area, but not a large part of the chip. It would also cost a
clock: a macro takes its address on a clock edge, while the latches are read within the clock, and
that is what lets a taken jump cost nothing. The last row shows the other side. SRAM area grows slowly with
depth, so a version of this chip with programs of a few hundred words should use it.

## Limits

- A program has 58 words, or two halves of 58, one accumulator with a spare register to keep it in, one loop counter
  and one level of call and return. 60 words also fit, with less
  time to spare, and 64 did not.
- A line engine symbol takes one clock or at least two when sent, and at least two when received. If
  the rate does not divide the clock evenly, sent symbols vary by one clock.
- The line engine works in whole bytes, stuffs only after 1s and cannot listen while it sends. Protocols such as
  CAN need a program that handles every bit, which limits their speed: the CAN node is tested up to 500 kbit/s.
- Six wires tell the host that a byte has arrived, that a send queue is empty, or that a channel has stopped. Everything else must be asked for.
- Everything here rests on simulation, proofs and layout analysis. No chip has been made or tested
  yet.
