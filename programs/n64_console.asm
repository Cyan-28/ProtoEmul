; Nintendo 64 console side: send one command to a controller, return its reply. Pin 0 = data, open drain.
; Settings at 60 MHz: delay = period = 58 (just under 1 us), width 8, most significant bit first.
; Host queues two bytes, the reply length and the command: 3, 0x00 or 0xff (identify); 4, 0x01 (poll).
; It reads back the reply length in bytes, then a status: 0x3f or 0x7f is good, anything else means
; no controller, a short or broken reply, more data than asked for, or a wire held low.
        PIN 15, 0, 0
next:   SAFE
        POP
        SETLOOPA                ; bytes in the reply
        POP
        ORI 0x100               ; marker: reaches bit 16 when the command is out
send:   PIN 1, 0, 1             ; every bit starts with 1 us low
        QUALIFY 0, 0, 1
        ODBIT 0, 7              ; 2 us: stay low for a 0, let go for a 1
        RXFER 2
        WAIT
        PIN 1, 0, 0             ; high for the last 1 us
        RXFER 1
        WAIT
        SHL 1
        JBIT 16, 0, send
        PIN 1, 0, 1             ; console stop bit: 1 us low
        QUALIFY 0, 0, 1
        PIN 1, 0, 0
        RXFER 63                ; let the wire rise
        WAITPINT 0, 1
        STOP
byte:   MOVI 1                  ; marker: reaches bit 8 after eight bits
bit:    RXFER 63                ; the controller has 61 us to pull low
        WAITPINT 0, 0
        STOP
        JPIN 0, 1, fail
        RXFER 2                 ; sample 2 us after the fall
        WAIT
        SAMPLESHIFT 0
        RXFER 63
        WAITPINT 0, 1
        STOP
        JPIN 0, 0, fail
        JBIT 8, 0, bit
        PUSH
        LOOP byte
        RXFER 63                ; the controller's stop bit
        WAITPINT 0, 0
        STOP
        RXFER 8                 ; one look each us: low first, then high and quiet
        READRX
report: PUSH                    ; the looks are the status
        JMP next
fail:   PUSH                    ; make up the length, so that the status is where the host expects
        LOOP fail
        MOVI 0
        JMP report
