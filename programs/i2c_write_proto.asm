; Host-paced I2C WRITE, 32 words. SDA=0, SCL=1, H>=8, input synchronization on.
; Start with an ordinary seven-bit write address << 1. After each response:
; NACK=1: automatic STOP, next token must be a new address.
; ACK=0: supply 0 to STOP, or 1 then one data byte to continue.
; Do not queue a continuation before its preceding ACK. Response precedes STOP.
PIN 15, 0, 0
idle: WAITPIN 1, 1
QUALIFY 0, 1, 1
SAFE
POP
PIN 1, 0, 1
QUALIFY 1, 1, 1
byte: SETLOOP 8
bit: PIN 2, 0, 2
ODBIT 0, 7
QUALIFY 1, 0, 1
PIN 2, 0, 0
QUALIFY 1, 1, 1
SHL 1
LOOP bit
PIN 3, 0, 2
QUALIFY 1, 0, 1
PIN 2, 0, 0
QUALIFY 1, 1, 1
SAMPLE 0
PIN 3, 0, 3
PUSH
JBIT 0, 1, stop
POP
JBIT 0, 0, stop
POP
JMP byte
stop: QUALIFY 1, 0, 1
PIN 2, 0, 0
QUALIFY 1, 1, 1
PIN 1, 0, 0
JMP idle
