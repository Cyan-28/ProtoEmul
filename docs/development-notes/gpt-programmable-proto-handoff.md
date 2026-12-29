# First instruction-driven UART prototype

25 September 2026. Two real sequencers now fetch uploaded words from the private
program banks and drive the existing generic channels. The supplied UART TX
program uses **12 instruction words** at either candidate depth. Simulation loads
and runs it, changes one channel's baud/stop-bit behavior through a new uploaded
program, and keeps the other transmitting.

This is a **provisional instruction-format and program-fit experiment**, authorized
to explore programmability before the final ISA is frozen. It does not select the
16-word area branch or pass the physical feasibility gates. The subsequent
[paced RX extension](gpt-programmable-rx-handoff.md) also fits 12 words;
the [streaming RX extension](gpt-streaming-rx-handoff.md) fits 12 words as well.
Full-duplex UART and I2C program fit remain unestablished.

Follow-up: an [11-word mode-0 SPI program](gpt-programmable-spi-handoff.md) now
provides narrow SPI fit evidence; other SPI modes and I2C remain unestablished.
The [bounded loop extension](gpt-sequencer-loop-handoff.md) subsequently fits
fixed 1..255-byte SPI transactions in 13 words using a private 8-bit counter.

## Implementation

- [pe_seq_proto.v](../../src/prototype/pe_seq_proto.v): six-bit PC, 32-bit accumulator,
  total instruction decoder, handshakes, initialization and local trap state.
- [pe_programmable_proto.v](../../src/prototype/pe_programmable_proto.v): two sequencers,
  real `pe_channel` instances and four private program/configuration banks.
- [proto_asm.py](../../tools/assembler/proto_asm.py): labels, checked operands, bank-size
  validation and explicit TRAP padding; uses the existing development image packer.
- [8N1 program](../../programs/uart_tx_8n1_proto.asm) and
  [8N2 program](../../programs/uart_tx_8n2_proto.asm): generic instructions, with no UART
  opcode or UART-specific hardware controller in the sequencer.

`pe_channel` gains two observation outputs: `safe_accept_o` and
`execution_allowed_o`, connected to its existing activation controller grants.
They let the sequencer use the actual boundary/timeout decision rather than
reconstructing it. Existing event-interface behavior is unchanged. Named-port
instantiations may leave these outputs unconnected. Source manifests referencing
that file are refreshed; prior formal reports need their source identity updated
and dependent checks rerun by Claude before being cited for this revision.

## Experimental encoding and execution

Every instruction is one 16-bit word. PC starts at zero on reset and activation
initialization. Configuration word 0 remains opaque and is **not** interpreted as
an entry address. Its storage/CRC position is retained for compatibility with the
development loader profile; synthesis can remove unused read logic/storage.

| Encoding | Assembly | Effect / retirement |
|---|---|---|
| `0000` | `NOP` | Advance PC |
| `0800..087f` | `ODBIT pin,bit` | Drive local pin low for accumulator zero or release for one; wait for pin grant |
| `1mdo` | `PIN mask,data,oe` | Write local pin mask/data/output enables, push-pull; wait for grant |
| `2000` | `SAFE` | Offer the existing quiescent SAFE declaration; wait for grant |
| `3000` | `POP` | Remove one acknowledged TX FIFO byte into zero-extended accumulator; block when empty |
| `4iii` | `MOVI imm12` | Load zero-extended immediate into accumulator |
| `5iii` | `ORI imm12` | Bitwise OR immediate into accumulator |
| `6000..601f` | `SHL 0..31` | Shift accumulator left, discarding overflow |
| `7000..703f` | `XFER 0..63` | Launch DIV/CNT/SHIFT with accumulator; zero count selects configured count |
| Even `7040..707e` | `PXFER 0..62` | Paired-phase transfer; count is half-cycles, zero selects configured count |
| `8000` | `WAIT` | Advance only when the autonomous runtime is inactive |
| `9000..901f` | `JMP address` | Jump within the selected program-bank depth |
| `a000..a03f` | `RXFER count` | Receive-only transfer; suppress autonomous pin writes |
| `b000` | `READRX` | Copy completed RX shift contents to accumulator |
| `b100..b107` | `WAITPIN pin,level` | Wait for matching ready synchronized input |
| `b108..b10b` | `SAMPLE pin` | Wait for input readiness; replace accumulator with zero-extended synchronized pin level |
| `b110..b113` | `SAMPLESHIFT pin` | Wait for input readiness; shift accumulator left one, append synchronized pin level, discard old bit 31 |
| `b408..b7ff` | `QUALIFY pin,level,N` | Require consecutive input spanning N configured periods |
| `c000` | `PUSH` | Deliver accumulator low byte to RX FIFO; block until accepted |
| `c001` | `TRYPUSH` | Attempt RX delivery once; report overflow if not accepted |
| `d000..d7ff` | `JBIT bit,level,target` | Conditional accumulator-bit branch within bank |
| `e000..e01f` | `SHR count` | Logical right shift |
| `f101..f1ff` | `SETLOOP 1..255` | Replace the private loop counter; advance PC |
| `f200..f21f` | `LOOP address` | Decrement if nonzero; branch iff old count >1, otherwise advance; target must fit bank |
| Other words | `TRAP` assembles as `f000` | No action; enter local sequencer trap |

