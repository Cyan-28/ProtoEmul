; A computer on the network that answers ARP and ping with no host software: this is the receiving half,
; for channel 0 at 60 MHz. ping_send.asm on channel 1 sends the answers. tools/host/ping_alone.py loads both.
; Needs the line engine set by line_config.ethernet_10base_t(60_000_000), counted groups and the link on.
; Pins 2 and 3 are the receive pair. MATCH0 = last two bytes of our MAC address, MATCH1 = of our IP address.
; IP0 and IP1 are the first two bytes of the IP address, filled in by the loader.
;
; A request becomes, in order: the asker's MAC address, the frame's type, and the reply's own content
; without our addresses, down to the old CRC. Nothing is shown to the sender until the CRC was right.
idle:   SAFE
        WAITPIN 2, 1            ; a frame, or a link pulse
        LNEXT
        SETLOOP 6
dest:   LGET
        LOOP dest
        JIF MATCH0, asker
        SKEQ 0xff               ; to everyone
        JMP drop
asker:  SETLOOP 7               ; its address, and the first byte of the type
        CALL copy
        SKEQ 0x08
        JMP drop
        LGET
        PUSHT
        SKNE 0x06
        JMP arp
        SKEQ 0x00
        JMP drop
        FJMP ip                 ; without the second half there is no answer to a ping
drop:   DROPRX
skip:   LGET
        JNOT END, skip
quiet:  WAITPIN 2, 0            ; the end marker is high
        JMP idle

arp:    SETLOOP 7
        CALL copy
        LGET
        SKEQ 1                  ; a request
        JMP drop
        MOVI 2                  ; becomes a reply
        PUSHT
        SETLOOP 10              ; the asker's addresses
        CALL copy
        SETLOOP 7               ; the address it is looking for, and the first byte of ours
blank:  LGET
        LOOP blank
        SKEQ IP0
        JMP drop
        LGET
        SKEQ IP1
        JMP drop
        LGET
        LGET
        JNOT MATCH1, drop
rest:   LGET
        JIF END, whole
        PUSHT
        JMP rest
whole:  JNOT GOOD, drop
        KEEPRX
        JMP quiet

copy:   LGET
        PUSHT
        LOOP copy
        RET

SECOND
ip:     LGET
        SKEQ 0x45               ; IPv4 without options
        JMP other
        PUSHT
        SETLOOP 6               ; service, length, identification, and the first byte of the next field
        CALL copy2              ; no fragments: 0x0000, or 0x4000 for "do not fragment"
        SKNE 0x40
        JMP low
        SKEQ 0x00
        JMP other
low:    LGET
        PUSHT
        SKEQ 0x00
        JMP other
        LGET                    ; time to live
        PUSHT
        LGET
        SKEQ 1                  ; ICMP
        JMP other
        PUSHT
        SETLOOP 6               ; the header's check does not change when the addresses swap
        CALL copy2
        LGET
        SKEQ IP0
        JMP other
        LGET
        SKEQ IP1
        JMP other
        LGET
        LGET
        JNOT MATCH1, other
        LGET
        SKEQ 8                  ; echo request
        JMP other
        MOVI 0                  ; becomes an echo reply
        PUSHT
        LGET
        SKEQ 0
        JMP other
        PUSHT
        LGET                    ; 0x0800 less in the message is 0x0800 more in its check
        ADDI 8
        PUSHT
        JBIT 8, 0, summed
        LGET                    ; the sum wraps round into its lowest bit
        SKNE 0xff
        JMP other               ; and once more, one ping in 8192: too late for the byte already stored
        ADDI 1
        PUSHT
summed: FJMP rest
other:  FJMP drop

copy2:  LGET
        PUSHT
        LOOP copy2
        RET
