; Mode-0 device: command byte then reply byte under one active-low CS.
; Command bit 0 selects register 0=ID A5 or register 1=STATUS 5A.
; Bits 7:1 are ignored (aliases); first-byte MISO is 00, second MOSI ignored.
; Pins 0=MOSI, 1=SCLK, 2=MISO OPEN DRAIN (needs pull-up), 3=CS_N.
; No FIFO use. Aborted reads return to idle; CS release is software-delayed.
; ERROR holds outputs: shared buses still need external CS-qualified gating.
PIN 15, 0, 0
idle: SAFE
WAITPIN 3, 0
MOVI 0x100
SETLOOP 16
low: SAMPLESHIFT 3
SAMPLESHIFT 1
JBIT 1, 1, release
JBIT 0, 0, output
SHR 2
JMP low
output: SHR 2
ODBIT 2, 7
high: SAMPLESHIFT 3
SAMPLESHIFT 1
JBIT 1, 1, release
JBIT 0, 1, sample
SHR 2
JMP high
sample: SHR 2
SAMPLESHIFT 0
JBIT 16, 1, decode
iterate: LOOP low
WAITPIN 3, 1
release: PIN 4, 0, 0
JMP idle
decode: JBIT 0, 1, status
MOVI 0xa5
JMP iterate
status: MOVI 0x5a
JMP iterate
