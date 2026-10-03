; Deliberately faulting program, used only to test CROSS-CHANNEL FAULT ISOLATION.
; One NOP, then nothing. The assembler pads the rest of the bank with TRAP
; (0xF000), which the sequencer classifies illegal, so execution falls straight
; off the end of the program into a trap on the very next word.
;
; This file is a TEST FIXTURE, not a protocol program. It lives under tests/
; rather than programs/ because programs/ belongs to the lead.
NOP
