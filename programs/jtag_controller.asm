; JTAG controller. Pins 0 = TDI, 1 = TCK, 2 = TDO, 3 = TMS.
; Settings: period = half a TCK cycle in bulk shifts and a little less in single steps, width 8, least significant bit first.
; Host sends 0 then a byte for four TCK cycles with any TMS: bits 7 and 6 are TMS and
; TDI of the first cycle, 5 and 4 of the second, and so on. The reply has TDO of the
; four cycles in bits 6, 4, 2 and 0.
; Host sends n = 1..255 then n bytes for 8n cycles with TMS still low; each byte is
; answered by a byte of TDO. Scans whose length is not a multiple of four start or
; end with spare cycles in Run-Test/Idle.
        PIN 15, 8, 11
next:   SAFE
        POP
        SKNE 0
        JMP steps
        SETLOOPA
bulk:   POP
        PXFER 16
        READRX
        PUSH
        LOOP bulk
        JMP next
steps:  POP
        SETLOOP 4
step:   PIN 9, 0, 9             ; TCK is low, so TMS and TDI may move freely
        JBIT 7, 0, tdi
        PIN 8, 8, 8
tdi:    JBIT 6, 0, sample
        PIN 1, 1, 1
sample: SHL 1
        QUALIFY 1, 0, 1         ; one period with TCK low, whatever the chip's clock
        SAMPLESHIFT 2           ; TDO has been settling since the falling edge
        PIN 2, 2, 2
        QUALIFY 1, 1, 1
        PIN 2, 0, 2
        LOOP step
        PUSH
        JMP next
