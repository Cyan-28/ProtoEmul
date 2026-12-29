# Programmable UART receive prototype

26 September 2026. The uploaded [12-word RX program](../../programs/uart_rx_8n1_proto.asm)
now receives paced 8N1 frames through the real private image store, sequencer,
timer, shift register and RX FIFO. The peer simultaneously executes the existing
TX program. This is a provisional receive implementation and program-fit result.
It does not freeze the ISA, choose memory depth or establish ASIC feasibility.

Follow-up: [streaming RX](gpt-streaming-rx-handoff.md) now supplies a separate
back-to-back program using TRYPUSH. This document retains the paced program's
blocking-delivery contract and original evidence; the shared runner selects
streaming behavior only with `-Stream`.

## Behavior and limits

The program releases local pin 0, requires ten full bit periods of consecutive
synchronized idle high, declares SAFE, and waits for low. It then launches ten
samples: start, eight data bits, stop. A 16-bit LSB-first shift register places
start at bit 6, payload at bits 14:7 and stop at bit 15. Software rejects a high
start or low stop, shifts the payload down seven positions and pushes its low
byte into the RX FIFO. Invalid framing returns to idle qualification.

**This version requires paced input.** With bit period `B`, use `B >= 32`,
configuration width 16, LSB first, count 10 and first delay `floor(B/2)`.
The sender must provide at least `11*B` clocks of idle high between frames and
after reset, activation or an error. That includes the software overhead before
the ten-period qualification. Tests use exact periods 32 and 37; baud mismatch,
input jitter and other clock ratios are not characterized. Back-to-back frames,
parity, continuous reception and full-duplex programs are not supported here.

The input passes through the existing two-flop synchronizer. The low-level wait
retires before RXFER launches, so start sampling follows the physical edge by
the synchronizer/instruction delay plus the configured half-period. B>=32 gives
room for this delay in the tested cases; this is not a measured baud-error bound.

PUSH blocks if the RX FIFO is full, preserving PC and accumulator. A same-edge
host pop can admit the waiting byte. Further frames cannot be accepted while
blocked; after draining, the sender must supply another idle gap. There is no new
framing/overrun status register. Malformed frames are silently discarded by this
program. Applications must obey pacing rather than rely on a lossless stream.

Once accepted, RXFER continues with execution enable low. Software waits until
enabled again to validate and deliver the result. Disabling before start detection
can miss a frame; quiesce the sender and reset/reload or resume from a known
qualified idle state before sending again. No lossless enable-transition claim
is made. Local reset discards the in-flight local byte and clears local queues.

## Generic instruction extension

Existing TX encodings and programs are unchanged. Every instruction is still one
16-bit word; reserved combinations trap. Branch targets must fit the bank.

| Encoding | Assembly | Meaning |
|---|---|---|
| `a000..a03f` | `RXFER count` | Launch the same timer/CNT/SHIFT operation, suppressing autonomous pin writes; count zero uses configuration |
| `b000` | `READRX` | Copy all 32 RX shift bits into accumulator once runtime is inactive |
| `b100..b107` | `WAITPIN pin,level` | Wait for ready synchronized local input; bits 1:0 select pin, bit 2 selects level |
| `b400 + (N<<3) + (level<<2) + pin` | `QUALIFY pin,level,N` | Require a matching level spanning N complete configured periods, N=1..127 |
| `c000` | `PUSH` | Offer accumulator low byte to RX FIFO; retire only on acceptance |
| `d000 + (bit<<6) + (level<<5) + target` | `JBIT bit,level,target` | Branch if the selected accumulator bit matches; otherwise advance |
| `e000..e01f` | `SHR count` | Logical right shift of the 32-bit accumulator |

QUALIFY uses a 16-bit tick counter and a seven-bit period counter. The first
matching observation begins qualification; retirement needs N complete periods
after it. A mismatch, input-not-ready, disabled execution, inactive image, reset
or initialization clears qualification. Zero configured period never qualifies.
The counter saturates at the requested period count. Timing may progress while
the execution grant is vetoed, but PC retirement still requires that grant.
Configuration is stable within an active image; changing it mid-instruction is
outside the interface contract. These counters are internal observations, not
guard-visible instruction effects or a source of pin updates.

READRX observes the latest completed shift contents; a subsequent launch clears
that shift register. Software must copy or use the old value before relaunching.
RXFER does not automatically release a previously driven pin: the RX program's
initial PIN instruction supplies that explicit operation. There is no UART opcode,
frame state machine or automatic framing decision in the new hardware.

## Interface changes

