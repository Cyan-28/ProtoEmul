# Second review: findings

Reviewed commit: `9874c87`. Documents were treated as the specification, and RTL, programs
and tests as suspects. Nothing under `src/` was changed. Unless a line says otherwise, each
finding is confirmed in simulation. Hardware reproductions fail on `src/` today and are meant
to pass once repaired:

```
python tests/chip/run.py build/repros test_review2_repros
```

**Status, 27 December 2026.** Findings 1 to 4, 6 and 7 are repaired in the hardware, and 9 and 10 in the
USB host code; their reproductions now pass. Finding 8 is documented in the program. Finding 5
is repaired in the five programs: SDA now moves 350 ns after SCL falls, and `test_i2c_hold` passes 8 of 8.
(28 December: those 350 ns were instructions, 117 ns at 60 MHz. The programs now take every delay from the
timer and hold SDA for 400 ns or more at 20 and 60 MHz.)
The new settings also cure two faults that the extended `test_i2c_speed` found in the old Standard mode
setting: repeated-START set-up of 4650 ns where 4700 is required, and 108 kHz with sharp edges. The claims
listed below are corrected. The text below describes the commit that was reviewed.

## Hardware and chip programs

### 1. A byte one clock too late goes out as a packet of its own

- **What happens.** A byte misses its slot and the packet is cut. If that byte is accepted on
  exactly the clock when the engine finds the gap, it is not swallowed. It is sent as a new
  packet. The wire shows `a5`, `c3`, `3c` where the program sent `a5 c3` then `3c`.
- **Documents.** `packet-instructions.md`: "the packet is cut short, the rest of it is ignored
  up to its `LEND`". The comment in the RTL says its tail can never look like a new packet.
- **Reproduce.** `late_byte_starts_no_packet`: 4 clocks per bit, `LPUT`, wait of 33 clocks, `LPUT`.
  The delays either side behave.
- **Suspected line.** `pe_line_unit.v`, `if (tx_underrun)`: it does not clear `held_q`.

### 2. An end marker one clock too late loses the whole next packet

- **What happens.** `LEND` is accepted on that same clock. The engine then starts to ignore
  everything up to the next `LEND`, which is the end of the following, correct packet.
- **Reproduce.** `late_end_spares_next_packet`: same settings, delay 33. `3c` never appears.
- **Suspected line.** Same `if (tx_underrun)`: `spoiled_q <= 1` although the end is already held.

### 3. A new program loses its first packet because of the old one

- **What happens.** The old program was cut short and never said `LEND`, then was swapped out.
  The "ignore up to `LEND`" state survives the swap and `LNEXT`, and the new program's first
  packet disappears without a fault or an UNDERRUN.
- **Reproduce.** `new_program_sends_first_packet`: `3c` is missing, `5a` arrives.
- **Suspected line.** `pe_line_unit.v`: nothing clears `spoiled_q` when the owner starts a program.

### 4. Handing over the engine during a packet can make the other channel fail its swap

- **What happens.** The new owner is waiting after `SAFE`. For one clock it is told that "its"
  packet is being sent, which cancels its `SAFE`. A later swap of that idle channel runs into
  its deadline and stops it with ERROR. This came with the earlier hand-over repair (`42e9658`).
- **Reproduce.** `hand_over_keeps_safe`: status `0x2e80007` instead of tag 8.
- **Suspected line.** `pe_line_unit.v`, `busy_o` is not masked while `run_q` is low.

### 5. I2C controller programs move SDA 50 ns after SCL (programs, not RTL)

- **What happens.** The I2C specification, UM10204 table 10 note 3, asks for at least 300 ns
  between the start of SCL's fall and a change of SDA. Write, both reads and the combined
  program give 50 ns, the address probe 100 ns.
- **Why it matters.** If the clock wire falls 100 ns later than the data wire, the target sees
  false STARTs and STOPs and the write fails. 40 ns is harmless. Whether a board has such a
  difference depends on its wiring, so this is a missing margin, not a certain failure.
- **Reproduce.** `python tests/chip/run.py build/hold test_i2c_hold`.
- **Suspected lines.** `PIN 2, 0, 2` followed at once by `ODBIT 0, ...` in each program.
- **Smallest change.** Five or more `NOP`s between them. Banks now hold 48 words, so all fit. It
  costs speed, so the period may need adjusting. Not tried.
- `test_i2c_speed.py` does not measure this, so the README's "meet the limits checked by" is
  true but leaves it out.

### 6. The new owner sees the old owner's flags for one clock

- **What happens.** After a hand-over, UNDERRUN reads true for one clock on the channel that has
  sent nothing. END and GOOD go through the same path; only UNDERRUN was reproduced.
- **Reproduce.** `hand_over_hides_old_flags`.
- **Suspected line.** `pe_line_unit.v`: these outputs are not masked while `run_q` is low.

### 7. `PUSH` does not forget a lost tentative byte

- **What happens.** `PUSHT` finds no space, then a plain `PUSH` confirms the group. The next
  packet fits and is correct, but GOOD reads false and it is rejected.
- **Reproduce.** `push_ends_a_lost_group`. Unlikely in practice; no program here does it.
- **Suspected line.** `pe_channel_queues.v`, the condition that clears `lost_q`.

### 8. Back-to-back UART receive has little room at the shortest bit time (program)

- **What happens.** `uart_rx_stream_8n1_proto.asm` allows any bit time from 32 clocks. With one stop
  bit and no pause between frames, at 32 clocks it works with a sender 2% fast and loses bytes at
  2.5%. Each frame is noticed later than the one before. At 40 and 48 clocks 2.5% works, at 174 clocks 3% works.
