; LIN 2.x responder (slave), 1 to 20 kbit/s. Pin 0 = the bus side of an open-drain
; transceiver: pulled low for dominant, let go for recessive.
; Period = one bit. First delay = half a bit less 5 clocks. tools/host/lin.py works
; both out, sets the two match words and turns records into frames.
; MATCH0 = 0x100 + the protected identifier (PID) this node answers.
; MATCH1 = 0x100 + the PID it receives, with TAKE bytes: 1 to 8 of data and the checksum.
; The 0x100 is the stop bit. A PID with wrong parity matches neither, so it is ignored.
; The host queues an answer as its length, then the data and the checksum. With no whole
; answer queued the node stays silent.
; The host gets: 0x01, an answer was sent; 0x00, an answer collided or a frame was cut
; short or lost; otherwise the PID and all TAKE bytes of a frame. The host checks the checksum.
; A frame is received only if the host has read everything before it; if not it is a 0x00.
; An answer that collided stays queued for the next header.
; SAFE stands only while the bus is quiet: after a frame of ours, or 40 quiet bits.
        PIN 15, 0, 0
        JMP quiet
top:    SAFE
        WAITPIN 0, 0
low:    STOP
        RXFER 11                ; low for 10.5 bits is a break: a byte has at most 9
edge:   WAITPINT 0, 1
        JPIN 0, 0, break
quiet:  STOP
        RXFER 40                ; longer than any gap a legal frame may contain
        WAITPINT 0, 0
        JPIN 0, 0, low
        JMP top
fail:   RXFER 2                 ; a byte without a stop bit may be the start of a break:
        JMP edge                ; 9.5 bits have passed, so 1.5 more decide
break:  WAITPIN 0, 1
        RXFER 63
        WAITPINT 0, 0
        JPIN 0, 1, top
        STOP
        RXFER 10                ; start, 8 data and stop, each in its middle
        READRX
        SHR 7
        SKEQ 0x55
        JMP fail
        RXFER 63
        WAITPINT 0, 0
        JPIN 0, 1, top
        STOP
        RXFER 10
        READRX
        SHR 7                   ; stop bit at 8, PID below it
        JIF MATCH0, mine
        JNOT MATCH1, fail
        FJMP take
        JMP fail                ; the second half is being replaced
mine:   JNOT PACKET, fail
        FJMP give
        JMP fail

SECOND
take:   JNOT RXEMPTY, lost      ; KEEPRX keeps part of a group that did not fit
        SETLOOP TAKE
keep:   PUSHT                   ; the PID, then each byte but the last
        RXFER 63
        WAITPINT 0, 0
        JPIN 0, 1, lost
        STOP
        RXFER 10
        READRX
        SHR 7
        JBIT 8, 0, lost
        LOOP keep
        PUSHT
        KEEPRX
        RXFER 1                 ; to the end of the stop bit
        WAIT
        FJMP top
give:   POPT
        SETLOOPA
        RXFER 2                 ; a response space of one bit
        WAIT
byte:   POPT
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
        KEEPTX
        MOVI 1
        TRYPUSH
        FJMP top
clash:  REWIND
lost:   DROPRX
        MOVI 0
        TRYPUSH
        FJMP fail
