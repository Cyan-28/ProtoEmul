; PS/2 host, both directions. Pins 0 = DATA, 1 = CLK, open drain with pull-ups.
; Period = 5 us: 100 clocks at 20 MHz, 300 at 60. The keyboard or mouse makes the clock.
; Every reply is two bytes. A second byte of 0-7 is a received frame: put it above
; the first byte and the 11 bits are start, data bit 0 first, odd parity, stop.
; A second byte of 0x80 follows a sent byte; the first is then 0 if it was accepted.
; To send, the host gives two bytes: data bits 0-4, then bits 5-7, odd parity and 1,
; each from bit 7 down. Bit 2 is 1 in the first and 0 in the second.
; Part of a frame is dropped without a reply. A command with no device attached waits:
; the host should give up after 15 ms and replace the program with a deadline.
        PIN 15, 0, 0
idle:   SAFE
        JIF TXDATA send
        JPIN 1, 1, idle
        RXFER 1                 ; ignore anything shorter than this
        WAIT
        SAMPLE 1                ; clears A as well
        JBIT 0, 1, idle
        SETLOOP 11
bit:    RXFER 63                ; a device that goes away mid-frame is given 315 us
        WAITPINT 1, 0
        STOP
        JPIN 1, 1, idle
        QUALIFY 1, 0, 1
        SAMPLESHIFT 0
        QUALIFY 1, 1, 1
        LOOP bit
        PIN 2, 0, 2             ; hold the device off until the host has room
        PUSH
        SHR 8
        PUSH
        QUALIFY 1, 0, 21
        PIN 2, 0, 0
        JMP idle
send:   PIN 2, 0, 2             ; at least 100 us low asks for the bus
        QUALIFY 1, 0, 22
        PIN 1, 0, 1             ; the start bit
        QUALIFY 0, 0, 1
        PIN 2, 0, 0
part:   POP
        SETLOOP 5
out:    QUALIFY 1, 0, 1         ; data may change while the clock is low
        ODBIT 0, 7
        SHL 1
        QUALIFY 1, 1, 1
        LOOP out
        JBIT 7, 1, part
        QUALIFY 1, 0, 1         ; the device answers with a low
        SAMPLE 0
        PUSH
        MOVI 0x80
        PUSH
        QUALIFY 1, 1, 1
        QUALIFY 0, 1, 1
        JMP idle
