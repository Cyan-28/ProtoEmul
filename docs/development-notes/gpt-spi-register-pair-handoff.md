# Two-register SPI device: stable ID, replaceable status

6 October 2026. GPT implementation and integration; independent acceptance is Claude's.

## Result and use case

The [31-word program](../../programs/spi_register_pair_proto.asm) accepts a command
byte and returns a selected register in the following byte under the same CS
assertion. Register 0 returns ID `a5`; register 1 returns synthetic status `5a`.
A replacement image changes status to `e1` while preserving the ID. This supplies
a concrete firmware-test scenario: change a peripheral's reported status at a
transaction boundary while the diagnostic UART continues.

This is a small synthetic read-only device, not a model of a named commercial
sensor. Both values are constants in the loaded image. There are no bus writes,
live sensor measurements, arbitrary register addresses or host-serviced responses.

**PASS:** 12 native variants, three detected program mutants, the Python-host
demo and its wrong-register control. All input sources stayed unchanged.
Evidence: `build/spi-register-pair-full-20261006/result.json` and
`host/summary.json`; the [source manifest](../../archive/docs/spi-register-pair-sources.sha256)
pins the reviewed inputs. The exhaustive variant completes 295 reads, 32 aborts
and 2,643 decoded UART peer frames. The host demo completes three image uploads,
seven register reads and three UART frames; its two start intervals both measure
450,660 simulation ns. The preceding five-variant smoke run is retained separately.

## Wire contract

Mode 0, MSB first, exactly two bytes per selection:

| Request | MOSI bytes | MISO before swap | MISO after swap |
|---|---|---|---|
| Read ID | `00 ff` | `00 a5` | `00 a5` |
| Read status | `01 ff` | `00 5a` | `00 e1` |

Only command bit 0 is decoded. Bits 7:1 are ignored, so all even selectors alias
ID and all odd selectors alias status. The second MOSI byte is ignored. MISO is
zero during the command byte. After the response, extra clocks do not start
another request: CS must rise before the next command. The last response bit is
held until that release is processed.

| Local pin | Direction |
|---|---|
| 0 | MOSI input |
| 1 | SCLK input |
| 2 | **Open-drain MISO: external pull-up required** |
| 3 | Active-low CS input |

This is a separate electrical profile from the earlier push-pull fixed-byte
program. Simulation uses an ideal pull-up; it does not model pull-up resistance,
load capacitance, edge rise time or receiver thresholds. Board selection and
electrical validation remain necessary. ERROR holds the current output enable,
including a low MISO driver; a shared bus still needs external CS-qualified
output gating. Local reset releases the affected channel's driver.

## Why it fits

The existing `ODBIT` instruction emits an accumulator bit as open-drain output in
one word. A marker initialized at accumulator bit 8 reaches bit 16 after the
eight command samples. The program then chooses one of two reply constants and
continues the same 16-bit loop. That load clears the marker, preventing decoding
again during the response byte. Existing CS/SCLK polling handles aborts during
either byte, including a stopped external clock with CS released.

There is no FIFO traffic in this personality. It handles reads autonomously and
marks SAFE after the selected transfer completes or aborts and MISO is released.
The supplied program is **31/32 words** and is rejected at depth 16. Production
RTL, ISA and host commands are unchanged.

The straightforward push-pull expansion replaces one `ODBIT` with four
branch/pin-write instructions, giving **34 words**, which the assembler rejects.
The candidate and counted result are retained in `build/spi-register-fit-20261006`.
That is a measured limit of this implementation, not proof that no other
push-pull implementation can fit. Keep this tradeoff visible when judging
programmability; an ISA extension has not been silently added to make it fit.

## Tests and reproduction

```powershell
.\.local-tools\oss-cad-suite\lib\python3.exe run-spi-register-pair.py --out build/spi-register-pair-fresh
```

Use a fresh output directory. `--quick` reduces the native byte/phase matrix but
still runs the host demonstration. The runner pins input sources, compiler/runtime
and simulation hashes, saves invocations and logs, and requires unchanged inputs.

The native Icarus bench uses the actual two-channel programmable RTL and loader:

- All 256 selectors and a bijective sweep of ignored second-byte values at 32
  system clocks per SCLK half-period, with latch storage.
- Ten external phases at 24 clocks per half-period, eight selectors per phase;
  one DFF control at the same period. The bench checks actual half-period duration.
- CS aborts after every partial length, zero through fifteen bits, with SCLK
  stopped high and low; subsequent ID/status reads recover correctly.
- Four extra clocks after a completed status read; a new command requires CS.
- Replacement after a completed read and an aborted read; the old response
  finishes before the replacement status is observed.
- Stopped-clock watchdog expiry, old pointer held invalid, ERROR holding MISO
  despite CS release, then local reset/reload and both registers readable again.
- No driven-high MISO, no MOSI/SCLK/CS ownership violations, MISO stability during
  SCLK high, release within 16 clocks of deselection, and no host RX delivery.
- A continuously supplied UART peer with independently decoded wire bytes.
  This native bench does not compare frame spacing with a no-swap baseline.
- Three faulty images: inverted register selection, removed abort branches,
  and actively driven-high MISO. Each must fail its intended assertion.

The [Python-host demonstration](../../tools/host/run_spi_register_demo.py) separately
uses the existing `SpiClient`, real host SPI pins and RTL front end. It uploads
three images, checks seven completed reads including a pending-swap transaction,
then checks stable ID and changed status, including selector aliases `fe`/`ff`.
The host RX remains empty. Three UART frames must decode; the two start intervals
must agree, and the observed swap must overlap a frame. This is not an independent
no-swap baseline comparison. A wrong-register image must also fail this host demo.
Device SCLK pauses while host commands execute; this is not its rate test.

At the candidate 10 MHz system clock, the 24-clock half-period corresponds to
about **208.3 kHz SPI**. It is a simulation operating point with ideal pull-up,
not a measured maximum or board guarantee. Allow the tested CS setup interval
and deselection gap (16 clocks for release plus one further half-period).

## Next acceptance

Claude should independently check the selector aliases, marker/loop boundary,
read aborts near the eighth and sixteenth edges, duty-cycle/rate limits and the
open-drain electrical assumptions. An arbitrary-phase proof, physical rise-time
validation and board demo are still open. This program adds no RTL area to the
ongoing CMOS5L run; it does not close that run's routing or timing gates.
