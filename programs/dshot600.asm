; DShot600 sender, flight-controller side. Pin 0 = signal, idle low. Pin 1 = high while armed.
; Settings: width 16, MSB first, first delay 36, period 17 clocks at 60 MHz (tools/host/dshot.py).
; The host loads the check words of tools/host/dshot.py first: they count the 16 bits here.
; Host sends 2, high byte, low byte: a finished 16-bit frame, CRC included. The newest one wins.
; The last frame is repeated 255 times. Then the program disarms: it sends motor stop for ever and
; takes no frame but a stop (0x0000), which arms it again. It starts disarmed.
        PIN 3, 0, 3
fail:   PIN 2, 0, 2
        MOVI 0                  ; motor stop
        SETLOOP 1
send:   CHECKNEW
bit:    PIN 1, 1, 1             ; 100 clocks a bit
        XFER 1                  ; after 37 clocks: low for a 0
        WAIT
        RXFER 1                 ; a timer: 38 clocks more
        WAIT
        PIN 1, 0, 1             ; after 75 clocks: low for a 1
        QUALIFY 0, 0, 1
        SHL 1
        CHECKBIT                ; bit 0 is 0, so this counts
        JNOT CHECKED, bit       ; true after 16
        SHR 16                  ; the frame again
        QUALIFY 0, 0, 127       ; 74 us between frames
        QUALIFY 0, 0, 127
        SAFE                    ; the program may be replaced here. A new one sends at once, so not before the gap
        JNOT PACKET, again
new:    POP                     ; the length, 2
        JPIN 1, 1, take
        POP                     ; disarmed: only 0x0000 arms
        SKEQ 0
        JMP refuse
        POP
        SKEQ 0
        JMP fail
        PIN 2, 2, 2
        SETLOOP 255
        JMP send
refuse: POP
        JMP fail
take:   POP
        POPS
        SETLOOP 255
        NOP                     ; the queue's next length takes a few clocks to show
        NOP
        NOP
        JIF PACKET, new         ; a newer one is waiting
        JMP send
again:  LOOP send
        JMP fail
