# Paced UART echo check

## Programmable SPI device in simulation

The [device/client scenario](../../docs/development-notes/gpt-spi-device-client-handoff.md) uses the
Python SPI host client to upload, swap and recover a programmable SPI peripheral,
while a separate simulated controller supplies device traffic and a UART peer runs.

```powershell
python tools/host/run_spi_device_rtl.py --out build/spi-device-client-fresh
```

This needs the local Icarus installation and a fresh output directory. It is a
simulation, not a physical adapter implementation. The SPI device has a fixed
single-byte reply and requires external CS-qualified MISO gating on a shared bus.

## UART echo hardware check

For offline image creation, see the [development image packer](../../docs/development-notes/gpt-host-image-handoff.md).
It targets the existing loader profile and does not communicate over UART.

This is host software for the fixed [FPGA echo demo](../../docs/development-notes/gpt-fpga-echo-handoff.md).
It sends one byte, waits for its echo, then sends the next byte. Each round covers
all 256 values, including NUL and software-flow-control characters. Two selected
ports run concurrently with different patterns. Four rounds (1,024 bytes per
port) are the default. This does not test sustained full-rate traffic.

## Before hardware use

Claude must first fit and time a project with verified board clock, pins and I/O
standards, then supply the programming artifact. The current synthesis-only
project is insufficient. Match `--baud0`/`--baud1` to the programmed top. Connect
adapter TX to FPGA RX, adapter RX to FPGA TX and common ground using the verified
board I/O voltage. Leave adapter RTS/DTR unconnected: these are not reset signals
in this top. The board reference design must establish reset wiring separately.

The JTAG cable is not a UART path. A serial port appearing in Windows does not
establish that it is routed to these FPGA pins. A direct adapter loopback also
passes an echo test; record wiring and the programmed artifact alongside results.

## Run

Use Python 3.9 or newer and the pinned open-source pySerial dependency:

```powershell
python -m pip install -r tools/host/requirements.txt
python tools/host/uart_echo_check.py --list
# Replace the example COM names with the actual wired adapters.
python tools/host/uart_echo_check.py --port0 COM5 --port1 COM6 `
  --baud0 115200 --baud1 57600 --report build/fpga-echo/hardware-echo.json
```

On this workspace's Windows setup, Python and pySerial are available under
`.local-tools/`. The root wrapper selects them without changing the system install:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File ./run-uart-host-check.ps1 -ListPorts
powershell -NoProfile -ExecutionPolicy Bypass -File ./run-uart-host-check.ps1 `
  -Port0 COM5 -Port1 COM6 -Report build/fpga-echo/hardware-echo.json
```

These COM names are examples. An empty list is not proof that no adapter is
attached: compare the operating system's device inventory and driver setup.

Supply just one port option to check one channel. No port is selected or opened
automatically; `--list` only enumerates. The checker sets 8N1, disables flow control,
requests inactive RTS/DTR before opening, and waits at least 20 idle bit periods
(normally 250 ms) before transmission. It does not reset or program the FPGA.
OS/driver control-line transitions on open are possible; see the
[pySerial API](https://pyserial.readthedocs.io/en/latest/pyserial_api.html).

Missing, incorrect, duplicate or unexpected initial/trailing bytes fail the run.
It never silently discards received bytes. Read and write timeouts default to
one second; initial/final silence checks default to 100 ms. Extra traffic arriving
after that final observation interval is outside the result. Errors are not
retried, so a fault is preserved in the report. Inspect wiring/reset/rates before
rerunning a failure.

Exit codes: `0` for successful checks or listing, `1` for echo/port failure, `2`
for invalid arguments or missing dependency. JSON includes each channel's status,
payload hash, baud, elapsed time, settings and checker hash. Add the fitted `.sof`
hash, board revision, clock, wiring and observed FPGA status outputs to the lab
record separately; the host cannot infer them. A host PASS does not establish
FPGA origin, waveform margins, error-LED state, local-reset isolation or ASIC fit.

## Developer verification without hardware

```powershell
python -m unittest discover -s tools/host -p test_uart_echo_check.py -v
```

These checks need only the Python standard library. Fake serial transports test
binary coverage, missing/corrupt/duplicate echoes, short writes, stale/trailing
input, transport exceptions, port cleanup, argument validation and concurrent
channel execution. They validate the checker, not the RTL or attached board.
Claude owns independent hardware/RTL acceptance tests.

This workspace also passed 1,024 bytes through pySerial's in-memory `loop://`
transport using the same checker function. That is a software integration check,
not an attached UART test. The hardware CLI intentionally uses physical serial
port names, not a URL loopback transport.

