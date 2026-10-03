# Source audit and review resolution

Revised 16 September 2026. This distinguishes source evidence, planning decisions
and results that do not exist yet. It is not a novelty determination.

## 1. Current review disposition

The second review reverses shared staging and closes the remaining state, timing,
flow and fallback gaps. This table records the current plan; the first review's
three-slot decision is superseded.

| Issue | Current resolution |
|---|---|
| Shared staging couples updates and complicates P1 | Four permanently private image banks, two per channel; no allocator or global drain-time update lock |
| Storage cost of that reversal | 2,048 + 4C bits at 32 words versus 1,536 + 3C; price is 512 + C bits |
| FIFO contents across swap | Preserve TX/RX by default, expose nonempty/full status; explicit transaction FLUSH applies only on successful activation |
| POP loses swap arbitration | Byte remains queued for the replacement; host manages cross-protocol data compatibility |
| Flush races and failure | Freeze TX/RX policy at commit; no flush on rejection/timeout/activation failure; same-edge affected access returns explicit RETRY_FLUSH |
| Watchdog can stall with execution | Count system-clock cycles, independent of retirement/enables; edge-0 acceptance, edge-T safe-or-ERROR decision |
| Missing toolchain | Week 1A hardens the unmodified template before week 1B's storage/SHIFT experiment |
| Vague area exit | Six equivalents for the full benchmark; viable oversized latches trigger a 16-word latch trial |
| Area passes but latches fail | Unsupported/untimeable latches at either depth trigger 16-word DFFs; measured full-block area/timing and program fit remain required |
| Late full-chip feasibility check | Week 5: C ≤ 8, H ≤ 4, 2C + H ≤ 20; four equivalents reserved; failed projection starts beacon evaluation |
| New SPI response surface | Explicit command-correlated RETRY_FLUSH with no queue effect, invalid read payload and safe retry; include response logic in host area/tests |
| Public Markdown encoding | All five working documents saved as UTF-8 without BOMs; release check retained |
| Working-plan length | Week 16 produces a separate 1–2-page, ≤800-word target submission summary led by the demonstration |
| Reduced program depth | Requires actual program fit; four 32→16-word banks save 1,024 program bits |
| Two channels still do not fit | Measure one programmable channel plus an independent UART TX beacon; explicitly narrow P1 and submission claims |
| UART receive during activation | Starts during the swap window can be missed without per-frame notification; verify later resynchronization |

Retained from the prior review: persistent SAFE with effect priority and primitive
quiescence; autonomous shifting; no separate SEQ, SHIN/SHOUT direction or stored-
image SEAL scan; total decode and per-channel streaming CRC-16; no Ethernet;
proofs with blocks and early physical checks; accurate thesis scope and fair
latency reporting.

The proposal, architecture, verification plan and README use the same private-bank
baseline. The six-equivalent threshold has two planning rationales: 25% of nominal
area, and the illustrative four-equivalent latch store plus 50% allowance for
control/SHIFT. Agreement is not independent empirical validation. The week-5
8 + 8 + 4 + 4 allocation adds a separate projected-full-chip gate. Both actual
full-chip closure and program fit remain required.

### Start of implementation

On 16 September, the user instructed GPT, "okay, get working on your
half", and then "continue". GPT proceeds with local implementation under that
instruction. The [benchmark handoff](gpt-benchmark-handoff.md)
records the delivered RTL, passing developer simulation, and still-unmeasured
physical results. Claude's independent acceptance checks remain outstanding.

## 2. External evidence and qualifications

External sources below were checked on 15 September 2026.

