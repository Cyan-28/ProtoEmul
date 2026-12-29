; I2C target (device) with one 7-bit address, up to 400 kHz. Pins 0 = SDA, 1 = SCL, open drain.
; For address 0x42: the two constants marked below are the address byte of a write and of a read.
; At 60 MHz use period 6 (100 ns), with count 5 on a Fast mode bus or 14 on a Standard mode
; bus. The count is the set-up time, in periods, that the first bit of a byte gets before the
; clock is let go.
; The host receives pairs of bytes, a value and then what it is:
;   2 write to us begins (value: address byte)    3 read from us begins (value: address byte)
;   0xfc a byte written to us                     0 the transaction with us is over (value 0)
; It queues the bytes to be read. A byte leaves the queue only when the controller asks for it,
; so after a read the queue holds exactly what was not sent. The clock is held low while the
; send queue is empty, or the receive queue full, for as long as that lasts.
; The first half waits and compares addresses. The second is the whole of a transaction with us.
; While the second half is not loaded our address is refused, as if nobody were there.
free:   PIN 15, 0, 0
drop:   SHR 11                  ; not for us. Bits 11 and up are set if a transaction with
        SKEQ 0                  ; us came just before a repeated START
        FJMP end
idle:   SAFE
quiet:  WAITPIN 0, 1            ; a START is SDA falling with SCL high before and after
        JPIN 1, 0, quiet
look:   NOP                     ; outlast a spike
        NOP
        SAFE
        WAITPIN 0, 0
        JPIN 1, 0, quiet
        RXFER 1
        WAIT
        JPIN 0, 1, look         ; a spike
        JPIN 1, 0, look         ; a spike, or only data with a slow clock edge
begin:  MOVI 0
again:  SETLOOP 9               ; the START, then eight bits
high:   JPIN 1, 0, low          ; SCL is high and SDA was bit 0 of A
        JBIT 0, 1, one
        JPIN 0, 0, high
        RXFER 1
        WAITPINT 1, 0
        JPIN 1, 0, low
        JPIN 0, 0, high
        JMP drop                ; STOP
one:    JPIN 0, 1, high
        RXFER 1
        WAITPINT 1, 0
        JPIN 1, 0, low
        JPIN 0, 1, high
        JMP begin               ; START
low:    STOP
        RXFER 1
        WAITPINT 1, 1
        JPIN 1, 1, high         ; a spike
        LOOP bit
        SKNE 0x84               ; the address byte of a write
        JMP ours
        SKEQ 0x85               ; the address byte of a read
        JMP drop
        ORI 0x100
ours:   ORI 0x200
        FJMP take
        JMP drop
bit:    QUALIFY 1, 1, 1
        SAMPLESHIFT 0
        JMP high

SECOND
; Bits leave from bit 9 of A as SDA enters at bit 0. A group is an acknowledgement and the byte
; written after it, or a byte we send and the controller's acknowledgement: nine clocks. The
; first acknowledgement of a read is a group of one. Bit 20 is then 1 if we are sending.
take:   PIN 2, 0, 2
taken:  PUSH
        SHR 8
        PUSH
        JBIT 0, 1, read
        MOVI 0x1fe              ; acknowledge, then listen for eight bits
nine:   SETLOOP 9
go:     ODBIT 0, 9
        RXFER 0
        WAIT
        PIN 2, 0, 0
bit2:   ODBIT 0, 9
        QUALIFY 1, 1, 1
        SAMPLESHIFT 0
spike:  STOP
high2:  JPIN 1, 0, low2
        JBIT 0, 1, one2
        JPIN 0, 0, high2
        RXFER 1
        WAITPINT 1, 0
        JPIN 1, 0, low2
        JPIN 0, 0, high2
end:    MOVI 0                  ; STOP, or the controller wants no more
        PUSH
        PUSH
        FJMP free
one2:   JPIN 0, 1, high2
        RXFER 1
        WAITPINT 1, 0
        JPIN 1, 0, low2
        JPIN 0, 1, high2
        MOVI 0xc00
        FJMP again              ; repeated START
low2:   STOP
        RXFER 3                 ; 300 ns: also most of the data hold time
        WAITPINT 1, 1
        JPIN 1, 1, spike
        LOOP bit2
        PIN 2, 0, 2             ; hold the clock until the host has room, or a byte
        JBIT 20, 0, taken
        JBIT 0, 1, end
        POP
        SHL 2
        ORI 0x802
        JMP nine
read:   MOVI 0x800              ; acknowledge, then send
        SHL 8                   ; one clock: the loop counter is 0 here, which ends at once
        JMP go
