; NEC infrared remote transmitter with its 38 kHz carrier. Pin 0 = LED, high = lit.
; Period = a third of a carrier cycle, less the instructions: 173 clocks at 20 MHz, 519 at 60.
; Host sends 4 then address, inverted address, command, inverted command; or 0 for
; the repeat code of a held key. A zero byte comes back when the frame has gone.
        PIN 1, 0, 1
main:   SAFE
        JNOT PACKET main        ; nothing starts until the whole frame is here
        POP
        SHL 8
        ORI 1
lead:   SETLOOP 171             ; twice 171 carrier cycles is 9 ms
lcyc:   PIN 1, 1, 1
        QUALIFY 0, 1, 1
        PIN 1, 0, 1
        QUALIFY 0, 0, 2
        LOOP lcyc
        JBIT 0, 0, space
        SHR 1
        JMP lead
space:  SHR 7                   ; the length again
        QUALIFY 0, 0, 127       ; 2.25 ms
        QUALIFY 0, 0, 127
        QUALIFY 0, 0, 5
        SKNE 0
        JMP stop
        QUALIFY 0, 0, 127       ; 4.5 ms
        QUALIFY 0, 0, 127
        QUALIFY 0, 0, 6
byte:   POP
        ORI 0x100               ; the low byte is 1 once all eight bits have gone
bit:    SETLOOP 21              ; 0.56 ms of carrier
cyc:    PIN 1, 1, 1
        QUALIFY 0, 1, 1
        PIN 1, 0, 1
        QUALIFY 0, 0, 2
        LOOP cyc
        JBIT 9, 1, done
        QUALIFY 0, 0, 66
        JBIT 0, 0, zero
        QUALIFY 0, 0, 127
        QUALIFY 0, 0, 3
zero:   SHR 1
        SKEQ 1
        JMP bit
        JIF TXDATA byte
stop:   MOVI 0x200              ; one more mark, then finish
        JMP bit
done:   PUSH
        JMP main