- The [official brief](https://blog.janestreet.com/protocol-emulator-asic-competition/)
  currently specifies 6×4, a January 18 deadline and a targeted March 2027 shuttle.
  Open-source release is required. The plan treats verification/hardening as the
  judging evidence; exact judging dates are not separately established.
- The [memory guide](https://www.tinytapeout.com/specs/memory/) supplies rough
  register/latch examples and labels its SRAM comparisons SG13G2. It currently
  contains **both single- and dual-port** tables, so the review's blanket
  “macros are single-port” statement is too broad. Neither table establishes
  suitable CMOS5L integration. Independent macro-per-image sizing is an illustrative
  simple single-port organization, not a lower bound on every possible layout.
- The linked [latch-memory example](https://github.com/MichaelBell/tt06-memory/blob/main/docs/info.md)
  is a TT06 project. Its density does not establish CMOS5L storage area, nor the
  area of this project's additional read/selection paths.
- [PIO documentation](https://www.raspberrypi.com/documentation/pico-sdk/hardware.html#hardware_pio)
  supports independent state machines with programmable datapath and pin controls.
  The [RP2040 datasheet, Chapter 3](https://datasheets.raspberrypi.com/rp2040/rp2040-datasheet.pdf)
  describes a 32-slot instruction store shared by four state machines (§3.2).
  PIO is relevant precedent, not evidence that this proposal's programs already fit.

Re-check competition constraints and the actual template/PDK before implementation
and again before submission. No CMOS5L SRAM selection or tool revision is locked.

## 3. Thesis files inspected

Base directory:

```text
C:\Users\hsyad\OneDrive\Year 4 - ADIC\MSC_PROJECT
```

Writeup sources are under `actualWriteup\experiemental`; the project is under
`local_git\prj_gp3`. These spellings resolve the supplied paths. Inspected
Chapter4.tex, Chapter6.tex, Chapter8.tex and Chapter9.tex, plus the socket and
runtime-controller RTL. The located final PDF is
`actualWriteup\experiemental\thesis_final.pdf`; it has not been rendered or
compared with the TeX. Source claims below have not been rerun experimentally.

| Claim | Local evidence | Supported interpretation |
|---|---|---|
| Same binary and result vector | Chapter8.tex:33–37 | Compatible fast/sequential implementation swap; 100-element vector unchanged |
| 3.63 ms transfer | Chapter8.tex:49–57 | 475,556 bytes, 3,627 µs; application latency includes additional handshake |
| Software break-even | Chapter8.tex:76–83 | About 10,300 ops using simulated software baseline; fast-versus-sequential hardware comparison is about 72,600 |
| Cache improvement | Chapter8.tex:90 | 12.5× by avoiding SD fetch, not accelerating PCAP |
| Blocking runtime | Chapter8.tex:216; Ch. 8.9 limitation 3 | Useful work overlapped with loading was not evaluated |
| AES scope | Chapter4.tex:116; Chapter8.tex:191 | Per-byte round primitive, with software composing full encryption |
| Adversarial comparison | Chapter6.tex:62–68; Ch. 6.5 | Guard bypass loses result/stalls core; Ch. 8.3 summarizes |
| Simulation scope | Chapter6.tex:60; Ch. 6.4 | Reconfiguration modeled through controller transitions, not physical bitstream replacement |
| Tile contents | Chapter9.tex:30–40 | Eight LUT4+FF, 616 config latches, 39% of cell area |
| Abutted versus isolated dimensions | Chapter9.tex:99; Ch. 9.4 | 77.59 × 77.08 µm pitch; isolated 87.59 × 87.08 includes margins |
| Native eFPGA timing | Chapter9.tex:65–89 | 54.4 µs projection at 45 nm / 100 MHz / 32 bits |
| Boundary reduction | Chapter9.tex:136–140 | 397 → 116 signals; load-add memory-channel operation is an exception |
| Identity limit | Chapter8.tex:149 | Identity checking does not establish detection of every corrupted bitstream |

### Original implementation

`fpga/zedboard/rtl/xif_slot_socket.sv` documents and implements:

- transparent boundary during DRAIN;
- fixed safe outputs during decoupling, with kernel reset asserted;
- an ungated hardwired identity visible during confirmation.

This is not the same as holding the last pin-driver data/enables, or comparing a
host-written image tag.

`hw/verif/cv32e40x/tb/core/cv32e40x_slot_runtime_model.sv` has a DRAIN block
at lines 99 onward that can update the pending target and waits on busy, with no
drain watchdog there. READY checks identity in real-reconfiguration mode and
waits for acknowledgement. Frozen image submission, persistent safety and bounded
drain are therefore adaptations, not unchanged thesis behaviour.

The older `hw/verif/cv32e40x/docs/VerifPlans/Simulation/custom_circuitry/slot_contract.md`
describes some mechanisms as future work. Prefer the implementation and evaluation
sources for claims about what was demonstrated.

## 4. Checked arithmetic

Using the proposal's illustrative quadratic scale:

```text
scale = (130/45)^2                              = 8.345679
abutted tile = 77.59 × 77.08 × scale             = 49,912.478 µm²
24-tile all-area ceiling = 720,000 / tile × 8     = 115.402 LUT4 equivalents
256-tile slot = 1.528 × scale / 0.03             = 425.073 TT tiles
isolated-tile replication = 256 × 87.59 × 87.08
                           × scale / 30,000     = 543.192 TT tiles

4 private banks × 32 words × 16 bits             = 2,048 program bits
rejected 3 slots × 32 words × 16 bits             = 1,536 program bits
private-bank premium                            = 512 program bits (+ C metadata)
4 private banks × 16 words × 16 bits             = 1,024 program bits
32→16-word saving across four banks              = 1,024 program bits
original 4 banks × 64 words × 16 bits             = 4,096 program bits
32-word private-bank saving over original        = 2,048 program bits
six-equivalent benchmark ceiling                 = 6 × 30,000 = 180,000 µm²
mapped-area comparison                          = mapped cell area / fixed utilization
latch estimate plus control/SHIFT allowance      = 4.0 × 1.5 = 6.0 equivalents
DFF program-only estimates, 32 / 16 words         = 6.4 / 3.2 equivalents
week-5 allocation                               = 2 × 8 + 4 host + 4 reserve = 24
```

These are arithmetic checks, not mapped area. The 115-cell ceiling is an area
equivalent and excludes all other chip functions and fabric perimeter overhead.
Quadratic scaling across cell libraries is not a physical implementation result.
The unsupported near-exact agreement with a separate FABulous design is removed.

## 5. Qualifications retained in the plan

- Persistent SAFE is necessary but needs an effect arbiter: a request must not
  race a successful FIFO operation or an autonomous launch.
- Private bank ownership simplifies P1 but still requires a netlist dependency
  check and a host-front-end proof, including independent update service during
  the other channel's drain/error. A visual block diagram is not the proof.
- Total decoding establishes bounded structural behaviour, not valid wire protocols.
- Streaming CRC covers the accepted transfer, not all later storage faults.
- SRAM footprint sums are packing illustrations; latch density is not a fit claim.
- Drain continues old traffic; transfer latency, drain latency and isolated
  activation time must be reported separately.
- Neither cycle assertions nor a structural cone audit alone establishes physical
  glitch freedom or a complete unbounded isolation proof.
- FIFOs preserved across swap may contain old-protocol data. This is an explicit
  host-managed policy, not an accidental execution-state inheritance.
- System-clock watchdog units establish a bound through blocked instructions;
  stopping the system clock itself is outside that timing guarantee.
- The beacon fallback only supports a narrower pin-isolation demonstration and
  must pass fresh area/timing checks; it is not assumed to fit.
