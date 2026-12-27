; Host-paced multi-byte direct I2C READ, 39 words. No RTL/ISA extension.
; Request: (ordinary address 0x08..0x77 << 1) | 1.
; Address response: ((request << 1) & 0xfe) | nack. NACK stops automatically.
; After address ACK, supply one token BEFORE each data byte:
; 0 -> receive and ACK (more bytes); 1 -> receive and NACK (last byte), then STOP.
; Receive one unmodified data byte per token. Do not prequeue before address ACK.
; Responses precede STOP. SDA=0, SCL=1, synchronized inputs, period H>=8.
; At 20 MHz use H=93 for Standard mode (90 to 100 kHz) and H=18 for Fast mode (351 to
; 392 kHz), as measured with i2c_read1, which has the same bit loop. SDA moves 350 ns after SCL falls.
start: PIN 15, 0, 0
idle: WAITPIN 1, 1
QUALIFY 0, 1, 2
SAFE
POP
SHL 1
ORI 0x401
PIN 1, 0, 1
QUALIFY 1, 1, 1
transfer: SETLOOP 9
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
PIN 2, 0, 2             ; clock first: SDA may be high and must not fall with it
JBIT 19, 0, read_done
PUSH
JBIT 0, 1, stop
next: POP
ORI 0x1fe
JMP transfer
read_done: SHR 1
PUSH
JBIT 8, 0, next
stop: WAITPIN 1, 0
NOP
NOP
PIN 1, 0, 1
QUALIFY 1, 0, 1
PIN 2, 0, 0
QUALIFY 1, 1, 1
JMP start               ; releasing SDA is the STOP
