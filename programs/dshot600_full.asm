; Bidirectional DShot600 that repeats: what dshot600.asm and dshot600_bidir.asm could each do only half of.
; Pin 0 = signal, inverted: idle high, pulled up. Pin 1 = high while armed.
; Settings: width 32, MSB first, first delay 36, period 17 clocks at 60 MHz (tools/host/dshot.py).
; The host sends 2, high byte, low byte: a frame INVERTED, as for dshot600_bidir.asm. The newest one wins.
; Each frame is sent 255 times. Then the program disarms: it sends motor stop for ever and takes
; no frame but a stop, which arms it again. It starts disarmed.
; Reply to the host: 14 bytes, decoded by dshot.decode_reply, when the host has read the one before.
; A holds the frame in its top half and how often it is still to be sent in its lowest byte, under a 1
; in bit 8, which goes with the last of them. The spare register keeps both while A sends bits and takes in the reply.
fail:   PIN 3, 1, 2             ; disarmed; the pull-up holds the line high
        MOVI 0
        ADDI -16
        SHL 16                  ; the stop frame, inverted: fff0
        ORI 1
send:   COPY
        SETLOOP 16
bit:    PIN 1, 0, 1             ; 100 clocks a bit
        XFER 1                  ; after 37 clocks: high for a 0
        WAIT
        RXFER 1                 ; a timer: 38 clocks more
        WAIT
        PIN 1, 1, 1             ; after 75 clocks: high for a 1
        QUALIFY 0, 1, 1
        SHL 1
        LOOP bit
        PIN 1, 1, 0             ; let go of the wire
        JNOT RXEMPTY, back      ; the host has not read the last reply: skip this one
        RXFER 50                ; 14 us
        WAIT
        RXFER 63                ; a time limit: to 33 us
        WAITPINT 0, 0
        JPIN 0, 0, got
        RXFER 63                ; and to 51 us
        WAITPINT 0, 0
        JPIN 0, 1, back         ; no reply
got:    STOP
        RXFER 16                ; seven groups of 16 samples, 17 clocks apart
        SETLOOP 7
group:  READRX
        RXFER 16                ; the next group runs while this one is stored. The last finds nothing
        PUSHT
        SHR 8
        PUSHT
        LOOP group
        KEEPRX
back:   QUALIFY 0, 1, 127       ; 72 us of quiet line before the next frame
        QUALIFY 0, 1, 127
        SWAP                    ; the frame again
        SAFE                    ; the program may be replaced here
        JIF PACKET, new
        ADDI -1
        JBIT 8, 1, send
        JMP fail
new:    POP                     ; the length, 2
        POP
        POPS
        JPIN 1, 1, take
        ADDI 16                 ; disarmed: only a stop arms. fff0 and up carry into bit 16, and are throttle 0
        JBIT 16, 0, fail
        ADDI -16
        PIN 2, 2, 2
take:   SHL 16
        ORI 0x1fe               ; and the queue's next length takes a few clocks to show
        JIF PACKET, new         ; a newer one is waiting
        JMP send