## Single-byte I2C read response helper

[i2c_read1.py](i2c_read1.py) encodes requests and validates the development FIFO
responses from the [37-word direct-read program](../../docs/development-notes/gpt-i2c-read-handoff.md).
It performs no transport or hardware access. `request_byte(0x50)` returns `0xa1`;
`decode_response(0x50, [0x42, 0x96])` returns `0x96`, while `[0x43]` returns
`None` for address NACK. ACK requires exactly two bytes, NACK exactly one.
The helper rejects invalid ordinary addresses, byte values and inconsistent
response lengths or echoed address bits.

The echo is truncated and is not a unique transaction identifier. Responses must
remain ordered; reset/timeout may leave a partial response. Successful decoding
does not establish that STOP completed. The eventual host driver must also use
lifecycle status. Reads are direct, single-byte transactions; no register-address
write, repeated START or multi-byte read is implemented by this helper.

Run `python -m unittest discover -s tools/host -p test_i2c_read1.py -v` to check all
112 ordinary addresses and 256 possible data values plus malformed responses.

## Multi-byte I2C read session

[i2c_read.py](i2c_read.py) supplies `ReadSession(address, length)` for the
[39-word host-paced read program](../../docs/development-notes/gpt-i2c-multiread-handoff.md).
It performs no transport access. Call `next_token()` for the address, pass the
FIFO response to `accept_response()`, then repeat for each data byte. The helper
emits ACK tokens for intermediate bytes and one final NACK token. It refuses a
new token until the preceding response arrives and emits none after address NACK.

For address `0x50`, length 2: the tokens are `0xa1`, `0`, `1`; their corresponding
responses are address status `0x42`, then the two data bytes. `result()` returns
the received `bytes`, or `None` for address NACK; it rejects incomplete results.
Invalid response bytes and echo mismatches preserve the pending session state.
The truncated address echo is not a unique transaction identifier.

If a FIFO write is retried, retain and retry the same returned token. Do not call
`next_token()` again for a retry. Discard the session after reset/timeout and
resolve stale FIFO contents through the eventual host/lifecycle interface.
`done` means all expected responses arrived, not that STOP completed. A pending
update may still time out during STOP. This helper does not combine writes and
reads; the separate session below handles one-byte combined reads.

Run `python -m unittest discover -s tools/host -p test_i2c_read.py -v` for address,
length, ACK-policy, response-order, rejection and malformed-input tests.

## Combined write / repeated START / one-byte read

[i2c_combined1.py](i2c_combined1.py) supplies
`CombinedReadSession(address, prefix)` for the separate
[39-word combined program](../../programs/i2c_combined1_proto.asm).
The nonempty byte prefix can be a register address or a longer device command.
This session receives exactly **one** byte. It does no transport I/O.

Poll `peek_token()` and offer that byte to the FIFO. Retry the same pending byte
until accepted; only then call `accept_token()`. `None` means await responses or
the session is done. Pass each FIFO response to `accept_response()` in order.
The helper waits for both response bytes before the next transfer, inserts
repeated START before the read address, and queues explicit STOP after success
or any target NACK. `rejected_at` identifies the failed transfer (zero is the
write address, then prefix bytes, then read address).

For address `0x50`, prefix `b'\x10'`, the successful token stream is:
`3, 0, 0xa0; 0, 0x10; 3, 0, 0xa1; 0, 0xff; 2`.
Each semicolon separates a response boundary, except the final STOP has none.
Every transfer returns `((sampled_byte << 1) & 0xfe) | nack`, then `sampled_byte`.
For write phases the second byte echoes the transmitted byte. For the final
read, it is the target data and `nack=1` is the controller's required final NACK.

`done` means the STOP token was accepted by the FIFO, **not** that STOP appeared
on the bus. `result()` then returns the data integer or `None` for a target NACK.
The program does not automatically STOP on NACK: abandoning the session can leave
SCL high and SDA held low by the target. An update watchdog bounds pending drain,
not ordinary host inactivity. Discard session state after reset/timeout and
resolve FIFO/lifecycle state before reusing the channel. Invalid commands and
out-of-order host traffic are outside this program's contract.

Run `python -m unittest discover -s tools/host -p test_i2c_combined1.py -v`.
