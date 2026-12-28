; USB device, low or full speed: control endpoint 0 and one more endpoint to the host.
; Needs the extended core with the line engine set by line_config.usb_low_speed, or
; usb_full_speed at 48 or 60 MHz. QUALIFY's period is one bit at low speed and about half
; a bit at full speed (2 clocks at 48 MHz, 3 at 60). Pin 0 is D+, pin 1 is D-. For full speed the host
; changes the pin the two QUALIFYs watch: see for_full_speed in tools/host/usb_firmware.py.
;
; The chip answers within the USB deadline; the host supplies meaning:
;   to host:   token PID, data PID, data, CRC16
;   from host: length, sync byte 0x80, data PID, data
;              or a length of 0 alone, which answers STALL once: request not supported
; MATCH0 holds the token bytes of the endpoint the queued reply belongs to, MATCH1
; those of the other endpoint, which can only answer NAK to a read.
; The host clears its unsent reply when a SETUP arrives, before reading it.
; Retries need no special case: an unacknowledged reply is rewound and resent.
;
; The first half receives, and the second answers reads. While the second half is not
; loaded, every read gets NAK, so the PC tries again and the program can be replaced live.
drop:   DROPRX                  ; damaged: stay silent, the sender retries
main:   SAFE
        LNEXT                   ; wait for quiet, clear the accumulator
        LGET                    ; packet ID, which ends up in bits 16 to 23
token:  LGET
        LGET
        JIF MATCH0 ours         ; a match includes the token's CRC
        JNOT MATCH1 main
ours:   JBIT 17, 1, main        ; a data packet for someone else can look like a match
        JBIT 19, 0, out
        JBIT 18, 1, take        ; a SETUP is always taken if it fits
        JMP in
out:    JBIT 18, 1, main        ; a full-speed frame number can look like a match too
        JNOT RXEMPTY busy       ; other data waits until the host has read the last
take:   SHR 16
        PUSHT
        LNEXT
data:   LGET
        JIF END check
        PUSHT
        JMP data
check:  JNOT GOOD drop
        MOVI 0xd2               ; ACK
        KEEPRX
answer: QUALIFY 1 1 3           ; let the line settle to idle after the packet
        LPUT 0x80               ; sync
        LPUTA
        LEND
        JMP main
busy:   LNEXT
skip:   LGET
        JNOT END skip
        JMP nak
in:     FJMP reply              ; carries on below if the second half is not there
nak:    MOVI 0x5a
        JMP answer

SECOND
reply:  JNOT MATCH0 later
        JNOT RXEMPTY later      ; an unread SETUP may cancel the waiting reply
        JNOT PACKET later
        QUALIFY 1 1 3
        POPT                    ; length
        SKNE 0
        JMP stall
        SETLOOPA
next:   POPT
        LPUTA
        LOOP next
        LENDCRC
        LNEXT
        LGET
        SKNE 0xd2
        KEEPTX                  ; acknowledged
        REWIND                  ; otherwise send it again next time
        FJMP token              ; and what came instead may be a new token
stall:  KEEPTX
        MOVI 0x1e
        FJMP answer
later:  MOVI 0x5a               ; NAK
        FJMP answer
