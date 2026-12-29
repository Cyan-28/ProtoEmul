; SPI master mode 2, 8-bit full duplex, MSB first, one byte per chip select.
; Local pins: 0=MOSI, 1=SCLK, 2=MISO input, 3=active-low CS.
; Clock idles high; the other device samples on the falling edge, and so do we.
; period = half a clock cycle. The accumulator holds the unsent bits above the received
; ones: SAMPLESHIFT moves both along. QUALIFY times each half cycle on the real pin.
; Between bytes CS is high for as little as 5 clocks, 83 ns at 60 MHz. If the device needs
; longer, add QUALIFY 3, 1, n after the PIN that releases it: n more periods.
PIN 15, 10, 11
SAFE
next: POP
PIN 8, 0, 8
SETLOOP 8
bit: JBIT 7, 1, one
PIN 3, 2, 3
JMP setup
one: PIN 3, 3, 3
setup: QUALIFY 1, 1, 1
SAMPLESHIFT 2
PIN 2, 0, 2
QUALIFY 1, 0, 1
LOOP bit
PIN 2, 2, 2
QUALIFY 1, 1, 1
PIN 8, 8, 8
PUSH
SAFE
JMP next
