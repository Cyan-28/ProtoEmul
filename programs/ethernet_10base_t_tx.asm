; 10BASE-T transmitter: link pulses, and one minimum-size broadcast frame per
; host message. Needs the extended core at 40 MHz or more with the line engine set
; by line_config.ethernet_10base_t. Pins 0 and 1 are the transmit pair.
; The period must make 63 periods last 8 to 24 ms (10159 clocks at 40 MHz).
;
; Host message: a length byte, then up to 15 bytes, with the queue empty first.
; The length byte leads the 46-byte payload and zeros fill the rest.
main:   SAFE
        RXFER 63                ; used only as a timer
        WAIT
        PIN 3 1 3               ; link pulse, 100 ns
        NOP
        NOP
        NOP
        PIN 3 0 0
        JNOT PACKET main
        SETLOOP 255             ; keep clear of the link pulse
gap:    LOOP gap
        SETLOOP 7
pre:    LPUT 0x55
        LOOP pre
        LPUT 0xd5
        SETLOOP 6
dest:   LPUT 0xff               ; broadcast
        LOOP dest
        LPUT 0x02               ; locally administered source address
        LPUT 0x00
        LPUT 0x00
        LPUT 0x00
        LPUT 0x00
        LPUT 0x01
        LPUT 0x88               ; EtherType 88b5, reserved for experiments
        LPUT 0xb5
        SETLOOP 46
body:   JNOT TXDATA fill
        POP
        LPUTA
        JMP more
fill:   LPUT 0x00
more:   LOOP body
        LENDCRC
        JMP main
