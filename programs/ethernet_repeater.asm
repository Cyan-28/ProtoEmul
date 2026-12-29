; Half of a 10BASE-T repeater at 60 MHz: both channels run this program, each with its own network,
; and the channel link carries what one receives to the other. No host software takes part.
; Needs the line engine set by line_config.ethernet_10base_t(60_000_000), with counted groups and the
; link on. Pins 0 and 1 are the transmit pair, 2 and 3 the receive pair.
; The period is 1 us, 60 clocks. It makes the link pulses 16 ms apart, and the longest wait before sending 63 us.
;
; A frame is passed on whole, with its own CRC, once all of it has arrived and that CRC was right.
; A port cannot hear while it sends. What arrives meanwhile is lost, as in a collision.
;
; The first half keeps the link alive and receives; the second sends.
idle:   SETLOOP 255             ; as many waits as there are between link pulses
listen: STOP
        SAFE
        RXFER 63                ; used only as a timer
        WAITPINT 2 1            ; a signal, or time to look around
        JPIN 2 1 heard
        JIF TXDATA go           ; something to send
on:     LOOP listen             ; a spike too short to follow up only costs one pass
        PIN 3 1 3               ; link pulse, 100 ns
        NOP
        NOP
        NOP
        NOP
        NOP
        PIN 3 0 0
        JMP idle
heard:  LNEXT
body:   LGET
        JIF END whole
        PUSHT
        JMP body
whole:  JIF GOOD keep
        DROPRX
keep:   KEEPRX                  ; the queue puts the length in front
        WAITPIN 2 0             ; the end marker is high
        JNOT TXDATA idle
go:     FJMP send
        JMP on                  ; the other half is being replaced

SECOND
send:   SETLOOP 255
gap:    NOP
        NOP                     ; 12.8 us between frames
        LOOP gap
        SETLOOP 7
pre:    LPUT 0x55
        LOOP pre
        LPUT 0xd5
        POP                     ; the length
        POPS
        SETLOOPW
data:   POP
        LPUTA
        LOOP data
        LEND                    ; the CRC was part of the data
        LNEXT                   ; wait until it has gone
        FJMP idle
