# UART host check and board discovery handoff

25 September 2026. GPT supplied the paced [host echo checker](../../docs/development-notes/host-helpers.md).
Production RTL and Claude's constraints/verification files are unchanged.

## Board evidence

The user supplied, and GPT independently reproduced with Quartus Pro 23.3:

```text
1) Arria10 IDK [USB-1]
  02E060DD   10AT115S(1|2)
```

Read-only enumeration is recorded in `build/fpga-echo/bringup/jtagconfig.txt`.
The installed programmer table
`C:/intelFPGA_pro/23.3/quartus/bin64/pgm_parts.txt` lists `0x02E060DD` for both
`10AT115S2F45` (line 614) and `10AX115S2F45` (line 1531, one of three IDs).
Consequently, the display does not establish a mismatch with the provisional
`10AX115S2F45I1SG` synthesis target. It also cannot confirm its full ordering part,
package/speed/temperature grade or the board's connector/clock assignments.

The user's tentative identification is "Reflex board?". ReFLEX CES's
[Attila announcement](https://www.reflexces.com/newsroom/news/hpc-opencl-bsp-available-attila-arria-10-gx-fpga-instant-devkit)
describes an Arria 10 GX Instant-DevKit with supplied reference designs. Attila is
a candidate, not an identified board. Do not select its pins by inference.
Obtain the exact board label/revision and its supplied QSF/SDC or schematic and
clock configuration. The old public Attila product URL did not yield a manual
during this check.

Windows enumerates `COM4`; its registry description is USB Serial Port, with
FTDI VID 0403 / PID 6001. It has not been opened, and association with this board
or either demo channel is unconfirmed. No UART hardware traffic or programming
has been performed.

## Delivered and checked

- Explicit one- or two-port CLI, 8N1 with no flow control, independent patterns
  covering every byte, and one outstanding byte per port.
- Bounded read/write operations, initial idle qualification, failure on unexpected
  data and JSON evidence with payload/settings/source identity.
- Eight standard-library developer tests pass, including fault injection and
  concurrent execution. These test the host checker and cannot establish an RTL
  or board PASS.
- Pinned pySerial 3.5 dependency; instructions and physical test limitations are
  in the host README. Source hashes are in [uart-host-sources.sha256](../../archive/docs/uart-host-sources.sha256).

pySerial 3.5 is installed locally under `.local-tools/uart-host`; its wheel SHA256
is `c4451db6ba391ca6ca299fb3ec7bae67a5c55dde170964c7a14ceefec02f2cf0`, checked against
PyPI metadata over HTTPS. The bundled Python 3.11.6 lacks SSL, so PowerShell
downloaded the wheel and pip installed it offline without changing the CAD suite.
The Windows serial backend imports successfully. A 1,024-byte pySerial software
loopback passes; it is explicitly not hardware evidence. pySerial port listing
returned no entries in this session despite the Windows registry's COM4 entry;
resolve driver/enumeration visibility before choosing a physical port. The root
`run-uart-host-check.ps1` wrapper supplies the local dependency paths.
The wrapper's listing path completes, and an explicitly nonexistent test port
returns exit code 1 with JSON FAIL (`build/fpga-echo/bringup/host-negative-check.json`).
This confirms a port-open failure cannot be reported as a successful experiment.

## Claude's next work

Confirm the board variant/reference design before creating pin/clock constraints.
Supply the fitted and timed artifact, synchronizer/reset analysis and verified
UART wiring. Then run the checker against the actual programmed demo, record
artifact hash and board setup, and independently check both wire protocols and
local-reset isolation. A host echo can also originate from adapter loopback, so
host success alone does not establish which logic produced it. GPT will integrate
any required clock/reset/pin adapter after the board interfaces are established.
