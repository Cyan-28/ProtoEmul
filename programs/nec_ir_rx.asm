; NEC infrared receiver for a demodulator whose output is low during carrier. Pin 0.
; Period = 56 us, a tenth of the NEC unit: 1125 clocks at 20 MHz, 3375 at 60.
; The host gets 0 for a repeat code, or 1 then four bytes, last sent byte first and
; each with its first bit at the top. It should check the inverted copies.
; A frame that stops part way is dropped after 3.4 ms, and the host sees nothing of it.
        PIN 15, 0, 0
hunt:   SAFE
        QUALIFY 0, 0, 120       ; only a leader stays low for 6.75 ms
        WAITPIN 0, 1
        RXFER 45
        WAIT
        SAMPLE 0                ; 2.5 ms on: in the middle of a repeat code's last mark
        PUSHT
        JBIT 0, 0, keep
        SETLOOP 32
mark:   RXFER 60                ; the next mark must start in time
        WAITPINT 0, 0
        STOP
        JPIN 0, 1, lost
        RXFER 60                ; and end in time
        WAITPINT 0, 1
        STOP
        JPIN 0, 0, lost
        RXFER 15
        WAIT
        SAMPLESHIFT 0           ; 0.84 ms on: a 0 has reached the next mark, a 1 has not
        LOOP mark
        PUSH
        SHR 8
        PUSH
        SHR 8
        PUSH
        SHR 8
        PUSH
        JMP hunt
lost:   DROPRX
        JMP hunt
keep:   KEEPRX
        JMP hunt
