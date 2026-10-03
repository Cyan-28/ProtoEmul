; Prototype only. Tail: delay=period=bit clocks, width=16, LSB-first, count=11.
    PIN 1, 1, 1
    SAFE
next:
    POP
    SHL 1
    ORI 0x600    ; two stop bits, different uploaded instruction
    XFER 0
    WAIT
    MOVI 1
    XFER 1
    WAIT
    SAFE
    JMP next
