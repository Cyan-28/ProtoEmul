; 10BASE-T transmitter: link pulses, and one minimum-size broadcast frame per
; host message. Needs the extended core at exactly 20, 40 or 60 MHz with the line engine
; set by line_config.ethernet_10base_t. Pins 0 and 1 are the transmit pair.
; Settings: the first delay is a clock less than 100 ns (1 at 20 MHz, 3 at 40, 5 at 60), and
; the period must make 63 periods last 8 to 24 ms (5080 at 20 MHz, 15240 at 60).
;
; Host message: a length byte, then up to 15 bytes, with the queue empty first.
; The length byte leads the 46-byte payload and zeros fill the rest.
main:   SAFE
        RXFER 63                ; used only as a timer
        WAIT
        MOVI 0
        PIN 3 1 3               ; link pulse
        XFER 1                  ; takes pin 0 low 100 ns later, which ends it
        WAIT
        PIN 3 0 0
        JNOT PACKET main
        SETLOOP 96              ; at least 9.6 us after a link pulse or a frame
gap:    RXFER 1                 ; a first delay and 3 or 4 clocks: more than 100 ns
        WAIT
        LOOP gap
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
