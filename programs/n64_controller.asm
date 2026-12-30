; Nintendo 64 controller side: answer identify (0x00, 0xff) and poll (0x01). Pin 0 = data, open drain.
; Settings at 60 MHz: delay = period = 58 (just under 1 us), width 8, most significant bit first.
; The host queues the button state as whole 4-byte writes: buttons high, buttons low, stick X, stick Y.
; A poll is answered with the newest state queued, which stays queued for later polls, and the host
; then receives one byte. Until the first state arrives a poll gets no answer, as from an empty port.
; Identify says: standard controller, nothing in the pak slot. Anything else is ignored.
        PIN 15, 0, 0
idle:   SAFE
        QUALIFY 0, 1, 8         ; a quiet wire, so the rest of a strange message is skipped
        WAITPIN 0, 0
        MOVI 1                  ; marker: reaches bit 8 after eight bits
bit:    RXFER 2                 ; sample 2 us after the fall
        WAIT
        SAMPLESHIFT 0
        RXFER 63
        WAITPINT 0, 1
        STOP
        RXFER 63                ; the next bit, after the eighth the stop bit
        WAITPINT 0, 0
        STOP
        JPIN 0, 1, idle         ; cut short
        JBIT 8, 0, bit
        RXFER 63
        WAITPINT 0, 1
        STOP
        JPIN 0, 0, idle         ; held low
        RXFER 1                 ; answer a little over 1 us after the stop bit
        WAIT
        SKNE 1
        FJMP poll               ; does nothing until the second half is loaded
        SKEQ 0
        SKNE 0xff
        JMP ident
        JMP idle
ident:  MOVI 0x500
        SHL 8
        ORI 2                   ; 05 00 02
        SETLOOP 24
id:     PIN 1, 0, 1
        QUALIFY 0, 0, 1
        ODBIT 0, 23
        RXFER 2
        WAIT
        PIN 1, 0, 0
        RXFER 1
        WAIT
        SHL 1
        LOOP id
        PIN 1, 0, 1             ; controller stop bit: 2 us low
        QUALIFY 0, 0, 2
        PIN 1, 0, 0
        JMP idle
SECOND
poll:   JNOT TXDATA, none
look:   POPT
        POPT
        POPT
        POPT
        JNOT TXDATA, newest
        KEEPTX                  ; a newer state is waiting: drop this one
        JMP look
newest: REWIND
        SETLOOP 4
byte:   POPT
        ORI 0x100               ; marker: reaches bit 16 when the byte is out
out:    PIN 1, 0, 1
        QUALIFY 0, 0, 1
        ODBIT 0, 7
        RXFER 2
        WAIT
        PIN 1, 0, 0
        RXFER 1
        WAIT
        SHL 1
        JBIT 16, 0, out
        LOOP byte
        REWIND                  ; keep the state for the next poll
        PIN 1, 0, 1
        QUALIFY 0, 0, 2
        PIN 1, 0, 0
        MOVI 1
        TRYPUSH                 ; tell the host that it was polled
none:   FJMP idle
