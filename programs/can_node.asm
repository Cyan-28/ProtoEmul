; A CAN 2.0A node: receives and acknowledges frames, and sends them, with arbitration.
; Pins 0 = TXD, 1 = RXD of a transceiver. Settings: line_config.can(), with counted groups and the
; line engine off; width 8, most significant bit first, and F = first delay, P = period:
; a received bit is F + 5P and a few clocks, sampled F + 3P after an edge; a sent bit is 2F + 3P + 13.
;
; To the host, one group for each frame that was right and has been acknowledged: the bits from the
;   start bit on without the stuffed ones, 3 in the first byte and then 8 in each, up to the high 8 of the CRC.
; From the host: as for can_tx.asm, line bits with a count in front, one frame at a time. The outcome is a group too:
;   the count, which is over 3 as the first byte of a frame never is, each whole byte as seen on the bus, and the
;   3 bytes of can_tx.asm. tools/host/can_node.py does both.
; A node that loses arbitration does not receive the frame that won, or acknowledge it. The others do.
; Frames with 29-bit identifiers are ignored: neither passed on nor acknowledged.
; It does not notice other nodes' error frames, and so misses the frame after one. See docs/review-findings-5.md.
        PIN 3, 1, 1
idle:   SAFE
        QUALIFY 1, 1, 73        ; over ten recessive bits, and less than the eleven before a frame
next:   SAFE
        JIF PACKET go
        JPIN 1, 1, next
        CHECKNEW
        MOVI 0x20               ; the 1 reaches bit 8 after three bits, so that the length ends a byte
        SETLOOP 19
edge:   RXFER 4                 ; from an edge to the sample point
        WAIT
bit:    SAMPLESHIFT 1
        CHECKBIT
        RXFER 6                 ; a whole bit, unless there is an edge first
        JIF STUFFED wait
        JBIT 8, 0, count
        PUSHT
        JBIT 31, 1, fresh
        LOOP fresh
        FJMP header             ; the header is complete: how long is the frame?
bad:    DROPRX
        JMP idle
go:     FJMP send
fresh:  MOVI 1
wait:   JPIN 1, 0, rest
        WAITPINT 1, 0
        JPIN 1, 1, bit
        STOP                    ; an edge from recessive to dominant: start the bit again there
        JMP edge
rest:   WAIT
        JMP bit
count:  JBIT 31, 1, wait
        LOOP wait
        JNOT CHECKED bad        ; that was the last bit of the CRC
tail:   WAIT
        SAMPLESHIFT 1
        CHECKBIT
        JNOT STUFFED ack        ; one more stuffed bit can follow the CRC
        RXFER 6
        JMP tail
ack:    RXFER 2                 ; to the end of the delimiter, whatever other nodes do
        WAIT
        PIN 1, 0, 1
        RXFER 6
        WAIT
        PIN 1, 1, 1
        KEEPRX
        JMP idle

SECOND
header: JBIT 5, 1, other        ; a 29-bit identifier
        JBIT 6, 0, data
        MOVI 0                  ; a remote frame has a length but no data
data:   SHL 28
        SHR 25                  ; eight bits for each byte
        JBIT 6, 0, short
        MOVI 64                 ; lengths over 8 mean 8
short:  ORI 7
        SETLOOPA                ; all the bits to the end of the CRC but eight:
        MOVI 0x1ff
        SHL 23                  ; while bit 31 is 1 none is counted
        ORI 1
        FJMP wait
pad:    NOP                     ; every path from sample to next bit takes 9 clocks
        NOP
        NOP
        NOP
        JMP out
send:   POP                     ; the count
        PUSHT
byte:   POP
        ORI 0x100
        SETLOOP 8
out:    XFER 1
        WAIT
        RXFER 4
        WAIT
        SAMPLESHIFT 1           ; the sent bit moves up to bit 8 and the seen bit comes in
        JBIT 8, 0, low
        JBIT 0, 0, stop         ; sent recessive, saw dominant
        LOOP pad
        JMP more
low:    JBIT 0, 1, stop         ; sent dominant, saw recessive: a broken bus
        LOOP pad
        JMP more
more:   PUSHT
        JIF TXDATA byte
        MOVI 0
stop:   PIN 1, 1, 1
        PUSHT
        SHR 8
        PUSHT
        SHR 8
        PUSH                    ; shows the host all of it
clear:  JNOT TXDATA other
        POP                     ; what was not sent
        JMP clear
other:  FJMP bad
