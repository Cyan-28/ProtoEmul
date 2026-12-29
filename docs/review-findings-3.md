# Third review: findings

Reviewed commit: `bbc1c9c`. The documents were the specification; hardware, programs, tests and
claims were suspects. Nothing under `src/` was changed. The two earlier reviews' findings are not repeated.

```
python tests/chip/run.py build/repros3 test_review3_repros     # fails today, meant to pass after repair
python tests/chip/run.py build/random3 test_review3_random     # wider search, see "What was run"
```

There are three new faults in the hardware, all confirmed in simulation. **None of the programs in `programs/` was found
to trigger them.** No fault was found in the six repairs of `7b58b6d` or in a correctly timed multi-byte command.

**Since then:** all three faults are repaired as suggested, `test_review3_repros` passes, and the formal checks for the
transfer engine and the `SAFE` guard now include the missing properties. The claims listed below were corrected.

## Hardware

### 1. A transfer started just after `STOP` can silently never happen (medium)

- **What happens.** `STOP` acts one clock late, through the register `stop_q`. If the old transfer is already
  over on that clock, the next instruction is allowed to start a transfer, and the late stop cancels it.
  `XFER`, `RXFER` or `PXFER` completes as if it had worked, `WAIT` returns at once, and nothing is shifted. There is no fault or flag.
  Two ways to get there:
  - `STOP` runs on the exact clock of the transfer's last event, and a launch follows directly. This is the
    pattern the timed wait is for: `RXFER`, `WAITPINT`, `STOP`, `XFER`. One pin timing in the 40 tried loses the transfer.
  - `STOP`, `STOP`, `XFER` while a transfer runs. This loses it every time, with no coincidence needed.
- **Documents.** `instruction-set.md`: `STOP` ends *a running transfer*; `XFER` shifts `A` out. The comment in the RTL,
  "stop_q implies active_o", is false in both cases.
- **Who is affected.** `ps2_host.asm` and `nec_ir_rx.asm` are safe only because a `JPIN` or more stands between `STOP`
  and the next launch. A user's program need not have one.
- **Reproduce.** `transfer_after_stop_is_sent` (delay 40: 0 pulses instead of 2) and `transfer_after_two_stops_is_sent`.
- **Suspected line.** `pe_transfer_engine.v`: `launch_ready_o = ... && !active_o && legal`.
- **Smallest fix.** Add `&& !stop_q` there. The launch then waits one clock. Tried in a copy: both tests pass.
- **Why it was missed.** `test_timed_waits` has a `MOVI` between `STOP` and `XFER`. The formal property `stop_ends` in
  `channel_fv.sv` asserts that nothing is active two clocks after a stop, "before anything new can start", so a lost
  launch *satisfies* it. Add the missing property: the clock after `launch_accept`, the transfer is active.

### 2. `SAFE` survives `KEEPRX` and `KEEPTX`, so a swap can split a group (low to medium)

- **What happens.** `KEEPRX` hands bytes to the host and `KEEPTX` uses up bytes from it, but neither ends an
  earlier `SAFE`. `PUSH` and `POP`, which do the same to the queues, both end it. A program that stores a byte with `PUSHT`, says `SAFE`, then
  `KEEPRX`, can be replaced before it sends the rest: the host has 1 byte of 2.
- **Documents.** `instruction-set.md`: `SAFE` "lasts until the program next affects anything outside itself".
  section 4 of the architecture document of the time (since rewritten): a successful queue pop or push clears it.
- **Who is affected.** Only a program with unconfirmed bytes at its `SAFE`. None here has.
- **Reproduce.** `showing_bytes_ends_safe`. `KEEPTX` takes the same path but was only read.
- **Suspected line.** `pe_channel.v`: `instruction_effect_i` leaves out `rx_keep_i` and `tx_keep_i`.
- **Smallest fix.** Pass `tx_keep_i || rx_keep_i` to `pe_safe_drain` and clear `safe_q` with it. It must not join
  `instruction_effect_i`, because these two signals already depend on the guard's answer and that would make a loop.
  Tried in a copy: passes. The other choice is to change the two documents.
