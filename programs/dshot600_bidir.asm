; Bidirectional DShot600: the line inverted, one frame for each message from the host, and the speed
; controller's eRPM reply sampled on the same wire. Pin 0 = signal, idle high, pulled up.
; Settings as dshot600.asm; no check words. The host sends the frame INVERTED (tools/host/dshot.py).
; Reply to the host: 14 bytes, seven groups of 16 line samples, decoded by dshot.decode_reply.
; A reply is taken only when the host has read the one before. Without a reply nothing is stored.
; It does NOT repeat frames: taking the reply overwrites the accumulator, the only place a frame
; can be kept. A late or dead host means no frames, and the speed controller's signal-loss timeout.
        PIN 1, 1, 1
next:   SAFE                    ; the program may be replaced while it waits for the host
        JNOT PACKET, next
new:    POP                     ; the length, 2
        POP
        POPS
        NOP                     ; the queue's next length takes a few clocks to show
        NOP
        NOP
        JIF PACKET, new         ; a newer one is waiting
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
        SETLOOP 6
group:  READRX
        RXFER 16                ; the next group runs while this one is stored
        PUSHT
        SHR 8
        PUSHT
        LOOP group
        READRX
        PUSHT
        SHR 8
        PUSHT
        KEEPRX
back:   QUALIFY 0, 1, 127       ; 72 us of quiet line before the next frame
        QUALIFY 0, 1, 127
        JMP next
