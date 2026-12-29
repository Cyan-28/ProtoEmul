; MDIO (IEEE 802.3 clause 22) management of an Ethernet PHY. Pins 0 = MDIO with a
; pull-up, 1 = MDC. Period = 200 ns: 4 clocks at 20 MHz, 12 at 60.
; Host sends a length, then the frame seven bits to a byte: bits 7-1 are frame bits
; and bit 0 is 1; a shorter last group is followed by a 1 and zeros.
; A read is 14 bits (2 bytes): start, 10, PHY, register. A write is 32 bits (5 bytes),
; with 10 for the turnaround and the data.
; The preamble is added here. Eighteen more clocks follow with MDIO released, and the
; reply is what they read: data low byte, data high byte, then the turnaround, whose
; bit 0 is 0 if a PHY answered. After a write they are only idle clocks.
start:  PIN 3, 0, 2
next:   SAFE
        JNOT PACKET next
        POP
        SETLOOP 32
pre:    PIN 3, 1, 3
        QUALIFY 1, 0, 1
        PIN 2, 2, 2
        QUALIFY 1, 1, 1
        LOOP pre
byte:   POP
bit:    PIN 3, 0, 3
        JBIT 7, 0, zero
        PIN 1, 1, 1
zero:   SHL 1
        QUALIFY 1, 0, 1
        PIN 2, 2, 2             ; the PHY samples here
        QUALIFY 1, 1, 1
        SKEQ 0x80               ; only the marker is left
        JMP bit
        JIF TXDATA byte
        SETLOOP 18
read:   PIN 3, 0, 2
        QUALIFY 1, 0, 1
        SAMPLESHIFT 0           ; at least 300 ns after the last rising edge
        PIN 2, 2, 2
        QUALIFY 1, 1, 1
        LOOP read
        PUSH
        SHR 8
        PUSH
        SHR 8
        PUSH
        JMP start
