; TM1637 LED driver and key scan, controller side. Pin 0 = DIO, pin 1 = CLK, both open drain with pull-ups.
; Period = 1 us: 60 clocks at 60 MHz. CLK is then low and high for a little over 2 us each, DIO moving
; in the middle of the low time. That is inside the 250 kHz the datasheet asks for when reading keys.
; The host sends n = 1..255 and n bytes for one transaction (start, the bytes, stop), or 0 to read the keys.
; Nothing goes on the wires until the whole request is queued. One byte answers each request:
;   2 = every byte acknowledged    3 = not acknowledged (the rest is thrown away)
;   4 = DIO still low after stop   5 = keys asked for while the second half was not loaded
;   a key read that worked gives the eight key bits, first bit in bit 7, so bits 0-2 are ones.
; While CLK is held low the program waits, with no reply: after a while the host resets it.
        PIN 15, 0, 0
idle:   SAFE                    ; between transactions the program may be replaced
        JNOT PACKET, idle
        POP
        SKEQ 0
        JMP write
        FJMP keys
        MOVI 5                  ; the second half is being loaded
        JMP say
write:  SETLOOPA
        QUALIFY 1, 1, 2         ; bus free: CLK has really been high before the start
        PIN 1, 0, 1             ; start: DIO falls while CLK is high
        QUALIFY 0, 0, 1
byte:   POP
        ORI 0x300               ; bit 8 = 1 releases DIO for the ACK; bit 9 marks the end
bit:    PIN 2, 0, 2             ; CLK low
        QUALIFY 1, 0, 1         ; hold
        ODBIT 0, 0
        QUALIFY 1, 0, 1         ; set-up
        PIN 2, 0, 0
        QUALIFY 1, 1, 2         ; high time, counted from when CLK is really high
        SHR 1
        SKEQ 1
        JMP bit
        SAMPLESHIFT 0           ; still in the ninth clock: A = 2, or 3 if not acknowledged
        PIN 2, 0, 2             ; the device lets go of DIO here
        JBIT 0, 1, nack
        LOOP byte
stop:   QUALIFY 1, 0, 1
        PIN 1, 0, 1
        QUALIFY 1, 0, 1
        PIN 2, 0, 0
        QUALIFY 1, 1, 2
        PIN 1, 0, 0             ; stop: DIO rises while CLK is high
        RXFER 8                 ; a released wire is high long before this
        WAITPINT 0, 1
        STOP
        JPIN 0, 1, say
        MOVI 4
say:    PUSH
        JMP idle
nack:   LOOP skip               ; throw away the rest of the request
        MOVI 3
        JMP stop
skip:   POP
        JMP nack

SECOND
keys:   QUALIFY 1, 1, 2
        PIN 1, 0, 1             ; start
        QUALIFY 0, 0, 1
        MOVI 0x342              ; command 0x42, read keys, with the ACK bit and end mark
cbit:   PIN 2, 0, 2
        QUALIFY 1, 0, 1
        ODBIT 0, 0
        QUALIFY 1, 0, 1
        PIN 2, 0, 0
        QUALIFY 1, 1, 2
        SHR 1
        SKEQ 1
        JMP cbit
        SAMPLESHIFT 0
        PIN 2, 0, 2
        JBIT 0, 1, end          ; A = 3: nobody there
        SETLOOP 9               ; eight key bits, then the device's ACK
kbit:   QUALIFY 1, 0, 2
        PIN 2, 0, 0
        QUALIFY 1, 1, 2
        SAMPLESHIFT 0
        PIN 2, 0, 2
        LOOP kbit
        JBIT 0, 0, acked
        MOVI 7                  ; no ACK after the keys: answer 3
acked:  SHR 1
end:    QUALIFY 1, 0, 1
        PIN 1, 0, 1
        QUALIFY 1, 0, 1
        PIN 2, 0, 0
        QUALIFY 1, 1, 2
        PIN 1, 0, 0             ; stop
        RXFER 8
        WAITPINT 0, 1
        STOP
        JPIN 0, 1, told
        MOVI 4
told:   PUSH
back:   FJMP idle
        JMP back