Reserved bits must be zero for narrow encodings. A branch outside the configured
depth is illegal. Sequential fall-through retains the out-of-range PC in six
bits rather than wrapping into address zero; fetch address is masked to zero,
but no instruction there can execute, and the next allowed edge enters trap.

The [I2C write extension](gpt-i2c-write-handoff.md) defines SAMPLE and its
32-word host-paced write program. SAMPLE needs the ordinary execution grant but
no action grant or idle runtime; it changes only PC and accumulator on retirement.
The [single-byte I2C read experiment](gpt-i2c-read-handoff.md) adds SAMPLESHIFT
with the same readiness/grant rules, accumulating bits rather than replacing
the whole value. No new state or channel ports are added.

Offers are independent of the final execution grant so the guard can arbitrate
them without a combinational loop. PC/accumulator/loop updates require both enable and
the grant. Boundary capture or watchdog expiry prevents old-program retirement
on that edge. Blocking instructions neither advance PC nor repeat accepted effects.
Activation initializes PC, accumulator, loop counter and trap state; the runtime initializes
through the existing channel path. FIFO/pin preservation rules are unchanged.

The trap flag is distinct from lifecycle ERROR. It stops further instruction
actions/retirements; an already-launched autonomous transfer can complete. It
clears only on reset or activation initialization. A trapped unsafe program
cannot synthesize a SAFE boundary: a later accepted commit times out unless a
usable persistent boundary already exists. Final architectural exception handling
and complete configuration validation remain design work. Invalid timing/width
can currently leave XFER blocked, with the normal commit watchdog providing the
bounded update outcome.

The tail still contains startup, first delay, period and count/width/bit order.
XFER uses the selected delay/period/width/order; its optional immediate count is
the only override. Autonomous TX routes to local pin 0 as before. No dynamic
cross-channel routing, edge-wait instruction, arithmetic branch condition or SPI
host protocol is implemented by this prototype. The receive extension defines the
new instructions above, qualification state and captured receive-only pin mode.

## UART program behavior and size

The 8N1 program sets idle high, declares SAFE, waits for a TX byte, shifts it left
one bit and ORs bit 9 high. A 16-bit LSB-first transfer of ten events emits start,
eight data bits and stop. The 8N2 program ORs bits 9 and 10 and uses eleven events.
The replacement therefore changes both a loaded instruction and configuration.

The byte FIFO pop clears the prior SAFE declaration before frame construction.
After emitting the final stop bit, a second one-event transfer of value one holds
the line high for at least another complete bit period. Only then can the program
declare SAFE and loop. No per-bit sequencer loop or separate timer is introduced.

Both programs use 12/16 words (four TRAP padding words) or 12/32 (twenty padding
words). The loader still transfers the entire bank plus the four-word tail, not
only the twelve used instruction words. These are size results for **TX only**;
they say nothing yet about receive programs, other protocols or complete area.

