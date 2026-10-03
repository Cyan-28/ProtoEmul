; SPI master mode 0, 8-bit full-duplex, one byte per chip-select assertion.
; Local pins: 0=MOSI, 1=SCLK, 2=MISO input, 3=active-low CS.
; Config width=8, MSB first, count=16 half-cycles, delay=period=H >= 4.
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
