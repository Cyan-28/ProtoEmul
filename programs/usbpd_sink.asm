; USB Power Delivery sink on the CC wire: 300 kbit/s biphase mark code (BMC).
; Pin 0 = CC driver (driven only while sending). Pin 1 = a comparator on CC (about 0.55 V).
; Settings (tools/host/usbpd.py): 60 MHz, period 50 (a quarter bit), first delay 47,
; width 32, MSB first.
;
; RECEIVE. The chip does not decode. 3/4 into each bit it takes one sample, then waits
; for the edge that starts the next bit. A bit is 1 if its sample equals the one before.
; The host gets the samples, 8 to a byte, first at the top. No edge for 1.5 bits ends a
; message; the last byte is padded with zeros. The host finds SOP and EOP itself.
;
; SEND. The host queues: the number of bytes that follow, the number of bits, then the
; 4b5b bits 7 to a byte from bit 7 down, with a 1 below them in bit 0. The chip sends the
; 64-bit preamble, encodes the bits, adds the closing edge and lets go. The preamble
; (213 us) starts with the first byte: the rest must arrive before it ends, or the chip lets
; go and waits, not listening, until it has all of it or the host clears the queue.
        PIN 15, 0, 0
idle:   SAFE                    ; quiet bus: a replacement may start here
        JPIN 1, 0, low
high:   JPIN 1, 0, start        ; CC rests high (1.5 A or 3 A source)
        JNOT TXDATA, high
        JMP send
low:    JPIN 1, 1, start        ; CC rests low (default source)
        JNOT TXDATA, low
send:   FJMP tx
        JMP idle                ; the second half is being replaced
start:  MOVI 1                  ; marker: 8 samples are in when it reaches bit 8
bit:    RXFER 3                 ; an edge has just passed: 147 clocks, to 3/4 of the bit
        WAIT
        SAMPLESHIFT 1
        JBIT 8, 0, next
        PUSH
        MOVI 1
next:   RXFER 3                 ; the next edge is due within 3/4 of a bit
        JPIN 1, 1, fall
        WAITPINT 1, 1
        JPIN 1, 1, edge
        JMP over
fall:   WAITPINT 1, 0
        JPIN 1, 0, edge
over:   SHL 1
        JBIT 8, 0, over
        PUSH
done:   RXFER 30                ; 25 us: tInterFrameGap, also after our own message
        WAIT
        JMP idle
edge:   STOP
        JMP bit
stall:  SAFE                    ; part of a message is queued: do not start it again and again
        JIF PACKET, idle        ; the rest has come
        JIF TXDATA, stall
        JMP idle                ; the host has cleared it

SECOND
tx:     MOVI 0xcf3              ; 8 bits of preamble, as 32 quarter bits
        SHL 16
        ORI 0xcf3
        SETLOOP 8
pre:    XFER 32
        WAIT
        LOOP pre                ; 64 bits; the line is left high
        JNOT PACKET, abort      ; the host was too slow: send nothing
        POP                     ; byte count, used only by PACKET
        POP
        SETLOOPA                ; bits to send
        POP
        RXFER 1                 ; the rest of the last quarter bit
        WAIT
; Each bit: an edge, half a bit, another edge if it is a 1, half a bit.
hb:     PIN 1, 0, 1             ; the line was high
        RXFER 2
        SKNE 0x80               ; only the marker left
        POP
        SHL 1
        WAIT
        JBIT 8, 0, tail_l       ; a 0 stays low
        PIN 1, 1, 1
tail_h: RXFER 2
        WAIT
        LOOP hb
end_h:  PIN 1, 0, 1             ; closing edge, or the fall after it
        RXFER 2                 ; hold low 1.6 us
        WAIT
        PIN 1, 0, 0
        FJMP done
abort:  PIN 1, 0, 0             ; FJMP always crosses back: the first half cannot be loaded meanwhile
        FJMP stall
lb:     PIN 1, 1, 1             ; the line was low
        RXFER 2
        SKNE 0x80
        POP
        SHL 1
        WAIT
        JBIT 8, 0, tail_h
        PIN 1, 0, 1
tail_l: RXFER 2
        WAIT
        LOOP lb
        PIN 1, 1, 1             ; closing edge, upwards: hold a bit, then fall
        RXFER 4
        WAIT
        JMP end_h
