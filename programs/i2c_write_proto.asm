; Host-paced I2C WRITE, 32 words. SDA=0, SCL=1, input synchronization on.
; Start with an ordinary seven-bit write address << 1. After each response:
; NACK=1: automatic STOP, next token must be a new address.
; ACK=0: supply 0 to STOP, or 1 then one data byte to continue.
; Do not queue a continuation before its preceding ACK. Response precedes STOP.
; Every delay is a number of periods P, so only the period changes with the clock: P is
; (clocks in one bit - 11) / 7, rounded up. At 20 MHz 27 for Standard mode and 6 for Fast
; mode, at 60 MHz 85 and 20. SCL is low for 4 P, SDA moving after the first, and high for 3 P.
; tests/chip/test_i2c_speed.py and test_i2c_hold.py check every limit at both clocks.
start: PIN 15, 0, 0
idle: WAITPIN 1, 1
QUALIFY 0, 1, 4         ; bus free
SAFE
POP
PIN 1, 0, 1
QUALIFY 1, 1, 3
byte: SHL 1
ORI 1                   ; the ninth bit releases SDA for the target's answer
SETLOOP 9
bit: PIN 2, 0, 2
QUALIFY 1, 0, 1         ; hold SDA after SCL is really low
ODBIT 0, 8
QUALIFY 1, 0, 3
PIN 2, 0, 0
QUALIFY 1, 1, 3
SAMPLESHIFT 0
LOOP bit
SAMPLE 0
PIN 2, 0, 2             ; clock first: SDA may be high and must not fall with it
PUSH
JBIT 0, 1, stop
POP
JBIT 0, 0, stop
POP
JMP byte
stop: QUALIFY 1, 0, 1
PIN 1, 0, 1
QUALIFY 1, 0, 3
PIN 2, 0, 0
QUALIFY 1, 1, 3
JMP start               ; releasing SDA is the STOP