- **By reading only.** `LGET` does not end `SAFE` either, so a swap can take place after a program has read part of a received
  packet. For USB this looks harmless: the PC gets no answer and repeats.

### 3. A multi-byte command cut off right after its last bit writes to the wrong channel (low)

- **What happens.** Commands `0x35`-`0x37` and `0x39`-`0x3b` need the request for up to three more clocks. If chip-select
  rises first, the request is cleared to zero while bytes are still to move. The rest is then carried out as
  *write 0 to channel 0*. A `RX4` or `TX4` for channel 1 put up to 3 zero bytes in channel 0's send queue, where a UART
  program would transmit them.
- **How likely.** The host must raise chip-select less than 4 clocks (200 ns) after the last request bit's rising clock edge. That breaks the
  documented timing, so a correct host never does it; a host that is reset, unplugged or killed can. It still matters:
  before this command an aborted frame could not touch the other channel, and isolation is the project's main claim.
- **Reproduce.** `cut_command_stays_in_its_channel`: holds of 1, 2 and 3 clocks give 3, 2 and 1 stray bytes; 4 and 8 give none.
- **Suspected lines.** `pe_spi_transport.v`: `request_q <= 0` when `cs_q[1]` is high; `pe_spi_host.v`: the `later` branch trusts `opcode` and `ch`.
- **Smallest fix.** Do not clear `request_q` there. `bits_q` is cleared, and 64 new bits replace the old ones before the next command. Tried in a copy: passes.

### Smaller points, by reading only

- A read command acts at its 64th bit. If the frame is cut after that, the bytes are gone. A host can now lose four
  in this way instead of one. Not documented.
- `spi_client.py`: `get_bytes` for more than 4 bytes throws away the bytes it already has if a later command is refused, for
  example when another task's swap flushes the queue. `put_bytes` and `send` do not say how much was queued before the refusal.

## Claims, read as a sceptical judge

| Where | Claim | Problem |
|---|---|---|
| `README.md`, Status | Commit `7b58b6d` passes layout, precheck and the gate-level test | True of that commit only. `1149376` changed the hardware afterwards (`pe_spi_host.v`, `pe_spi_transport.v`), so **no layout or gate-level result is given for the current design**. Say so, or name a newer build |
| `write-up.md`, How it was checked | "The swap guard, pin driver, loader, timer, storage and packet queue are proven with no time limit" | Storage was proven at 16 and 32 words, and the chip has 48. The guard was proven with a 3-bit deadline counter, and the chip has 16 bits. `verification-plan.md` says both; the write-up does not |
| `write-up.md`, `README.md` | "The gate-level test" as evidence of unchanged timing | The clock in `test/test.py` is 10 MHz and the cell models are functional, with no delays. It shows the same clock counts, not operation at 20 MHz. That rests on timing analysis, and no slack figure is given |
| `write-up.md`, first table; `README.md` | 10BASE-T Ethernet, "Send only", "an Ethernet transmitter" | The program sends one fixed kind of frame: minimum size, broadcast, a fixed source address and EtherType, and at most 15 bytes from the host. Neither page says so |
| `write-up.md`, How it was checked | "The I2C test measures every edge against the specification's limits" | The speed test covers three of the six programs: write, single-byte read, register read. The README says this correctly |
| `write-up.md`, What went wrong | Four bugs, and "All involved something arriving one clock early or late" | Not the third. There an old program's missing `LEND` lost the new program's first packet, whatever the timing |
| `write-up.md`, step 4 | "It never swaps in the middle of something" | True only as far as `SAFE` is right, as the page says later, and see finding 2 |
| `README.md`, Status | "Ten programs for 1-Wire, WS2812, ..." | `surprise-protocols.md` lists eleven |
| `README.md`, Architecture | Storage is "latch-based, and being measured against flip-flops" | Out of date: the chip uses latches |
| `README.md`, Status | "The current design maps to 368,393 um2" | The number was written in `46d7bf1`, when the design had 64-word banks. It now has 48, four more instructions and new host commands. It is not the current design |
| `instruction-set.md` | "takes one clock unless it has to wait" | `PIN` and `ODBIT` also wait a clock when a timer event falls on it, even for `RXFER`, which leaves the pins alone. A program that uses `RXFER` as a plain timer and moves pins meanwhile gets one clock of jitter. Worth a sentence |
| `instruction-set.md` | `READRX`: "the received bits" | After `XFER` this is what pin 0 read during sending. Useful, but not documented |

