; Two full-duplex bytes per CS assertion. Host must supply complete pairs.
; Config width=8, MSB first, count=16, delay=period=H >= 4.
; SCLK pauses low between bytes if TX data or RX FIFO space is unavailable.
; No SAFE declaration is allowed while CS is asserted.
PIN 15, 8, 11
SAFE
next: POP
PIN 8, 0, 8
PXFER 16
WAIT
READRX
PUSH
POP
PXFER 16
WAIT
PIN 8, 8, 8
READRX
PUSH
SAFE
JMP next
