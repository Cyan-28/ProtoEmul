; Experimental mode-0 SPI peripheral: one full-duplex byte per CS assertion.
; Pins: 0=MOSI input, 1=SCLK input, 2=MISO output, 3=CS_N input.
; Returns A5, queues received MOSI byte after deselection; no RTL/ISA extension.
; CS setup, both clock phases and inter-transaction gap need a measured bound.
; MISO release is software-delayed. ERROR holds pins; shared buses need external
; CS-qualified output gating. This is not yet a general SPI register peripheral.
PIN 15, 0, 0
idle: SAFE
WAITPIN 3, 0
MOVI 0xa5
SETLOOP 8
low: SAMPLESHIFT 3
SAMPLESHIFT 1
JBIT 1, 1, abort
JBIT 0, 0, output
SHR 2
JMP low
output: SHR 2
JBIT 7, 1, one
PIN 4, 0, 4
JMP high
one: PIN 4, 4, 4
high: SAMPLESHIFT 3
SAMPLESHIFT 1
JBIT 1, 1, abort
JBIT 0, 1, sample
SHR 2
JMP high
sample: SHR 2
SAMPLESHIFT 0
LOOP low
WAITPIN 3, 1
PIN 4, 0, 0
TRYPUSH
JMP idle
abort: PIN 4, 0, 0
JMP idle