For delay=period=B, the first start edge occurs B clocks after the frame XFER is
accepted; subsequent frame edges are B clocks apart. The interpreter adds idle
clocks between frames for POP/ALU/wait/stop-hold/SAFE/branch instructions. This is
not maximum-throughput back-to-back UART, and the current program does not implement
parity. Continuous clock enable is required for regular software-phase progress;
once a transfer is launched its bit timing continues while the sequencer is paused.

## Reproduce and evidence

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File ./run-programmable-proto.ps1 -Mutations

# Example assembly, with Python available on PATH:
python tools/assembler/proto_asm.py programs/uart_tx_8n1_proto.asm `
  --out-dir build/programmable-proto/example --depth 16 `
  --channel 0 --bank 1 --tag 0x101 --period 434 --count 10
```

The assembler emits source JSON, loader-plan JSON and a simulation `.mem` vector.
These are not SPI bytes or a board-programming file. The runner defaults to the
workspace's Python/Icarus installs and keeps their DLL environments separate.
Sources: [programmable-proto.f](../../flow/programmable-proto.f). Hashes:
[programmable-proto-sources.sha256](../../archive/docs/programmable-proto-sources.sha256).

Three assembler tests pass. The sequencer test covers **all 65,536 binary words**
at each bank depth, plus grants/stalls, accumulator operations, bounds, sticky
trap and initialization: **196,624 checks per depth**.

| Storage | UART integration checks | Decoded frames, channel 0 / 1 |
|---|---:|---:|
| 32-word latch | 86,728 | 396 / 312 |
| 16-word latch | 86,584 | 396 / 312 |
| 16-word DFF | 86,584 | 396 / 312 |

The integration test uses actual host FIFO acknowledgements as its byte oracle
and independent wire start/data/stop sampling. It covers every byte value,
8N1 at B=8/11, a mid-frame commit to 8N2 at B=13 on one channel, continued peer
traffic, queue preservation, and local-reset/reload recovery. The decoder does
not consult private sequencer or SHIFT data for expected bits. Public PC/runtime
signals are used only to schedule directed stalls and assert progress.

Pausing the sequencer mid-frame still produces a complete autonomous frame. A
subsequent unsafe commit with execution disabled expires at exactly 32 system
clocks with no retirement. Sticky local ERROR holds the final pin state while
the peer continues. Reset abandons pending local bytes, then a fresh image boots.

Two mutations are assertion-detected: remove the stop-hold XFER from the assembled
program (with a newly valid CRC), and bypass the guard's retirement grant. They
fail the complete-stop-before-SAFE and capture-vetoes-PC assertions respectively.
No production source is mutated.

Yosys 0.69+150 passes hierarchy, flattened `check -assert` and `scc -expect 0` for
all three variants. Latches are required for latch-bank variants and forbidden for
DFF banks. Scripts/logs are in `build/programmable-proto/structural_*`. Existing
channel and synchronized-input/configured-image regressions also pass following
the additive channel outputs. No FPGA fit or ASIC mapping of this new top is claimed.

## Claude handoff and remaining work

Follow-up: the [executable sequencer model](gpt-sequencer-model-handoff.md) adds
cycle-by-cycle RTL comparison and reviews Claude's subsequent area measurements.

Please independently verify instruction decode/PC bounds and actual program
execution, then extend lifecycle proofs through these real retirements. Check
same-edge capture/timeout versus POP/PIN/XFER and PC changes, bad programs,
independent updates and retained queues. Re-run affected checks against the new
`pe_channel` hash; this handoff contains developer evidence, not independent acceptance.

Map this complete prototype separately from the fixed benchmark, charging both
accumulators, PCs and decoders. Report optimized-away fields and outstanding RX/
host/routing costs. Do not apply the old echo-top FPGA resource/timing figures or
earlier channel area figure to this larger design. The target-process and full-chip
gates remain unresolved, and this instruction format must remain provisional.

Next implementation questions are other required protocol programs, full-duplex
operation and real host
framing. Physical UART evidence still requires verified
board clock/pins and a suitable programming/host path. No board was programmed.
