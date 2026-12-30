# TM1637 LED display and key scan

`programs/tm1637.asm` is the controller: pin 0 DIO, pin 1 CLK, both open drain, period 60 clocks at 60 MHz.
`tools/host/tm1637.py` builds requests and reads replies. Tested in simulation only, against a device written from
[Titan Micro's datasheet V2.4](https://akizukidenshi.com/goodsaffix/TM1637_V2.4_EN.PDF) (`tests/chip/test_tm1637.py`).

| Measured (least) | Pull-ups ideal | 1.2 us rise | Datasheet limit |
|---|---|---|---|
| CLK low | 2,067 ns | 3,267 ns | 400 ns (PWCLK) |
| CLK high | 2,083 ns | 2,083 ns | 1 us (tWAIT, CLK up to down) |
| CLK period, writing | 4.20 us | 5.40 us | 2 us (500 kHz) |
| CLK period, reading keys | 4.15 us | 5.35 us | 4 us ("less than 250K") |
| DIO set-up | 1,033 ns | 1,033 ns | 100 ns |
| DIO hold | 1,067 ns | 1,067 ns | 100 ns |

**Words:** 46 and 40 of 48, two halves: writes in the first, key reading in the second. Cost: a key request made
while a replacement is loading is answered 5 and must be repeated.

**Does not work**
- While CLK is held low there is no reply; the host must reset the channel if it stays so. A DIO stuck low reads as an
  acknowledgement, and is only found after the stop, answered 4.
- The reply says only that some byte was refused, not which.
- The module's supply: the datasheet asks for 4.5 to 5.5 V and VIH 0.7 VDD, so real use needs level shifting
  (or an out-of-specification 3.3 V module). Not tried on hardware.

**Awkward:** one loop counter, so the bit loop counts with a marker bit in `A`. Key bits arrive reversed, because
`SAMPLESHIFT` only shifts left; the host turns them round.

**Documents:** nothing found wrong. Left out: what `SETLOOPA` and `LOOP` do with a count of 0, and how long
`QUALIFY` lasts beyond its whole periods.
