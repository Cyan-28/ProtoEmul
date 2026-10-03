; Paced 8N1 RX, local input pin 0. No protocol-specific hardware opcode.
; Config: width=16, LSB first, count=10, period=B >= 32, first_delay=floor(B/2).
; Sender must wait >= 11*B clocks of idle high between frames (and after errors).
; A full RX queue blocks PUSH without changing the byte. Resume only after host
; drains the queue and another idle gap. Continuous reception is not supported.
PIN 1, 0, 0
reacquire: QUALIFY 0, 1, 10
SAFE
WAITPIN 0, 0
RXFER 10
WAIT
READRX
JBIT 6, 1, reacquire    ; Ten samples in a 16-bit right-shifting register: start=6
JBIT 15, 0, reacquire   ; stop=15, payload=14:7
SHR 7
PUSH
JMP reacquire
