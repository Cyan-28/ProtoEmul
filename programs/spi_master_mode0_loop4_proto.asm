; Four bytes per CS using the single bounded loop counter: 13 words.
; Change SETLOOP to a fixed 1..255 byte count. No nested loops.
; Width=8, MSB first, count=16, delay=period=H >= 4.
; Host must supply a complete group and drain RX while the transaction runs.
; Unlike the unrolled program, even the final PUSH precedes CS release.
PIN 15, 8, 11
SAFE
next: SETLOOP 4
byte: POP
PIN 8, 0, 8
PXFER 16
WAIT
READRX
PUSH
LOOP byte
PIN 8, 8, 8
SAFE
JMP next
