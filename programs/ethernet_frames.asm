; 10BASE-T at 60 MHz, carrying whole Ethernet frames of any type and size to and from the host.
; One direction at a time: it cannot hear while it sends.
; Needs the line engine set by line_config.ethernet_10base_t(60_000_000), and counted groups:
; tools/host/network.py sets both. Pins 0 and 1 are the transmit pair, 2 and 3 the receive pair.
; The period must make 63 periods last 8 to 24 ms (15240 clocks).
;
; To the host: each frame as it arrived, from the destination address to the CRC, after a two-byte
; length that the queue adds. Only frames with a good CRC, sent to everyone or to an address whose
; last two bytes are MATCH0, and that fitted. MATCH1 must be ffff.
; From the host: a frame without its CRC, in pieces of 1 to 255 bytes with their length in front,
; and then a 0. The host must hide it until all of it is there, or it could run out on the wire.
;
; The first half keeps the link alive and receives; the second sends.
main:   SAFE
        RXFER 63                ; used only as a timer, up to the next link pulse
        JNOT PACKET idle
        FJMP send
idle:   SETLOOP 255
listen: WAITPINT 2 1            ; a signal, or time for a link pulse
        JPIN 2 1 heard
        LOOP listen             ; a spike too short to follow up only costs one pass
        PIN 3 1 3               ; link pulse, 100 ns
        NOP
        NOP
        NOP
        NOP
        NOP
        PIN 3 0 0
        JMP main
heard:  LNEXT
        SETLOOP 6
dest:   LGET
        PUSHT
        LOOP dest
        JIF MATCH0 body
        JIF MATCH1 body
        DROPRX                  ; for someone else
skip:   LGET
        JNOT END skip
        JMP keep
body:   LGET
        JIF END whole
        PUSHT
        JMP body
whole:  JIF GOOD keep
        DROPRX
keep:   KEEPRX                  ; shows nothing if the frame was dropped
        WAITPIN 2 0             ; the end marker is high
        JNOT PACKET idle
        FJMP send
        JMP idle

SECOND
send:   SETLOOP 255
gap:    NOP
        NOP                     ; 12.8 us between frames
        LOOP gap
        SETLOOP 7
pre:    LPUT 0x55
        LOOP pre
        LPUT 0xd5
piece:  POP
        SKNE 0
        JMP last
        SETLOOPA
data:   POP
        LPUTA
        LOOP data
        JMP piece
last:   LENDCRC
        LNEXT                   ; wait until it has gone
        FJMP idle
