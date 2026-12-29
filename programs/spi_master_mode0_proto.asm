; SPI master mode 0, 8-bit full-duplex, one byte per chip-select assertion.
; Local pins: 0=MOSI, 1=SCLK, 2=MISO input, 3=active-low CS.
; Config width=8, MSB first, count=16 half-cycles, delay=period=H >= 4.
; The device's data must be valid 2 clocks and its set-up before H clocks have passed since SCLK
; fell. Between bursts CS is high for as little as 6 clocks, 100 ns at 60 MHz. If the device needs
; longer, add QUALIFY 3, 1, n after the PIN that releases it: n more periods.
PIN 15, 8, 11
SAFE
next: POP
PIN 8, 0, 8
PXFER 16
WAIT
PIN 8, 8, 8
READRX
PUSH
SAFE
JMP next
