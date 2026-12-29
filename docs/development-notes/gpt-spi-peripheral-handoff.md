# SPI peripheral program: fixed reply and guarded replacement

6 October 2026. GPT implementation evidence; independent acceptance belongs to Claude.

The later [two-register variant](gpt-spi-register-pair-handoff.md) adds a command
byte and selected ID/status response under one CS. It is a separate open-drain
program; the push-pull fixed-byte behavior described here is unchanged.

## Implementation

[The program](../../programs/spi_peripheral_id_proto.asm) implements a mode-0 SPI
peripheral using **31 of 32 words**, with the existing ISA and production RTL.
It does not fit a 16-word bank. One active-low CS assertion transfers one byte,
MSB first, simultaneously receiving MOSI and returning an image-defined byte.
The supplied images return `a5` and `5a`. There is no command/address decoder,
register map, variable response queue, or continuous-CS multi-byte support yet.

| Local pin | Role |
|---|---|
| 0 | MOSI input |
| 1 | SCLK input |
| 2 | MISO output |
| 3 | CS_N input |

The program observes synchronized CS and SCLK using existing generic instructions.
The accumulator holds both the remaining reply bits and the received prefix.
CS polling in both clock-wait loops permits recovery from partial transfers even
when the external clock stops. After a complete byte it retains the final reply
bit until CS rises, releases MISO, then delivers the received byte with `TRYPUSH`.
A full receive queue drops the new byte and sets overflow without blocking release.
`SAFE` is reached after release and delivery, or after an aborted selection.

## Verification and reproduction

Run with Python and the local open-source Icarus installation:

```powershell
.\.local-tools\oss-cad-suite\lib\python3.exe run-spi-peripheral.py --out build/spi-peripheral-fresh
```

Use a fresh output directory. The runner records hashes of all source inputs and
compiled simulations, saves native compile/simulation logs, and rejects source
changes during the run. `--quick` reduces the byte and phase matrix. This invokes
the actual programmable two-channel top, private storage, loader and runtime.
Images enter through the **development loader**, not the host SPI front end or
Python SPI client. The external controller checks pins directly; it does not use
the sequencer model to predict results.

Current full-run result: **PASS, 12 variants and three detected mutants**, with
source inputs unchanged. Its output is
`build/spi-peripheral-exact-phase-v2-20261006/result.json`. The exhaustive variant
completed 281 transactions, 16 aborts, 280 received bytes and 1,321 peer UART frames.
The [source manifest](../../archive/docs/spi-peripheral-sources.sha256) pins the reviewed inputs.

The matrix exercises:

- Every MOSI byte value at 32 system clocks per SCLK half-period, latch storage.
- Ten evenly spaced external phases at 16 system clocks per half-period, latch
  storage, eight data patterns each; one DFF control at the same period.
- Sixteen partial-transfer aborts per variant, after zero through seven bits
  with SCLK held low or high; no partial receive delivery and successful recovery.
- Four queued bytes, a fifth dropped byte, sticky overflow and ordered draining.
- Replacement deferred during selection, then promoted after both an aborted
  selection and a fully completed transaction; subsequent replies change.
- A stopped-clock transaction with a pending replacement that expires after a
  64-system-clock deadline, holding the old bank invalid, then local reset/reload.
- A UART peer that continues decoding correct bytes through these operations.
  This test does not compare peer start spacing against a no-swap baseline.
- MISO ownership, high-phase stability, release within 16 system clocks after CS
  rises, and released/deselected pins at capture.
- Three deliberately broken programs: wrong reply, missing abort checks, and
  driving MISO while deselected. Each must fail its intended wire assertion.

The initial full run in `build/spi-peripheral-20261006` passed, but phase 9 in that
driver sometimes extended an intended half-period by one system clock. The new
driver places all ten offsets inside a clock interval and checks the stimulus
half-period explicitly. The first corrective attempt is retained under
`build/spi-peripheral-exact-phase-20261006`; it failed because real-number equality
was unsuitable for checking decimal timestamps. Integer-picosecond comparisons
replace that check. Do not use the earlier pass as exact phase-9 rate evidence.

## Limits and next acceptance

At the candidate 10 MHz system clock, 16 clocks per half-period correspond to
**312.5 kHz SPI**. This is a tested simulation operating point, not a measured
maximum, guaranteed arbitrary-phase limit, physical timing result or board rate.
The controller provides CS setup and idle gaps; this does not establish arbitrary
back-to-back transactions. After deselection, the fixture allows 16 clocks for
release plus a further half-period before the next selection.

MISO release is software-delayed. On watchdog ERROR the architecture deliberately
holds the previous pin value and output enable. A shared SPI bus therefore needs
external CS-qualified MISO output gating; this program alone is not a safe drop-in
shared-bus peripheral. Local reset releases MISO in the tested recovery path.
The fixed reply has no TX queue and consequently no TX-starvation behavior to test.

Claude's next independent acceptance should cover the pin contract, asynchronous
phase/duty-cycle and rate limits, aborts near the eighth edge, completed/aborted
swap boundaries, overflow and ERROR output ownership. Retain the 31-word fit
constraint when evaluating a useful addressed-register personality. The existing
Python-to-SPI integration and this device-side program were initially separate
evidence. The later [device/client scenario](gpt-spi-device-client-handoff.md) now
passes through the actual Python client and host SPI front end, with peer start
spacing checked against a baseline. Connecting to a board remains work.

## USB sequencing

Native USB emulation has no committed implementation date. A later feasibility
study must account for its electrical interface, packet encoding, CRC and device
enumeration, as specified by the [USB 2.0 specification](https://www.usb.org/document-library/usb-20-specification).
At 1.5 Mb/s low speed, the current 10 MHz target allows only about 6.7 system clocks
per bit, making the current instruction-driven SPI technique an unsuitable direct
substitute. Complete CMOS5L closure, independent SPI-device acceptance and the
board demonstration first. A USB-to-SPI adapter can provide PC connectivity much
earlier; it does not make the programmable engine a USB device emulator.
