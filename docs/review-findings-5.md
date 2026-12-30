# Review of the newest parts: findings

Reviewed commit: `7a24ffc`, the first with SRAM queues, the channel link and the check over single bits. A fresh AI session was
asked to break those, the recent area savings, the CAN node and the ping software. It had the documents and the sources, and wrote its own tests.

**It found no fault in the hardware.** It found seven in the CAN program and the host software. Four are repaired. Three are limits of
the CAN program, which has no free words left in either half.

```
python tests/chip/run.py out/review5 test_review5       # about an hour; takes a filter as its third argument
```

Every test has a control, a case that passed from the start. Cases named `limit_` show the three limits, and are expected to fail.

## Repaired

| Fault | Repair | Test |
|---|---|---|
| `can_timing` accepted bit rates that lost frames sent back to back: 600 and 800 kbit/s and 1 Mbit/s, and by calculation 333 kbit/s | It refuses a rate unless the program can tell a frame's end in time and a received bit is within 2%. 50, 125, 250, 400, 500 and 667 kbit/s are tested | `can_back_to_back` |
| A ping one byte over the longest frame stopped the host software, so anyone on the network could | Frames over 1,518 bytes are ignored | `oversized_ping` |
| With the receive queue full, the host could be given a CAN frame that nobody sent. The program cannot see that the end of a frame did not fit | The host software checks each frame's length, and counts those cut short in `damaged` | `can_unread` |
| A remote frame sent with a length also carried data, which CAN forbids | It has the length only. The test's model of another node had the same fault, and is repaired too | `can_remote` |

## Limits of the CAN program

- **After an error frame it misses the next frame.** It cannot stop in the middle of a frame when another node reports an error, so it goes on
  counting bits. It neither acknowledges nor delivers the repeat that follows. If another node acknowledges it, the chip's host never sees that frame.
- **A frame can arrive twice.** Errors after the last bit of the CRC are not noticed: a wrong last stuffed bit or CRC delimiter, or an
  error reported after the acknowledgement. The sender repeats such a frame, and the host gets both.
- **Two nodes starting almost together can spoil both frames.** The chip last looks at the bus up to 0.4 of a bit before its own start bit. In the test a rival 0.5%
  fast had to start within a window of about 3% of a bit. The rival sends again by itself. The chip's host is told `error` and must send again.

## What held

- *Queues:* the random test at 60,000 clocks with 8 seeds.
- *Link and repeater:* a port paused until every queue was full gave whole frames in order afterwards. Restarting as documented, at six
  moments of a crossing frame, was clean each time.
- *Program store and settings:* 131,000 random writes and 16,720 swaps with the real latches.
- *Ping:* every size from 0 to 1,472 bytes, and 200,000 altered packets.
- *Read only, with no new tests:* the shared CRC register, the shared shifter, the SPI reply, the divider, the bit check and the status pins.

The reviewer did not run the finished netlist, the proofs or USB.
