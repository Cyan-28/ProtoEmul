; Single-controller, 7-bit WRITE-address probe. 43 words.
; Host supplies (address << 1), address 0x08..0x77, one byte per probe.
; Response 0=ACK, 1=NACK; response can precede STOP. No data/read transaction.
; Local SDA=0, SCL=1. All pin writes drive zero or release, never drive high.
; Config width=8, MSB first, count=1, first_delay=period=H >= 8.
; At 20 MHz use H=93 for Standard mode (90 to 100 kHz) and H=18 for Fast mode (351 to
; 392 kHz), as measured with i2c_write; this program was not timed itself. SDA moves 350 ns after SCL falls.
PIN 15, 0, 0
idle: WAITPIN 1, 1
QUALIFY 0, 1, 2
SAFE
POP
PIN 1, 0, 1
QUALIFY 1, 1, 1
PIN 2, 0, 2
SETLOOP 8
bit: WAITPIN 1, 0       ; hold SDA for 300 ns after SCL is really low
NOP
NOP
NOP
ODBIT 0, 7
QUALIFY 1, 0, 1
PIN 2, 0, 0
QUALIFY 1, 1, 1
PIN 2, 0, 2
SHL 1
LOOP bit
WAITPIN 1, 0
NOP
NOP
NOP
PIN 1, 0, 0
QUALIFY 1, 0, 1
PIN 2, 0, 0
WAITPIN 1, 1
RXFER 1
WAIT
PIN 2, 0, 2
READRX
PUSH
WAITPIN 1, 0
NOP
NOP
NOP
PIN 1, 0, 1
QUALIFY 1, 0, 1
PIN 2, 0, 0
QUALIFY 1, 1, 1
PIN 1, 0, 0
JMP idle
