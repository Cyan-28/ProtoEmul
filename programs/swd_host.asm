; Serial Wire Debug host. Pins 0 = SWDIO (pulled up), 1 = SWCLK.
; Period = 50 ns or more: the least time between the falling edge and a sample.
; Every byte goes out bit 7 first, so the host reverses bytes: SWD sends bit 0 first.
; Host sends n = 1..8 then a byte for n plain bits: line resets, the switch from JTAG,
; idle cycles, and the data and parity of a write. There is no reply.
; Host sends 0 then a request byte for a transfer. The reply's low three bits are the
; ACK (4 = OK, 2 = WAIT, 1 = FAULT, 7 = nobody). A read that was OK adds four bytes,
; bits 24-31 first, then a byte with the parity in bit 0. Turnarounds are done here,
; and a data phase is never clocked after WAIT or FAULT.
start:  PIN 3, 0, 3
next:   SAFE
        POP
        SKNE 0
        JMP request
        SETLOOPA
        POP
        JMP bits
request: POP
        ORI 0x100               ; marks a request; bit 16 once it has gone out
        SETLOOP 8
bits:   PIN 3, 0, 3             ; clock low, data may change
        JBIT 7, 0, zero
        PIN 1, 1, 1
zero:   SHL 1
        QUALIFY 1, 0, 1
        PIN 2, 2, 2             ; the target samples here
        QUALIFY 1, 1, 1
        LOOP bits
        JBIT 16, 0, next
        SETLOOP 4               ; turnaround and three ACK bits
read:   PIN 3, 0, 2             ; clock low, data released
        QUALIFY 1, 0, 1
        SAMPLESHIFT 0           ; valid since the last rising edge
        PIN 2, 2, 2
        LOOP read
        PUSH
        JBIT 17, 0, turn        ; a write, or the parity bit has just been read
        JBIT 2, 0, turn
        JBIT 1, 1, turn
        SETLOOP 32
data:   PIN 3, 0, 2
        QUALIFY 1, 0, 1
        SAMPLESHIFT 0
        PIN 2, 2, 2
        LOOP data
        PUSH
        SHR 8
        PUSH
        SHR 8
        PUSH
        SHR 8
        PUSH
        JMP read                ; LOOP has run out, so this reads one bit: the parity
turn:   PIN 2, 0, 2
        QUALIFY 1, 0, 1
        PIN 2, 2, 2
        JMP start               ; drive the line low again
