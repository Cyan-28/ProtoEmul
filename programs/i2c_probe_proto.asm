; Single-controller, 7-bit WRITE-address probe. 32 words.
; Host supplies (address << 1), address 0x08..0x77, one byte per probe.
; Response 0=ACK, 1=NACK; response can precede STOP. No data/read transaction.
; Local SDA=0, SCL=1. All pin writes drive zero or release, never drive high.
; Only the period of the configuration is used.
; Every delay is a number of periods P, so only the period changes with the clock: P is
; (clocks in one bit - 11) / 7, rounded up. At 20 MHz 27 for Standard mode and 6 for Fast
; mode, at 60 MHz 85 and 20. SCL is low for 4 P, SDA moving after the first, and high for 3 P.
; tests/chip/test_i2c_speed.py and test_i2c_hold.py check every limit at both clocks.
PIN 15, 0, 0
idle: WAITPIN 1, 1
QUALIFY 0, 1, 4         ; bus free
SAFE
POP
PIN 1, 0, 1
QUALIFY 1, 1, 3
SETLOOP 8
bit: PIN 2, 0, 2
QUALIFY 1, 0, 1         ; hold SDA after SCL is really low
ODBIT 0, 7
QUALIFY 1, 0, 3
PIN 2, 0, 0
QUALIFY 1, 1, 3
SHL 1
LOOP bit
PIN 2, 0, 2
QUALIFY 1, 0, 1
PIN 1, 0, 0
QUALIFY 1, 0, 3
PIN 2, 0, 0
QUALIFY 1, 1, 3
SAMPLE 0
PIN 2, 0, 2
PUSH
QUALIFY 1, 0, 1
PIN 1, 0, 1
QUALIFY 1, 0, 3
PIN 2, 0, 0
QUALIFY 1, 1, 3
PIN 1, 0, 0
JMP idle
