; CAN 2.0 frame sender with arbitration and ACK detection. Pins 0 = TXD, 1 = RXD of a
; transceiver. The host adds the CRC and the stuffed bits (tools/host/can_frame.py).
; Settings: width 8, most significant bit first, and with F = first delay, P = period:
; a bit is 2F + P + 13 clocks, sampled F + P + 1 clocks in. 18P is the idle time wanted.
; Host sends n = 1..15, then n or more bytes of line bits, 1 = recessive, padded with 1s.
; Sending stops at the first bit that reads back different. One rule covers
; everything: in the identifier it means arbitration was lost, in the ACK slot that the
; frame was accepted, and anywhere else an error. Three bytes come back; read as a
; number, low byte first, bits 0 up hold what was seen and the 1 at bit 8 + k says that
; bit k of the last byte taken (counting from 1) was the odd one out. Zero: no bit was.
; The host then reads how many bytes are left in the send queue, and clears it.
        PIN 3, 1, 1
next:   SAFE
        JNOT PACKET next
        POP
        QUALIFY 1, 1, 18        ; ACK delimiter, end of frame and intermission
        JMP byte
pad:    NOP                     ; every path from sample to next bit takes 9 clocks
        NOP
        NOP
        NOP
        JMP bit
more:   JNOT TXDATA done
byte:   POP
        ORI 0x100
        SETLOOP 8
bit:    XFER 1                  ; the timer places each edge
        WAIT
        RXFER 2                 ; and the sample point
        WAIT
        SAMPLESHIFT 1           ; the sent bit moves up to bit 8 and the seen bit comes in
        JBIT 8, 0, low
        JBIT 0, 0, stop         ; sent recessive, saw dominant
        LOOP pad
        JMP more
low:    JBIT 0, 1, stop         ; sent dominant, saw recessive: a broken bus
        LOOP pad
        JMP more
done:   MOVI 0
stop:   PIN 1, 1, 1
        PUSH
        SHR 8
        PUSH
        SHR 8
        PUSH
hold:   JIF TXDATA hold
        JMP next
