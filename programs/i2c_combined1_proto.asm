; Host-commanded write / repeated START / ONE-byte read. 39 words.
; No RTL/ISA change. SDA=0, SCL=1, synchronized inputs, H>=8.
; Commands: 3 START/repeated START; 0 followed by byte = transfer; 2 STOP.
; Each transfer clocks byte MSB first then releases the ninth (ACK) clock.
; Responses: ((sampled_byte << 1) & 0xfe) | nack, then sampled_byte.
; To read ONE byte, transfer 0xff; the ninth clock is a controller NACK.
; Host must wait for BOTH responses and explicitly STOP on any target NACK.
; Initial START required; no read continuation ACK, arbitration or bus recovery.
; Pending update remains unsafe through host stalls until explicit STOP.
; At 20 MHz use H=93 for Standard mode (90 to 100 kHz) and H=18 for Fast mode (351 to
; 392 kHz), both measured at the chip pins. SDA moves 350 ns after SCL falls.
PIN 15, 0, 0
idle: WAITPIN 1, 1
QUALIFY 0, 1, 2
SAFE
command: POP
PIN 2, 0, 2
WAITPIN 1, 0
JBIT 1, 1, control
POP
SHL 1
ORI 1
SETLOOP 9
bit: PIN 2, 0, 2
WAITPIN 1, 0            ; hold SDA for 300 ns after SCL is really low
NOP
NOP
NOP
ODBIT 0, 8
QUALIFY 1, 0, 1
PIN 2, 0, 0
QUALIFY 1, 1, 1
SAMPLESHIFT 0
LOOP bit
PUSH
SHR 1
PUSH
JMP command
control: NOP            ; the same hold time
NOP
ODBIT 0, 0
QUALIFY 1, 0, 1
PIN 2, 0, 0
QUALIFY 1, 1, 1
JBIT 0, 0, stop
PIN 1, 0, 1
QUALIFY 1, 1, 1
JMP command
stop: PIN 15, 0, 0
JMP idle
