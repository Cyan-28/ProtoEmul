; Host-paced multi-byte direct I2C READ, 34 words. No RTL/ISA extension.
; Request: (ordinary address 0x08..0x77 << 1) | 1.
; Address response: ((request << 1) & 0xfe) | nack. NACK stops automatically.
; After address ACK, supply one token BEFORE each data byte:
; 0 -> receive and ACK (more bytes); 1 -> receive and NACK (last byte), then STOP.
; Receive one unmodified data byte per token. Do not prequeue before address ACK.
; Responses precede STOP. SDA=0, SCL=1, synchronized inputs.
; Every delay is a number of periods P, so only the period changes with the clock: P is
; (clocks in one bit - 11) / 7, rounded up. At 20 MHz 27 for Standard mode and 6 for Fast
; mode, at 60 MHz 85 and 20. SCL is low for 4 P, SDA moving after the first, and high for 3 P.
; tests/chip/test_i2c_speed.py and test_i2c_hold.py check every limit at both clocks.
start: PIN 15, 0, 0
idle: WAITPIN 1, 1
QUALIFY 0, 1, 4         ; bus free
SAFE
POP
SHL 1
ORI 0x401
PIN 1, 0, 1
QUALIFY 1, 1, 3
transfer: SETLOOP 9
bit: PIN 2, 0, 2
QUALIFY 1, 0, 1         ; hold SDA after SCL is really low
ODBIT 0, 8
QUALIFY 1, 0, 3
PIN 2, 0, 0
QUALIFY 1, 1, 3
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
stop: QUALIFY 1, 0, 1
PIN 1, 0, 1
QUALIFY 1, 0, 3
PIN 2, 0, 0
QUALIFY 1, 1, 3
JMP start               ; releasing SDA is the STOP
