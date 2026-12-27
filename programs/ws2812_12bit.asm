; WS2812 LED strip with 4-bit colours, each sent as an 8-bit value of 17 times
; the digit. Half the host bytes, so 10 LEDs fit in the queue and never wait.
; Settings and host format as ws2812_24bit.asm; each byte holds two digits, the
; first in the high half. An even number of digits is needed.
        PIN 1, 0, 1
main:   SAFE
        JNOT PACKET main
        POP
byte:   POP
        ORI 0x100               ; bit 12 after one digit, bit 16 after two
digit:  SETLOOP 4
        QUALIFY 0, 0, 1
        JMP one
pad1:   QUALIFY 0, 0, 3
one:    PIN 1, 1, 1
        XFER 1
        WAIT
        NOP
        NOP
        NOP
        NOP
        NOP
        PIN 1, 0, 1
        SHL 1
        LOOP pad1
        SHR 4                   ; the same digit again
        SETLOOP 4
        QUALIFY 0, 0, 1
        JMP two
pad2:   QUALIFY 0, 0, 3
two:    PIN 1, 1, 1
        XFER 1
        WAIT
        NOP
        NOP
        NOP
        NOP
        NOP
        PIN 1, 0, 1
        SHL 1
        LOOP pad2
        JBIT 16, 0, digit
        JIF TXDATA byte
        SETLOOP 255
dry:    JIF TXDATA byte
        QUALIFY 0, 0, 3
        LOOP dry
        SETLOOP 255
latch:  QUALIFY 0, 0, 12
        LOOP latch
        JMP main
