; WS2812 LED strip, full 8-bit colours. Pin 0 = data, driven both ways.
; Settings: first delay 6, period 2, width 8, most significant bit first.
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
        QUALIFY 0, 0, 1         ; as long as the usual path through pad
        JMP bit
pad:    QUALIFY 0, 0, 3
bit:    PIN 1, 1, 1             ; high
        XFER 1                  ; after 350 ns take the bit's level
        WAIT
        NOP
        NOP
        NOP
        NOP
        NOP
        PIN 1, 0, 1             ; low after 700 ns
        SHL 1
        JBIT 16, 0, pad
        JIF TXDATA byte
        SETLOOP 255             ; the host is late: wait 100 us before giving up
dry:    JIF TXDATA byte
        QUALIFY 0, 0, 3
        LOOP dry
        SETLOOP 255             ; then at least 300 us low makes the strip show it
latch:  QUALIFY 0, 0, 12
        LOOP latch
        JMP main