Checked and correct: the word counts in the write-up's table; 14 us a byte and about 70 kB/s for the host link; eight
unplanned protocols; four additions; 2,000 USB timings; the proof depths of 18 and 10 clocks match the proof files, and the 2% and 3% UART limits match the test cases (neither was run again).

## What was tried and held up

- **The six repairs, at other clock offsets.** `late_bytes_and_ends` sweeps a second byte and its `LEND` across
  their slots together: 266 combinations, with a two-cell and an empty end marker. The packet was always
  whole or cut, the next one always correct, and `UNDERRUN` always right. The hand-over, new-program and lost-group repairs were
  followed by reading for the clocks before and after each event; no new fault.
- **Multi-byte commands.** Shortest documented set-up, hold and gap; frames cut at other places; full and empty limits; tentative
  reads and writes in progress; both channels running. `swap_during_bursts` moves a swap across 2- and 3-byte
  commands on channel 1, which `test_bursts` leaves out.
- **`JPIN`, `WAITPINT`, `STOP`, `POPS`, `SAFE` and swaps.** `live_channels` compares random programs on both channels with a
  model on every clock, while they are replaced, stopped, restarted, reset and run into deadlines as short as one clock. `STOP` met the last event 1,140 times
  in 18 scenarios. Apart from the findings, every pin and host answer agreed, so neither channel ever moved the other.

## What was run

Findings 1 to 3 were repaired in a temporary copy as suggested. The random model follows that repaired behaviour, including the
one clock that finding 1's repair adds, so `live_channels` fails for some seeds on `src/` until 1 and 2 are repaired. Another repair of
finding 1 may need the model's timing changed.

| Check | `src/` | Repaired copy |
|---|---|---|
| `test_review3_repros` | 4 of 4 fail | 4 of 4 pass |
| `late_bytes_and_ends`, 532 cases | Pass | Not run |
| `swap_during_bursts`, 23 swaps | Pass | Pass |
| `live_channels`, 18 scenarios: seeds 11-15 and 21-25, and 3-6 and 101-104 with an earlier program generator | Of seeds 11 to 14, 14 fails, from finding 1 alone; the rest not run | Pass |
| `test_timed_waits`, `test_review_repros`, `test_review2_repros`, `test_nec_ir`, `test_ps2` | Not run | Pass |

`tests/chip/review3_mutations.py` plants nine faults in the repaired copy: a write one byte too large, a read that also empties the
other channel, a `POPS` that can be undone, a `WAITPINT` that ignores the timer, an effect that leaves `SAFE` set, a `STOP`
that leaves the count, a write that goes on after a flush, and both late-packet repairs undone. All nine are noticed. At first the
`SAFE` fault was missed, because nearly every random program had a transfer after each `SAFE`; the programs were changed until it was found.

## Not covered

- Multi-byte commands during a packet, or packets with random programs on the other channel. `test_line_random` has the second, with single bytes.
- The repairs of the hand-over, new-program and lost-group bugs were swept by earlier tests only, not by new ones.
- The latch store, gate-level netlist, timing, real devices, clock skew between chip-select and the SPI clock.
- Proofs were read, not run again. Fault 1's missing property was not tried in the prover.
- The USB host code, apart from reading its two repairs. The full USB enumeration was not run with the suggested repairs.
- Claims about published protocol limits were not checked against the standards again.
