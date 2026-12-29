; DMX512-A sender: the host queues a start code and up to 512 slots; the chip adds the break and the framing.
; Settings: delay = period = one bit (4 us: 240 clocks at 60 MHz), width 16, LSB first.
; A frame ends when the queue has been empty for 63 bits (252 us).
; The host must leave 1.2 ms from one break to the next: at least 24 slots, or a pause.
    PIN 1, 1, 1
frame:
    SAFE                    ; between frames the program may be replaced
idle:
    JNOT TXDATA, idle
    PIN 1, 0, 1             ; break: 30 bits, 120 us
    RXFER 30                ; used as a timer, it leaves the pins alone
    WAIT
    PIN 1, 1, 1             ; mark after break: 4 bits, and the first delay of XFER adds a fifth: 20 us
    RXFER 4
    WAIT
slot:
    POP
    SHL 1                   ; bit 0 = 0 is the start bit
    ORI 0x600               ; bits 9 and 10 are the two stop bits
    XFER 11
    WAIT
    JIF TXDATA, slot
    RXFER 63                ; a late host only stretches the mark between slots
    WAIT
    JIF TXDATA, slot
    JMP frame
