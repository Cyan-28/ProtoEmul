; NEC infrared receiver for a demodulator whose output is low during carrier. Pin 0.
; Period = 1125 clocks at 20 MHz: 56 us, a tenth of the NEC unit.
; The host gets 0 for a repeat code, or 1 then four bytes, last sent byte first and
; each with its first bit at the top. It should check the inverted copies.
        PIN 15, 0, 0
hunt:   SAFE
        QUALIFY 0, 0, 120       ; only a leader stays low for 6.75 ms
        WAITPIN 0, 1
        RXFER 45
        WAIT
        SAMPLE 0                ; 2.5 ms on: in the middle of a repeat code's last mark
        PUSH
        JBIT 0, 0, hunt
        WAITPIN 0, 0
        SETLOOP 32
bit:    WAITPIN 0, 1            ; the end of the mark
        RXFER 15
        WAIT
        SAMPLESHIFT 0           ; 0.84 ms on: a 0 has reached the next mark, a 1 has not
        WAITPIN 0, 0
        LOOP bit
        PUSH
        SHR 8
        PUSH
        SHR 8
        PUSH
        SHR 8
        PUSH
        JMP hunt