- **Reproduce.** `test_older_programs`, case `period=32/error=-0.03`.
- **Smallest change.** Document it, or start a little earlier with a shorter first delay. Not tried.

## USB host code

Reproduce both with `python tests/test_usb_firmware_edges.py` (a model of the chip, not RTL).

### 9. A SETUP acknowledged just after a bus reset can be thrown away

If the software notices the reset only after the PC's next SETUP has been acknowledged, it
discards that SETUP along with the old ones. The PC then sees only NAK until it gives up.
This needs a gap between polls longer than the PC waits after a reset, about 10 ms or more.
`usb_firmware.py`, `reset(unread)`.

### 10. A control read of length zero never finishes

With `wLength` 0 there is no data stage and the device must send an empty status packet.
`answer()` returns nothing, so the PC gets NAK for ever. PCs rarely send this.

## Claims that need correcting

| Where | Claim | Evidence |
|---|---|---|
| `docs/info.md`, How to test, step 3 | A period of 208 clocks gives about 115200 baud | At the 20 MHz stated two lines above it gives 96,154 baud, 17% slow. A terminal at 115200 shows rubbish. 174 is right, as `instruction-set.md` says |
| `README.md`, Running the checks | `flow/run_all.sh` runs "every check group" | It runs none of `tests/chip`, `tests/line` or `tests/test_usb_firmware.py`: the USB, Ethernet, packet and new protocol tests |
| `docs/verification-plan.md` | "All checks below are planned, not run. There is no model, RTL, proof result..." | Out of date, and the README lists it under "Start here" |
| `README.md`, The idea | "These are verification targets, not yet proven results" | Understates the status table below it. The reader cannot tell which is current |
| `docs/packet-instructions.md` | The rest of a cut packet is ignored up to its `LEND` | Not on one clock: findings 1 to 3 |
| `README.md` and `docs/info.md` | NRZ, NRZI and Manchester lines | Manchester is send only. Only `packet-instructions.md` says so |
| `tools/host/usb_firmware.py` | "no timing requirement beyond USB's own multi-millisecond limits" | Polling must also be quicker than the pause after a bus reset: finding 9 |
| `README.md`, Repository layout | `programs/` holds UART, SPI and I2C programs; `test/` is the chip-pin test | USB, Ethernet and eight more protocols, and `tests/chip`, are not mentioned |

Also worth stating in the documents: the chip-pin tests replace the latch program store with
flip-flops (`PE_SIM_FLOP_STORE`), so they say nothing about the latches. That rests on the formal
work and the gate-level test.

## Found by the first review, already repaired

Credit: the earlier independent review (`test_random.py`, `test_review_repros.py`), repaired in
`42e9658` and `660ef55`.

1. A swap could happen during a packet if `SAFE` was followed only by `LPUT`.
2. The old owner's packet could come out on the new owner's pins.
3. GOOD, END and UNDERRUN were visible to the channel that does not own the engine.
4. A packet without its last stuffed bit was accepted.
5. A SETUP from before a USB reset was answered after it.

Checked again here by reading the clocks either side of each event, and by running its tests. 1, 2, 4 and 5 hold. 3 holds in the steady
state but not on the hand-over clock (finding 6), and the repair of 2 caused finding 4.

## What was run

On `src/` at the reviewed commit:

| Check | Result |
|---|---|
| `test_review2_repros` | 6 of 6 fail: findings 1 to 4, 6, 7 |
| `test_random`, new seeds 606, 707, 808, 909, 1010, 1111 | Pass |
| `test_line_random`, `random_sending` | Fails at seeds 1, 5 and 21: findings 1 and 2, met by chance |
| `test_i2c_hold` | 7 of 8 fail: finding 5 |
| `test_older_programs` | 15 of 16 pass: UART receive, four SPI mode 0 programs, one SPI device; the failure is finding 8 |
| `tests/test_usb_firmware.py 3000` | Pass |
| `tests/test_usb_firmware_edges.py` | 2 of 4 fail: findings 9 and 10 |

With the candidate repair: `test_review2_repros`, `test_review_repros`, `test_ethernet`, `test_can` and the
USB `own_packet` case pass. `test_line_random` passes: sending seeds 1 to 14 and 21, receiving seeds 1
to 12, retries seeds 5 to 10.

`test_line_random.py` is new. It covers what `test_random.py` leaves out: packets with random settings, bytes
that come too late, damaged and overlong packets, tentative groups, swaps with flushes, resets, deadlines and
hand-over inside a packet. A program on the other channel must keep exact time throughout.
`tests/chip/line_mutations.py` plants 13 faults, on top of the candidate repair; all 13 are noticed. Four
were missed or noticed for the wrong reason at first: events were landing outside the packets, and no program was
swapped with bytes still tentative. Both gaps were closed.

## Read and found sound

UART transmit, SPI modes 0 to 3, both SPI device programs, I2C bus clear and the Ethernet program, apart from the
points above. `pe_line_tx`, `pe_line_rx`, `pe_packet_fifo`, `pe_channel` and `pe_safe_drain`: no new fault.

## Not tested or not settled

- The latch program store, gate-level timing, real devices, and clocks other than 20 MHz.
- The full USB enumeration and keyboard tests with the candidate repair, and any proof of it.
- Faults and resets hitting the witness channel itself while the other one is sending.
- A random run of the END and GOOD hand-over leak; only UNDERRUN was seen.
- By reading only: `CLEAR_TX` between the USB program's PACKET test and its first `POPT` would leave it waiting,
  and the next reply would be misread. The host code sends it at such a moment only after a reset or a 5 s silence.
- By reading only: after a USB reply the program does not reach `SAFE` until the PC answers, so a swap with a
  deadline ends in ERROR if the cable is pulled then.
