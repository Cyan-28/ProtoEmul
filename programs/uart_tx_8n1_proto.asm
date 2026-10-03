; Prototype only. Tail: delay=period=bit clocks, width=16, LSB-first, count=10.
; Build the complete frame using generic integer and transfer operations.
    PIN 1, 1, 1
    SAFE
next:
    POP
    SHL 1
    ORI 0x200
    XFER 0       ; count from loaded configuration: start + 8 data + stop
    WAIT
    MOVI 1
    XFER 1       ; keep stop high for at least one whole bit before SAFE
    WAIT
    SAFE
    JMP next
