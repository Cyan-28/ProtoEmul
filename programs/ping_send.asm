; The sending half of ping_receive.asm, for channel 1 at 60 MHz. The channel link fills its send queue.
; Needs the line engine set by line_config.ethernet_10base_t(60_000_000). Pins 0 and 1 are the transmit pair.
; MAC0 to MAC5 and IP0 to IP3 are our addresses, filled in by the loader.
; The period is 1 us, 60 clocks.
idle:   MOVI 3900               ; looks between two link pulses, about 16 ms
look:   SAFE
        RXFER 4                 ; used only as a timer
        WAIT
        JIF TXDATA, go          ; an answer
on:     ADDI -1
        JBIT 31, 0, look
        PIN 3, 1, 3             ; link pulse, 100 ns
        NOP
        NOP
        NOP
        NOP
        NOP
        PIN 3, 0, 0
        JMP idle
go:     RXFER 10                ; the gap between frames
        WAIT
        SETLOOP 7               ; bytes of preamble
        FJMP send
        JMP on                  ; the other half is being replaced

SECOND
; The loop counter holds what is left of the group, so each byte taken counts it down once.
send:
pre:    LPUT 0x55
        LOOP pre
        LPUT 0xd5
        POP                     ; the length of the group, which the queue put in front
        POPS
        SETLOOPW
        LOOP a                  ; without the four bytes of the old CRC
a:      LOOP b
b:      LOOP c
c:      LOOP d
d:      CALL four               ; to the asker
        CALL two
        CALL mac                ; from us
        CALL two                ; the type
        SKNE 0x06
        JMP arp
        CALL four               ; an IP header up to its addresses
        CALL four
        CALL four
tail:   LPUT IP0                ; the sender's address is ours
        LPUT IP1
        LPUT IP2
        LPUT IP3
data:   POP
        LPUTA
        LOOP data
        SETLOOP 4               ; drop the old CRC
old:    POP
        LOOP old
        LENDCRC
        LNEXT                   ; wait until it has gone
        FJMP idle
arp:    CALL four
        CALL four
        CALL mac
        JMP tail

four:   POP
        LPUTA
        LOOP e
e:      POP
        LPUTA
        LOOP two
two:    POP
        LPUTA
        LOOP f
f:      POP
        LPUTA
        LOOP g
g:      RET
mac:    LPUT MAC0
        LPUT MAC1
        LPUT MAC2
        LPUT MAC3
        LPUT MAC4
        LPUT MAC5
        RET
