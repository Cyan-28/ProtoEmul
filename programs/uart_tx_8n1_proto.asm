; UART sender, 8 data bits, no parity, 1 stop bit. Pin 0 = data out.
; Settings: first delay = period = clocks in a bit, count 10, width 16, lowest bit first.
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
