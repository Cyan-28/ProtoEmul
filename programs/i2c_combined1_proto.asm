; Host-commanded write / repeated START / ONE-byte read. 34 words.
; No RTL/ISA change. SDA=0, SCL=1, synchronized inputs.
; Commands: 3 START/repeated START; 0 followed by byte = transfer; 2 STOP.
; Each transfer clocks byte MSB first then releases the ninth (ACK) clock.
; Responses: ((sampled_byte << 1) & 0xfe) | nack, then sampled_byte.
; To read ONE byte, transfer 0xff; the ninth clock is a controller NACK.
; Host must wait for BOTH responses and explicitly STOP on any target NACK.
; Initial START required; no read continuation ACK, arbitration or bus recovery.
; Pending update remains unsafe through host stalls until explicit STOP.
; Every delay is a number of periods P, so only the period changes with the clock: P is
; (clocks in one bit - 11) / 7, rounded up. At 20 MHz 27 for Standard mode and 6 for Fast
; mode, at 60 MHz 85 and 20. SCL is low for 4 P, SDA moving after the first, and high for 3 P.
; tests/chip/test_i2c_speed.py and test_i2c_hold.py check every limit at both clocks.
PIN 15, 0, 0
idle: WAITPIN 1, 1
QUALIFY 0, 1, 4         ; bus free
SAFE
command: POP
PIN 2, 0, 2
JBIT 1, 1, control
POP
SHL 1
ORI 1
SETLOOP 9
bit: PIN 2, 0, 2
QUALIFY 1, 0, 1         ; hold SDA after SCL is really low
ODBIT 0, 8
QUALIFY 1, 0, 3
PIN 2, 0, 0
QUALIFY 1, 1, 3
SAMPLESHIFT 0
LOOP bit
PUSH
SHR 1
PUSH
JMP command
control: QUALIFY 1, 0, 1 ; the same hold time
ODBIT 0, 0
QUALIFY 1, 0, 3
PIN 2, 0, 0
QUALIFY 1, 1, 4         ; a repeated START needs longer than a STOP
JBIT 0, 0, stop
PIN 1, 0, 1
QUALIFY 1, 1, 3
JMP command
stop: PIN 15, 0, 0
JMP idle
