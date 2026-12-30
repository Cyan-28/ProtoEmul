# Review of the newest parts: findings

Reviewed commit: `7a24ffc`, the first with SRAM queues, the channel link and the check over single bits. A fresh AI session was
asked to break those, the recent area savings, the CAN node and the ping software. It had the documents and the sources, and wrote its own tests.

**It found no fault in the hardware.** It found seven in the CAN program and the host software. All but one case are repaired, three of them since
the chip has longer programs.

```
python tests/chip/run.py out/review5 test_review5       # about an hour; takes a filter as its third argument
```

Every test has a control, a case that passed from the start. Cases named `limit_` show the limits, and are expected to fail.

## Repaired

| Fault | Repair | Test |
|---|---|---|
| `can_timing` accepted bit rates that lost frames sent back to back: 600 and 800 kbit/s and 1 Mbit/s, and by calculation 333 kbit/s | It refuses a rate unless the program can tell a frame's end in time and a received bit is within 2%. 50, 100, 125, 250, 400 and 500 kbit/s are tested | `can_back_to_back` |
| A ping one byte over the longest frame stopped the host software, so anyone on the network could | Frames over 1,518 bytes are ignored | `oversized_ping` |
| With the receive queue full, the host could be given a CAN frame that nobody sent. The program cannot see that the end of a frame did not fit | The host software checks each frame's length, and counts those cut short in `damaged` | `can_unread` |
| A remote frame sent with a length also carried data, which CAN forbids | It has the length only. The test's model of another node had the same fault, and is repaired too | `can_remote` |
| After another node's error frame, the program went on counting bits and missed the repeat that follows | Six dominant bits in a row now end a frame at once | `can_frame_repeated` |
| An error reported after the acknowledgement, or a dominant CRC delimiter, was not noticed, and the host got the frame twice | The frame is passed on only when it is nearly over and nobody has objected | `can_errors` |
| Two nodes starting almost together could spoil both frames | The program looks at the bus once more just before its start bit, samples earlier while it sends, and repeats what was lost | `can_rival` |

## Limit of the CAN program

- **A frame can arrive twice** if another node saw a wrong last stuffed bit, the one after the CRC, that the chip read as right for the frame.
  The sender repeats such a frame, and the host gets both.

## What held

- *Queues:* the random test at 60,000 clocks with 8 seeds.
- *Link and repeater:* a port paused until every queue was full gave whole frames in order afterwards. Restarting as documented, at six
  moments of a crossing frame, was clean each time.
- *Program store and settings:* 131,000 random writes and 16,720 swaps with the real latches.
- *Ping:* every size from 0 to 1,472 bytes, and 200,000 altered packets.
- *Read only, with no new tests:* the shared CRC register, the shared shifter, the SPI reply, the divider, the bit check and the status pins.

The reviewer did not run the finished netlist, the proofs or USB.
