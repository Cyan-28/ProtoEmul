; CAN 2.0 listener: every bit on the bus, never driving it, so it cannot acknowledge.
; Pin 0 = RXD. The period is about 60% of a bit; the first delay is a bit less 4 clocks.
; The host gets the line bits eight to a byte from the start bit, stuffing included,
; then 0xff for the end of the frame. A frame contains no eight 1s in a row, so 0xff
; never appears inside one, and any bits missing before it were 1s.
; It aligns to the start bit only: see docs/surprise-protocols.md for the clock limit.
        PIN 15, 0, 0
        SAFE
        QUALIFY 0, 1, 17
next:   SAFE
        MOVI 0
        SETLOOP 8
        WAITPIN 0, 0
        QUALIFY 0, 0, 1
bit:    SAMPLESHIFT 0
        RXFER 1                 ; a timer, so the paths below need not match
        SKNE 0xff
        JMP end
        LOOP timer
        TRYPUSH                 ; never waits: a late host loses bytes, not the timing
        SETLOOP 8
timer:  WAIT
        JMP bit
end:    TRYPUSH
        WAIT
        JMP next
