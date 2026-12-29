; 1-Wire controller, standard speed. Pin 0 = DQ, open drain with a pull-up.
; Period = 5 us: 100 clocks at 20 MHz, 300 at 60.
; Host sends 0 for a reset; the reply is 0 if a device answered, 1 if not.
; Host sends n = 1..8 then a byte for n time slots; the reply holds what was read.
; To read, write ones. 1-Wire sends bit 0 first and this program bit 7, so the
; host reverses each byte both ways. Single slots make a ROM search possible.
        PIN 15, 0, 0
next:   SAFE
        POP
        SKEQ 0
        JMP slots
        PIN 1, 0, 1             ; reset: low for 500 us
        QUALIFY 0, 0, 100
        PIN 1, 0, 0
        RXFER 14                ; every device pulls low between 60 and 75 us
        WAIT
        SAMPLE 0
        PUSH
        QUALIFY 0, 1, 85        ; at least 480 us after the reset pulse
        JMP next
slots:  SETLOOPA
        POP
slot:   PIN 1, 0, 1             ; 5 us low starts any slot
        QUALIFY 0, 0, 1
        ODBIT 0, 7              ; stay low for a 0, let go for a 1 or a read
        RXFER 1
        WAIT
        SAMPLESHIFT 0           ; 10 us into the slot; the limit is 15
        RXFER 11
        WAIT
        PIN 1, 0, 0
        QUALIFY 0, 1, 1         ; recovery, counted from when the wire is really high
        LOOP slot
        PUSH
        JMP next
