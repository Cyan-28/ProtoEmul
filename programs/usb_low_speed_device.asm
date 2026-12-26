; Low-speed USB device, one endpoint. Needs the extended core with the line
; engine set by line_config.usb_low_speed and QUALIFY's period set to one bit.
; Pin 0 is D+, pin 1 is D-. MATCH0 holds the token bytes for our address.
;
; The chip answers within the USB deadline; the host supplies meaning:
;   to host:   token PID, data PID, data, CRC16
;   from host: length, data PID, data
; The host clears its unsent reply when a SETUP arrives, before reading it.
; Retries need no special case: an unacknowledged reply is rewound and resent.
drop:   DROPRX                  ; damaged: stay silent, the sender retries
main:   SAFE
        LNEXT                   ; wait for quiet, clear the accumulator
        LGET                    ; packet ID
token:  LGET
        LGET
        JNOT MATCH0 main        ; not for us; the match includes the token's CRC
        SHR 16
        SKNE 0x69
        JMP in
; SETUP or OUT: the data packet follows.
        SKEQ 0x2d               ; a SETUP is always taken if it fits
        JNOT RXEMPTY busy       ; other data waits until the host has read the last
        PUSHT
        LNEXT
data:   LGET
        JIF END check
        PUSHT
        JMP data
check:  JNOT GOOD drop
        QUALIFY 1 1 3           ; let the line settle to idle after the packet
        KEEPRX
        LPUT 0x80
        LPUT 0xd2               ; ACK
        JMP close
busy:   LNEXT
skip:   LGET
        JNOT END skip
in:     QUALIFY 1 1 3
        LPUT 0x80               ; every reply starts with the sync byte
        JNOT RXEMPTY nak        ; an unread SETUP may cancel the waiting reply
        JIF PACKET reply
nak:    LPUT 0x5a               ; NAK
close:  LEND
        JMP main
reply:  POPT                    ; length
        SETLOOPA
next:   POPT
        LPUTA
        LOOP next
        LENDCRC
        LNEXT
        LGET
        SKEQ 0xd2
        JMP lost
        KEEPTX
        JMP main
lost:   REWIND                  ; that was not an ACK, so treat it as a new token
        JMP token
