; Autonomous single-byte direct I2C READ, 30 words, depth 32 only.
; Host supplies (address << 1) | 1, ordinary address 0x08..0x77.
; Response: ((request << 1) & 0xfe) | nack; then one data byte only if ACK.
; Response may precede STOP. No repeated START or multi-byte read.
; SDA=0, SCL=1, synchronized inputs, period H>=8 (tested H=8/13).
start: PIN 15, 0, 0
idle: WAITPIN 1, 1
QUALIFY 0, 1, 1
SAFE
POP
SHL 1
ORI 0x401
PIN 1, 0, 1
QUALIFY 1, 1, 1
transfer: SETLOOP 9
bit: PIN 2, 0, 2
ODBIT 0, 8
QUALIFY 1, 0, 1
PIN 2, 0, 0
QUALIFY 1, 1, 1
SAMPLESHIFT 0
LOOP bit
PIN 2, 0, 2             ; clock first: SDA may be high and must not fall with it
JBIT 19, 0, read_done
PUSH
JBIT 0, 1, stop
MOVI 0x1ff
JMP transfer
read_done: SHR 1
PUSH
stop: PIN 1, 0, 1
QUALIFY 1, 0, 1
PIN 2, 0, 0
QUALIFY 1, 1, 1
JMP start               ; releasing SDA is the STOP
