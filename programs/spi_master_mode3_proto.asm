; SPI master mode 3, 8-bit full duplex, MSB first, one byte per chip select.
; Local pins: 0=MOSI, 1=SCLK, 2=MISO input, 3=active-low CS.
; Clock idles high; the other device samples on the rising edge, and so do we.
; period = half a clock cycle. The accumulator holds the unsent bits above the received
; ones: SAMPLESHIFT moves both along. QUALIFY times each half cycle on the real pin.
; Between bytes CS is high for as little as 5 clocks, 83 ns at 60 MHz. If the device needs
; longer, add QUALIFY 3, 1, n after the PIN that releases it: n more periods.
PIN 15, 10, 11
SAFE
next: POP
PIN 8, 0, 8
QUALIFY 1, 1, 1
SETLOOP 8
bit: JBIT 7, 1, one
PIN 3, 0, 3
JMP lead
one: PIN 3, 1, 3
lead: QUALIFY 1, 0, 1
SAMPLESHIFT 2
PIN 2, 2, 2
QUALIFY 1, 1, 1
LOOP bit
PIN 8, 8, 8
PUSH
SAFE
JMP next
