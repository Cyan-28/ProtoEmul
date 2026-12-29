; 10BASE-T in both directions, one at a time: link pulses, receive and transmit.
; This is ethernet_10base_t.asm with its counted delays made right for exactly 60 MHz. Change
; that file, not this one: ethernet_at_60_mhz in tools/host/line_config.py makes the change,
; and a test in tools/host compares the two.
; Needs the extended core with the line engine set by line_config.ethernet_10base_t(60_000_000).
; Pins 0 and 1 are the transmit pair, 2 and 3 the receive pair.
; The period is 1 us, 60 clocks. It makes the link pulses 16 ms apart, and the longest wait before sending 63 us.
; At 60 MHz use ethernet_10base_t_60mhz.asm, which counts its two short delays for that clock.
;
; Frames both ways use EtherType 88b5 and carry a message at the start of the payload:
; a length, then that many bytes. The host reads and writes it in that form. It can send and
; receive 1 to 255 bytes. Every frame it sends ends in 45 bytes of padding,
; enough for the shortest message. ethernet_frames.asm carries whole frames of any size instead.
; MATCH0 holds the last two bytes of this device's address, MATCH1 those of broadcast, ffff.
; A frame is shown to the host only if its CRC is right and the whole message fitted.
; Otherwise nothing is shown. It cannot hear while it sends.
;
; The first half keeps the link alive and receives; the second sends.
idle:   SETLOOP 255             ; as many waits as there are between link pulses
listen: STOP
        SAFE
        RXFER 63                ; used only as a timer
        WAITPINT 2 1            ; a signal, or time to look around
        JPIN 2 1 heard
        JIF PACKET go           ; something to send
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
        SETLOOP 6
dest:   LGET
        LOOP dest
        JIF MATCH0 mine
        JNOT MATCH1 rest
mine:   SETLOOP 8               ; source address and EtherType
head:   LGET
        LOOP head
        SKEQ 0xb5
        JMP rest
        SHR 8
        SKEQ 0x88
        JMP rest
        LGET                    ; length
        SKNE 0
        JMP rest
        PUSHT
        SETLOOPA
body:   LGET
        JIF END bad             ; the frame is shorter than its message claims
        PUSHT
        LOOP body
rest:   LGET
        JNOT END rest
        JIF GOOD keep
bad:    DROPRX
keep:   KEEPRX                  ; shows nothing if the message was dropped or never taken
        WAITPIN 2 0             ; the end marker is high
        JNOT PACKET idle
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
        SETLOOP 6
to:     LPUT 0xff               ; broadcast
        LOOP to
        LPUT 0x02               ; locally administered source address
        LPUT 0x00
        LPUT 0x00
        LPUT 0x00
        LPUT 0x00
        LPUT 0x01
        LPUT 0x88
        LPUT 0xb5
        POP                     ; length
        LPUTA
        SKNE 0
        JMP zeros
        SETLOOPA
data:   POP
        LPUTA
        LOOP data
zeros:  SETLOOP 45
pad:    LPUT 0x00
        LOOP pad
        LENDCRC
        LNEXT                   ; wait until it has gone
        FJMP idle
