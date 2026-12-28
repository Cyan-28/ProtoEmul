; WS2812 LED strip, full 8-bit colours. Pin 0 = data, driven both ways.
; Settings: first delay 18 and period 10 at 60 MHz, 11 and 6 at 40 MHz; width 8, most
; significant bit first. High lasts first delay + 1 clocks for a 0, twice that + 3 for a 1.
; Host sends n = 1..15, then n or more bytes in strip order (green, red, blue).
; Sending starts once n bytes are waiting and ends when none has come for 100 us.
; A host that stalls for longer must clear the send queue before the next frame.
; The shift register places the edge that carries the bit, so it has no jitter.
        PIN 1, 0, 1
main:   SAFE
        JNOT PACKET main
        POP
byte:   POP
        ORI 0x100               ; reaches bit 16 when the byte is out
        QUALIFY 0, 0, 2         ; as long as the usual path through pad
        JMP bit
pad:    QUALIFY 0, 0, 3
bit:    PIN 1, 1, 1             ; high
        XFER 1                  ; after 320 ns take the bit's level
        WAIT
        RXFER 1
        WAIT
        PIN 1, 0, 1             ; low after 680 ns
        SHL 1
        JBIT 16, 0, pad
        JIF TXDATA byte
        SETLOOP 255             ; the host is late: wait 100 us before giving up
dry:    JIF TXDATA byte
        QUALIFY 0, 0, 3
        LOOP dry
        SETLOOP 255             ; then at least 300 us low makes the strip show it
latch:  QUALIFY 0, 0, 7
        LOOP latch
        JMP main
