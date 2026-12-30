; A CAN 2.0A and 2.0B node: receives, acknowledges and sends frames with 11 and 29-bit identifiers, with arbitration.
; Pins 0 = TXD, 1 = RXD of a transceiver. Settings: line_config.can(), with counted groups and the line engine off;
; width 8, most significant bit first, and F = first delay, P = period from line_config.can_timing().
; A received bit is F + 5P and a few clocks, sampled F + 3P after an edge. A sent bit is 3F + 4P and a few.
;
; To the host, one group for each frame that was right and has been acknowledged: the bits from the start bit on
;   without the stuffed ones, 3 in the first byte and then 8 in each, up to the high 8 of the CRC. A frame with a
;   29-bit identifier has 4 in its fourth byte. One more byte at the end means that this node sent the frame.
; From the host: a count of the bytes that follow, then line bits, first some 1s to skip and last the ACK slot.
; A frame is sent again until it is acknowledged. Meanwhile the node receives its own bits too, so when another
;   node wins arbitration it only stops sending. tools/host/can_node.py does the host's part.
; It never sends an error frame: it acts like a node that is "error passive". Six dominant bits end a frame at once.
bad:    PIN 3, 1, 1
idle:   SAFE
        QUALIFY 1, 1, 59        ; over ten recessive bits, and less than the eleven before a frame
next:   SAFE
        DROPRX
        CHECKNEW
        MOVI 0x20               ; the 1 reaches bit 8 after three bits, so that the header ends a byte
        SETLOOP 19
        JPIN 1, 0, edge
        JNOT PACKET next
        FJMP send
edge:   RXFER 4                 ; from an edge to the sample point
        SWAP                    ; the other register counts equal bits: dominant ones from bit 0, and recessive from bit 8
        MOVI 0x602
        SWAP
rest:   WAIT
bit:    SAMPLESHIFT 1
        RXFER 6                 ; a whole bit, unless there is an edge first
        CALL take
        JBIT 11, 1, check
        SWAP
        JPIN 1, 0, low
        ADDI 0xff
low:    ADDI 1
        JBIT 3, 1, bad          ; the sixth dominant one: another node has seen an error
        JBIT 12, 1, next        ; the tenth recessive one: the bus is idle, whatever this frame was
        SWAP
        JPIN 1, 0, rest
        WAITPINT 1, 0
        JPIN 1, 1, bit
        STOP                    ; an edge from recessive to dominant: start the bit again there
        JMP edge
check:  JNOT CHECKED bad
tail:   WAIT
        SAMPLESHIFT 1
        CHECKBIT
        JNOT STUFFED ack        ; one more stuffed bit can follow the CRC
        RXFER 6
        JMP tail
ack:    JBIT 0, 0, bad          ; the delimiter must be recessive
        RXFER 3                 ; to its end, whatever other nodes do
        WAIT
        PIN 1, 0, 1
        RXFER 6
        WAIT
        PIN 1, 1, 1
        RXFER 36                ; until the frame is nearly over
        WAIT
        JPIN 1, 0, bad          ; another node did not like it, and its sender will repeat it
        KEEPRX
        QUALIFY 1, 1, 22
        JMP next

; One bit, just sampled into A. Bit 11 is 1 after the last bit of the CRC, and moves up with each later bit.
take:   CHECKBIT
        JIF STUFFED done
        JBIT 8, 0, count
        PUSHT
        LOOP fresh
        FJMP header             ; the header is complete: how long is the frame?
fresh:  MOVI 1
done:   RET
count:  LOOP done
        JBIT 7, 0, done
        MOVI 0x800
        RET

SECOND
; The same for the sending loop, as RET cannot cross to here.
take2:  CHECKBIT
        JIF STUFFED done2
        JBIT 8, 0, count2
        PUSHT
        LOOP fresh2
header: JBIT 5, 1, long         ; a 29-bit identifier
        JBIT 6, 0, data
        MOVI 0                  ; a remote frame has a length but no data
data:   SHL 28
        SHR 25                  ; eight bits for each byte
        JBIT 6, 0, short
        MOVI 64                 ; lengths over 8 mean 8
short:  ADDI 15
        SETLOOPA                ; all the bits to the end of the CRC, which is never the end of a byte
        JMP fresh2
long:   SETLOOP 20              ; 20 more bits, and then the same places say the same things
        MOVI 0x10
        RET
fresh2: MOVI 1
done2:  RET
count2: LOOP done2
        JBIT 7, 0, done2
        MOVI 0x800
        RET

send:   SWAP                    ; from here on A holds what is sent, and the other register what is received
        POPT                    ; the count
        POPT
        ORI 0x100
        JMP first
skip:   SHL 1
first:  JBIT 7, 1, skip         ; the start bit is the first 0
        JPIN 1, 0, beaten       ; a last look: another node has just started
out:    XFER 1
        RXFER 3                 ; sampled earlier than when receiving, as another sender may be a little ahead
        WAIT
        SHL 1
        NOP
        RXFER 3                 ; the next bit cannot start before this ends, so every bit is as long
        JBIT 8, 0, same
        JPIN 1, 0, lost         ; sent recessive, saw dominant
same:   SWAP
        SAMPLESHIFT 1
        CALL take2
        JBIT 13, 1, again       ; nobody acknowledged
        SWAP
        JBIT 16, 0, out
        POPT
        ORI 0x100
        JMP out
lost:   STOP                    ; the timer for the next bit
        MOVI 0x602
        SWAP
        JBIT 12, 1, sent        ; that was the ACK slot
        REWIND
        FJMP bit                ; the other node's frame, with everything received so far
sent:   KEEPTX
        PUSH
        FJMP idle
again:  REWIND
        FJMP bad
beaten: REWIND
        FJMP next
