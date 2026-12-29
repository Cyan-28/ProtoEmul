# Back-to-back UART RX and overflow reporting

26 September 2026. The [streaming RX program](../../programs/uart_rx_stream_8n1_proto.asm)
receives consecutive 8N1 frames with one stop bit and no additional inter-frame
idle. It uses **12 instruction words** and runs alongside the peer's uploaded TX
program. The original paced RX program remains available with blocking delivery.

This extends the provisional ISA by one generic instruction. It does not select
a memory-depth branch, provide full-duplex operation within one channel, implement
the host SPI interface, or establish physical timing/area feasibility.

## Changes and contract

`TRYPUSH`, encoding **c001**, offers the low accumulator byte to the RX FIFO once.
With execution enabled and permitted, it retires whether or not the FIFO accepts
the byte. Successful acceptance enqueues exactly once; failed acceptance drops
that byte without changing the queue. The accumulator is unchanged. Existing
`PUSH` at c000 continues to block until acceptance. Other cxxx words remain illegal.

The sequencer exposes `push_drop_o` on a retiring, unsuccessful TRYPUSH and sets
`push_overflow_o` at that edge. The overflow bit remains set across later accepted
pushes and idle cycles. Local reset or activation initialization clears it, so it
describes the current execution epoch rather than lifetime loss. A disabled,
inactive, trapped, captured or timed-out instruction does not retire and cannot
report a drop. A host pop on the same edge can make space in a full FIFO; the
replacement byte is then accepted with no drop.

The development top exposes per-channel `rx_drop_o` and `rx_overflow_o`. These are
synchronous observation ports for integration, not an implemented SPI status
register or interrupt interface. There is no drop counter in hardware, and these
flags do not report framing failures or traffic lost during reset/replacement.
In this assembled channel an execution-permitted failed push means no FIFO space;
the isolated sequencer model simply treats a missing supplied acceptance as failure.

The streaming program differs from paced RX in two words: TRYPUSH replaces PUSH,
and its success path jumps to SAFE/WAITPIN instead of repeating idle qualification.
It still validates start and stop samples in software. Bad framing branches back
to ten-period idle qualification, without delivering a byte. A sustained break
keeps it there. Recovery requires at least `11*B` clocks of idle high.

Configuration remains width 16, LSB first, count 10, bit period `B >= 32`, first
delay `floor(B/2)`. Keep execution enabled during continuous traffic. Tests use
exact B=32 and B=37 clocks, including every byte value. Frequency mismatch,
arbitrary jitter, other baud ratios and parity are not characterized. Shorter B
may leave insufficient software time before the next start. The first start
after reset or activation still requires the idle qualification gap.

On a valid frame, software samples stop, validates framing and attempts FIFO
delivery before declaring SAFE. That declaration may precede the remote end of
the physical stop-bit interval: this receive-only channel is not driving a bus
transaction, and the received byte is already handled. A replacement discards
subsequent unqualified stream traffic until the new image sees its required idle
gap. Tests quiesce the sender after the in-flight frame for replacement; they do
not claim lossless reception across arbitrary image changes.

Disabling execution around start detection can miss a frame, and arbitrary
pause/resume during a stream is not supported. One directed test pauses at
TRYPUSH with no following frame, verifying that only resumption can report the
failed attempt. The existing autonomous-runtime tests still cover completion of
an already launched transfer while execution is disabled.

## Reproduce

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File ./run-programmable-rx.ps1 -Stream -Mutations
powershell -NoProfile -ExecutionPolicy Bypass -File ./run-programmable-rx.ps1 -Mutations
powershell -NoProfile -ExecutionPolicy Bypass -File ./run-programmable-proto.ps1 -Mutations
powershell -NoProfile -ExecutionPolicy Bypass -File ./run-seq-model.ps1 -Mutations
```

The shared RX runner selects the streaming program and scenario with `-Stream`,
and saves separate artifacts in `build/programmable-rx-stream/`. It uses Python,
Icarus Verilog and Yosys, with the same isolated tool paths as the paced runner.
The input driver emits all frames in a burst directly, without a per-frame
handshake or extra idle cycle. Each bit, including stop, lasts exactly B clocks.
Expected bytes and overflow acceptance come from the stimulus and host schedule,
not the DUT's shift register, drop signal or GPT execution model. A separate wire
decoder continues to check every acknowledged peer TX byte.

Source identity: [streaming-rx-sources.sha256](../../archive/docs/streaming-rx-sources.sha256).

## Developer evidence

Each storage variant receives **566 expected bytes**, including two uninterrupted
256-byte bursts at B=32/37, while independently decoding peer TX traffic. Tests
also cover:

- A full four-byte RX FIFO followed by four more frames: four resident bytes
  survive in order, four complete new bytes drop, and the receiver stays ready.
- Immediate reception after the host drains that FIFO, with overflow still set.
- A full-FIFO host pop coincident with TRYPUSH: both operations succeed without
  a false drop or duplicated byte.
- A disabled failed attempt followed by resumption: exactly one drop on retirement.
- False start, bad stop, sustained break and idle-gap recovery.
- Mid-frame baud replacement preserving the completed old byte, clearing the old
  overflow status on initialization, and maintaining peer progress.
- Independent local reset during sampling, followed by reload and stream recovery.

The total expected drops are **five** per variant; the count is a testbench
observation checked against the fixed host/input schedule. There is no hardware
loss counter. The runner also performs Yosys hierarchy, connectivity, latch
expectation and zero-combinational-loop checks for all three storage variants.

| Storage | Streaming checks | Received bytes | Decoded peer frames | Expected drops |
|---|---:|---:|---:|---:|
| 32-word latch | 617,195 | 566 | 1,531 | 5 |
| 16-word latch | 617,035 | 566 | 1,531 | 5 |
| 16-word DFF | 617,035 | 566 | 1,531 | 5 |

Three streaming mutations target blocking TRYPUSH, reporting successful pushes
as drops, and a non-sticky overflow flag. All three fail their designated assertions;
compilation/tool errors do not count. Paced RX and its five mutations, TX and its
two mutations, and the model's three mutations all pass their regression checks.

The executable model now includes TRYPUSH/drop/sticky state. Trace schema 3 packs
88 input bits and 71 output bits into the existing 96-bit line format. Eleven
software tests and six traces total 49,152 cycles / 98,304 output comparisons;
every trace retires all eighteen operation classes. The total-decode RTL test
still checks every 16-bit word at both depths. Five assembler tests cover old and
new programs and operand validation.

These are GPT developer checks. No independent acceptance proof, new mapped area,
FPGA fit, physical UART run or target-process feasibility result is claimed.

## Claude handoff

Production changes are confined to the prototype sequencer and programmable top;
the channel/FIFO/guard implementations are unchanged in this extension. Please
independently verify TRYPUSH legality, acceptance versus retirement, full-FIFO
simultaneous pop/push, drop suppression on capture/timeout, sticky-state lifetime
and cross-channel status isolation. Keep protocol expectations independent of
the GPT model. Re-run dependent proofs and include the status path in new top-level
mapping; historical source hashes do not establish the new revision.

Streaming RX and TX each fit separately in 12 words. Combined/full-duplex UART,
SPI and I2C program fit and the physical gates remain open. The next protocol work
is to exercise the same generic datapath with SPI and identify its minimal missing
control/routing operations. Host framing/status access and board-specific evidence
remain necessary before a complete hardware demonstration.
