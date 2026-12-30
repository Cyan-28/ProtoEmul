; A program to change. Pin 0 is high for 3 periods, then low for 1.
; Try other numbers, or a second pin, and press Load.
again:  SAFE                    ; here the program may be replaced
        PIN 1, 1, 1             ; pins to change, their levels, and which to drive
        QUALIFY 0, 1, 3         ; wait until pin 0 has been 1 for 3 periods
        PIN 1, 0, 1
        QUALIFY 0, 0, 1
        JMP again
