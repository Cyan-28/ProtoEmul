# Nintendo 64 controller bus

Both ends work in simulation at 60 MHz, from the documents alone. No real hardware was tried.

| Time, us | Published | Measured | Source |
|---|---|---|---|
| 1: low | 1 | 1.03 | Q |
| 0: low | 3 | 3.02 | Q |
| Bit | 4 | 4.07 to 4.12 | N, Q |
| Console stop: low | 1 | 1.03 | Q |
| Controller stop: low | 2 | 2.00 | Q |
| Our reply delay | within 7 | 1.41 to 1.78 | Q |
| Latest reply we accept | 62.5 (accessory commands) | at least 55; 90 refused | N |

N: <https://n64brew.dev/wiki/Joybus_Protocol>. Q: <https://www.qwertymodo.com/hardware-projects/n64/n64-controller>.
Neither gives tolerances. The test allows the chip 0.25 us and runs its peers up to 10% fast or slow.

## Words

- `n64_console.asm`: 48 of 48. One-byte commands (identify, poll, reset). The host gives the reply length and gets the
  bytes plus a status.
- `n64_controller.asm`: 46 + 30 in two halves. Answers identify, reset and poll with the newest queued state.

## What does not work

- No accessory reads or writes (0x02, 0x03); identify always reports an empty pak slot.
- Polls get no answer while a replacement's second half is loading, or before the first state.
- The controller reads only a command's first byte, so a longer message starting 0x00, 0x01 or 0xFF would be answered.
- Extra reply data is noticed only if it starts within about 8 us of the stop bit.
- The host must queue states as whole 4-byte writes, and not much faster than polls arrive.

## Awkward

- A wait with a time limit takes four words (`RXFER`, `WAITPINT`, `STOP`, `JPIN`) and, with no call, is repeated.
- One loop counter: bits are counted with a marker bit in `A`.

## Documents

- `QUALIFY` and `RXFER` overheads (synchronisers, a few clocks) are not quantified.
- Whether `TXDATA` counts bytes taken with `POPT` is not stated. It does not.
- The new-protocol page shows no time-limited wait.

## Best hardware change

A one-word wait for a level with a time limit would save about 8 words in the console and 6 in the controller's first half.