`pe_channel` adds synchronized `input_levels_o`, `receive_only_i`, and parameter
`ALLOW_RX_ONLY` (default 0). With the default, the new input is ignored and legacy
transfers retain TX behavior. The programmable top opts in. Mode is captured only
on accepted launch and cleared on initialization/reset. Receive-only events still
advance DIV/CNT/SHIFT and go through the guard; only the pin-bank write is masked.
No new autonomous write can drive the RX pin. Explicit PIN instructions remain
available, with the existing collision rule.

The GPT-owned event fixture ties receive-only low. Claude's older named-port
instances can also tie it low; an omitted port is ignored with ALLOW_RX_ONLY=0.
The sequencer's added receive/grant/input/period ports must be driven when testing
the new instructions. Production files changed are `pe_channel.v`,
`pe_seq_proto.v` and `pe_programmable_proto.v`; dependent proofs and area results
need rerunning. The original fixed storage benchmark and fixed UART demos are
unchanged.

## Reproduction

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File ./run-programmable-rx.ps1 -Mutations
powershell -NoProfile -ExecutionPolicy Bypass -File ./run-programmable-proto.ps1 -Mutations
powershell -NoProfile -ExecutionPolicy Bypass -File ./run-seq-model.ps1 -Mutations

# Assembly example, using a Python interpreter on PATH:
python tools/assembler/proto_asm.py programs/uart_rx_8n1_proto.asm `
  --out-dir build/programmable-rx/example --depth 16 `
  --channel 0 --bank 1 --tag 0x201 --period 32 --first-delay 16 --count 10
```

The RX runner uses Python for image generation, Icarus for simulation and Yosys
for structural checks, with isolated tool paths. It emits exact commands as
generated Yosys scripts and saves logs under `build/programmable-rx/`.
The image generator loads the real assembler output, including CRC-covered
configuration. The serial stimulus derives expected bytes directly from the
requested input bytes; it does not use the execution model or private SHIFT data
as its payload oracle. The peer decoder samples its output wire independently.

Source identity: [programmable-rx-sources.sha256](../../archive/docs/programmable-rx-sources.sha256).
Existing manifests referencing changed GPT sources are refreshed too; this does
not turn a historical proof/area report into evidence for the new revision.

## Developer evidence

| Storage variant | Checks | Received bytes | Decoded peer TX frames |
|---|---:|---:|---:|
| 32-word latch | 1,169,361 | 521 | 2,920 |
| 16-word latch | 1,168,803 | 521 | 2,919 |
| 16-word DFF | 1,168,803 | 521 | 2,919 |

Each variant checks all 256 values at B=32 and B=37, exact sample cadence/count,
no RX pin drive, interrupted qualification, false start, bad stop, a paused
sequencer, a full FIFO with one blocked byte, live baud replacement mid-frame,
and local reset while receiving. Commit drains the old frame, delivers its byte
and captures after qualification at SAFE; peer traffic continues throughout.
These are simulation checks, not a whole-chip proof or board observation.

Five scratch mutations compile and fail targeted assertions: driving pins during
RX, wrong payload extraction, retiring a blocked PUSH, ignoring framing branches,
and skipping idle qualification. Tool errors do not count as mutation detection.

The expanded model passes ten Python tests and 49,152 RTL-comparison cycles
(98,304 pre/post-edge comparisons), with all seventeen operation classes retired
in each trace. Its three existing mutations are still detected. Trace schema 2
uses 88 input bits and 69 output bits in the same 96-bit line format.

All 65,536 words are checked at each depth by the RTL decoder test. Four assembler
tests pass. The original TX integration and its two mutants still pass, as do
the existing channel and synchronized-input/configured-image tests. Yosys checks
all three variants for hierarchy, driven nets and zero combinational loops;
latches are required for latch variants and forbidden for DFF variants. No new
FPGA fit, ASIC mapping, latch timing proof or physical UART result is claimed.

## Claude handoff and next implementation

Please independently verify the new encoding space, qualification boundaries,
receive-only pin ownership and PUSH versus capture/timeout/full-FIFO races.
Extend program-execution lifecycle checks to this source revision. Keep expected
wire traces independent of GPT's model and distinguish paced receive coverage
from continuous UART acceptance.

Remeasure the full programmable top. The qualifier counters, input selection,
receive-copy path, right shifter, conditional branch and pin-mode state change the
area measured in the previous section 4r report. Both supplied TX and paced RX
programs fit separately in 12 words; continuous RX, combined RX/TX, SPI and I2C
program fit remain unresolved. The wrong-library estimate and open latch timing
still cannot select a storage branch.

Next: define continuous receive/recovery and overflow reporting, then implement
the necessary generic operations and test back-to-back streams. Host SPI framing
and target-process feasibility remain parallel obligations. Board use still needs
confirmed clock, pin and voltage constraints; no board programming was performed.
