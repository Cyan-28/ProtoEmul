; Four full-duplex bytes per CS assertion. Host must supply complete groups.
; Config width=8, MSB first, count=16, delay=period=H >= 4.
; Requires a 32-word bank: this unrolled program uses 26 words.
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
READRX
PUSH
POP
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
