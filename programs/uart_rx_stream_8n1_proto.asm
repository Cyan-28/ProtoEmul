; Streaming 8N1 RX on local pin 0. Config width=16, LSB first, count=10,
; period=B >= 32, first_delay=floor(B/2). Initial/error recovery needs >=11*B
; idle-high clocks. After valid frames, one stop bit suffices for the next start.
; TRYPUSH drops a complete byte if the RX queue is full and reports overflow.
; Back to back frames need the sender's rate within 2% at B=32, 2.5% at 40, 3% at 174.
; It never delays the next frame. Execution must stay enabled during a stream.
PIN 1, 0, 0
reacquire: QUALIFY 0, 1, 10
next: SAFE
WAITPIN 0, 0
RXFER 10
WAIT
READRX
JBIT 6, 1, reacquire
JBIT 15, 0, reacquire
SHR 7
TRYPUSH
JMP next
