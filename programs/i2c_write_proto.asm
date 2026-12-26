; Host-paced I2C WRITE, 30 words. SDA=0, SCL=1, H>=8, input synchronization on.
; Start with an ordinary seven-bit write address << 1. After each response:
; NACK=1: automatic STOP, next token must be a new address.
; ACK=0: supply 0 to STOP, or 1 then one data byte to continue.
; Do not queue a continuation before its preceding ACK. Response precedes STOP.
start: PIN 15, 0, 0
idle: WAITPIN 1, 1
QUALIFY 0, 1, 1
SAFE
POP
PIN 1, 0, 1
QUALIFY 1, 1, 1
byte: SHL 1
ORI 1                   ; the ninth bit releases SDA for the target's answer
SETLOOP 9
bit: PIN 2, 0, 2
ODBIT 0, 8
QUALIFY 1, 0, 1
PIN 2, 0, 0
QUALIFY 1, 1, 1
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
stop: PIN 1, 0, 1
QUALIFY 1, 0, 1
PIN 2, 0, 0
QUALIFY 1, 1, 1
JMP start               ; releasing SDA is the STOP
