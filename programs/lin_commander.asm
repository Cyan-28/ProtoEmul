; LIN 2.x commander (master), 1 to 20 kbit/s. Pin 0 = the bus side of an open-drain
; transceiver. The settings are those of lin_responder.asm; tools/host/lin.py makes the commands.
; A command is: the number of bytes after this one; the number of bytes to send; those bytes,
; which are 0x55, the PID and, if the commander answers its own header, data and checksum;
; then the number of bytes to receive, checksum included, or 0.
; The host gets 0x01 and the bytes received, or 0x00 if the bus was held by another node or
; the response was cut short, or if it had not read the last reply. The host checks the checksum, and keeps the schedule.
; SAFE stands only between frames, while no whole command is waiting.
        PIN 15, 0, 0
top:    SAFE
idle:   JNOT PACKET, idle
        POP
        POP
        SETLOOPA
        PIN 1, 0, 1
        RXFER 14                ; break: 13.5 bits, at least 13 are needed
        WAIT
        PIN 1, 0, 0
        RXFER 2                 ; delimiter: 1.5 bits, at least 1
        WAIT
byte:   POP
        SHL 1                   ; start bit
        ORI 0x600               ; stop bit, and a mark to count by
bit:    ODBIT 0, 0
        RXFER 1
        WAIT
        JBIT 0, 0, held
        JPIN 0, 0, clash        ; let go, but another node holds it low
held:   RXFER 1
        WAIT
        SHR 1
        JBIT 8, 1, bit
        SKEQ 1                  ; only the mark is left
        JMP bit
        LOOP byte
        POP
        SKNE 0
        JMP done
        SETLOOPA
        FJMP take
        JMP bad                 ; the second half is being replaced
done:   MOVI 1
        TRYPUSH
        JMP top
clash:  LOOP skip               ; throw away the rest of the command
        POP
bad:    MOVI 0
        TRYPUSH
        QUALIFY 0, 1, 40        ; let whatever is on the bus finish
        JMP top
skip:   POP
        JMP clash

SECOND
take:   JNOT RXEMPTY, lost      ; KEEPRX keeps part of a group that did not fit
        MOVI 1
keep:   PUSHT                   ; the 1, then each byte but the last
        RXFER 63
        WAITPINT 0, 0
        JPIN 0, 1, lost
        STOP
        RXFER 10                ; start, 8 data and stop, each in its middle
        READRX
        SHR 7
        JBIT 8, 0, lost
        LOOP keep
        PUSHT
        KEEPRX
        RXFER 1                 ; to the end of the stop bit
        WAIT
        FJMP top
lost:   DROPRX
        FJMP bad
