; One-shot bus clear, 27 words. No RTL/ISA change. SDA=0, SCL=1.
; The period P is that of i2c_write_proto.asm. SCL is low for 5 P and high for 3 P.
; Bootstrap with execution disabled after LOCAL controller reset. Target stays live.
; Stage successor, commit it with watchdog T, then enable this recovery program.
; NO SAFE until recovery and bus qualification finish. No FIFO request token.
; If SDA initially high: no pulses or STOP. Otherwise nine complete clocks,
; with SDA released; if SDA then high, generate STOP and qualify idle.
; Diagnostic: 1=candidate clear (NOT successor activation); 0=SDA still low.
; SCL stalls / RX-full can time out without a diagnostic. Confirm expected
; successor bank/tag and active-valid; diagnostic 1 alone is NOT success.
; Failed nine-clock attempt holds SCL low and stays unsafe until watchdog ERROR.
PIN 15, 0, 0
QUALIFY 1, 1, 3
SAMPLE 0
JBIT 0, 1, report
SETLOOP 9
PIN 2, 0, 2
pulse: QUALIFY 1, 0, 5
PIN 2, 0, 0
QUALIFY 1, 1, 3
PIN 2, 0, 2
LOOP pulse
QUALIFY 1, 0, 5
SAMPLE 0
JBIT 0, 0, report
PIN 1, 0, 1
QUALIFY 1, 0, 3
PIN 2, 0, 0
QUALIFY 1, 1, 3
PIN 1, 0, 0
report: PUSH
JBIT 0, 0, park
free: QUALIFY 0, 1, 4
QUALIFY 1, 1, 1
SAMPLE 0
JBIT 0, 0, free
SAFE
park: JMP park
