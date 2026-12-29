# Programmable I2C write-address probe

> **28 December 2026.** Historical record. The program has changed since and now has 32 words. Its
> delays are counted in timer periods, so SDA moves at least 400 ns after SCL falls at 20 and
> 60 MHz, where this version gave 100 ns at 20 MHz ([review finding 5](../review-findings.md)).
> Sizes, depths, the meaning of H and timings below are for the earlier version.

29 September 2026. An uploaded **31-word write-address probe** now performs
START, eight address bits, ACK/NACK and STOP while a peer executes UART TX.
The resolved-bus test exercises clock stretching, backpressure, live replacement
and timeout. Both 32-word latch and DFF variants pass. This is a narrow I2C
prototype, not a complete I2C controller or physical feasibility decision.

## Generic instruction

`ODBIT pin,bit` encodes as `0800 | (bit << 2) | pin`, for local pin 0..3 and
accumulator bit 0..31. Encodings 0800..087f are legal; neighboring reserved
encodings remain traps. It offers exactly one ordinary pin action, with mask
`1 << pin`, data zero and output enable equal to that mask for accumulator zero,
or zero for accumulator one. Thus it drives low or releases. Retirement requires
the pin grant and normal execution permission. It changes neither accumulator
nor loop count. Like PIN, an accepted ODBIT action clears the guard's prior SAFE
declaration. A capture or watchdog veto prevents the write and retirement.
No channel port or pin-bank behavior changes. The additional hardware is
combinational selection of the accumulator bit, local pin mask and output enable;
it adds no architectural state. Its mapped cost has not yet been measured.

## Program and host contract

The [example probe](../../programs/i2c_probe_proto.asm) uses SDA=0 and SCL=1, a fixed 31-word program, and only
open-drain software pin actions. The host supplies an even write-address byte
`address << 1` for an ordinary 7-bit target address 08..77 hexadecimal.
One response byte reports ACK=0 or NACK=1; it can arrive before STOP. Read-address
bytes, reserved addresses and malformed host inputs are outside this program's
contract; the byte FIFO does not validate them for the host.
The program supports clock stretching and waits for STOP/bus-free before SAFE.
It is single-controller only, with no reads, data payloads, repeated START,
arbitration or automatic stuck-bus recovery. GPIO timing is provisional until
the physical clock, pads, pull-ups and target timing have been checked.

Protocol reference: [NXP UM10204](https://www.nxp.com/docs/en/user-guide/UM10204.pdf),
sections on data validity, START/STOP, acknowledgement and clock stretching.

The loaded configuration uses width 8, MSB first, count 1 and
`first_delay = period = H`. Tests use H=8 and H=13 system clocks. QUALIFY waits
for complete high/low intervals on synchronized pins; RXFER 1 samples the ACK
through the existing receive-only runtime. READRX then supplies a zero-extended
0/1 response. All byte shifting and START/STOP sequencing come from instructions;
there is no dedicated I2C state machine in production RTL.

H>=8 is a provisional digital test contract. This is software-timed GPIO:
instruction overhead, input synchronization and target stretching add to H, so
the clock period is not simply 2H. No Standard/Fast-mode speed or electrical
compliance is claimed. Real timing needs the clock frequency, pull-up resistance,
bus capacitance, pad thresholds and target limits.

The program first waits for released SCL and qualified high SDA. Under its
single-controller assumption, no other controller starts a transfer after that
qualification. Once it starts, it waits for actual SCL high during every data,
ACK and STOP phase. An indefinitely held clock can therefore stall indefinitely
unless a replacement is pending: the watchdog belongs to the update mechanism,
not to every protocol transaction. Normal tests keep execution enabled.

An RX-full PUSH stalls with SCL low before STOP. The host must drain responses;
otherwise a pending replacement can time out. SAFE occurs only after STOP and
bus-free qualification. **ACK receipt is not completion:** a target can hold SCL
low during STOP setup after the host already received the ACK. Software needs
channel completion/error observations; their real host-SPI encoding remains open.

Timeout holds local pin data and enables in ERROR. Local reset releases the local
outputs and invalidates local images, but cannot force a target to release its
own driver. The recovery test also releases/resets the simulated target before
reloading. This is not an automatic nine-clock bus-clear implementation.

## Reproduction and results

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File ./run-i2c-probe.ps1 -Mutations
powershell -NoProfile -ExecutionPolicy Bypass -File ./run-seq-model.ps1 -Mutations
powershell -NoProfile -ExecutionPolicy Bypass -File ./run-programmable-proto.ps1 -Mutations
powershell -NoProfile -ExecutionPolicy Bypass -File ./run-programmable-spi.ps1 -Mutations
powershell -NoProfile -ExecutionPolicy Bypass -File ./run-spi-burst.ps1 -Loop -Bytes 4 -Mutations
powershell -NoProfile -ExecutionPolicy Bypass -File ./run-programmable-rx.ps1 -Stream -Mutations
```

The [image generator](../../tools/assembler/generate_i2c_proto.py) produces CRC-valid
images for the real loader, private store and activation path. The
[wire bench](../../src/bench/tb_i2c_probe.sv) resolves separate controller and target
drivers with pull-ups. Its target decodes SDA/SCL independently, varies ACK/NACK
with the observed address and stretches each low phase. Expected TX data comes
from actual host acceptances; the RX scoreboard reads actual FIFO responses.
It does not call the sequencer model or inspect SHIFT state to predict bus data.

| Storage | Checks | Completed probes | Host responses | Peer UART frames | Clocks held low by target after controller release |
|---|---:|---:|---:|---:|---:|
| 32-word latch | 535,118 | 242 | 243 | 995 | 49,586 |
| 32-word DFF | 535,118 | 242 | 243 | 995 | 49,586 |

There are 244 STARTs: two probes deliberately time out, one before the ACK and
one after a delivered response but before STOP. That explains the extra response
relative to completed probes. Tests cover every ordinary address 0x08..0x77 at
both timing settings, open-drain ownership, MSB-first order, ACK release/sample,
START/STOP and high/low/bus-free intervals, initial stuck SCL and SDA, variable
stretching, replacement while stretched, full RX backpressure before STOP,
exact 32-system-clock deadlines without retirements, held outputs in ERROR and
local reset/reload with continued peer UART traffic.

Four CRC-valid program mutations fail the intended assertions: drive SDA high,
declare SAFE before STOP, report every target response as ACK, and skip the data
phase wait for actual SCL high. Tool failures cannot count as detection. Mutants
run on 32-word DFF after clean positive runs of both variants.

Nine assembler tests and fourteen model tests pass. The directed model/RTL
comparison exercises all four ODBIT pins and all 32 bit positions, both bit
values and denied grants. Across six traces it passes 49,152 cycles / 98,304
output comparisons; every trace retires all 22 instruction classes. Schema 6
retains the 88/72-bit port layout. Nine RTL mutations are detected, including
wrong ODBIT polarity, writing all pins and ignoring the pin grant. Exhaustive
65,536-word decode and all 255 loop-count tests pass at both bank depths.

Existing UART TX, streaming RX, single-byte SPI and four-byte looped SPI tests
pass with their negative controls. Yosys connectivity, expected latch presence/
absence and zero-combinational-loop checks pass for the usual 32-word latch,
16-word latch and 16-word DFF top variants. The I2C program itself is rejected
by the assembler at depth 16; it was simulated only at depth 32.

Sources are pinned in [i2c-probe-sources.sha256](../../archive/docs/i2c-probe-sources.sha256).
Images and logs are in `build/i2c-probe/`; model and regression runners retain
their existing build directories. No FPGA was programmed or physical bus measured.

## Claude handoff and depth decision

Only `pe_seq_proto.v` changes in production RTL: new ODBIT decode and pin-operand
selection. Existing legal encodings and module ports remain unchanged. Update the
independent legality, pin-mask/enable and retirement proofs for 0800..087f, and
check capture/timeout against the actual registered pin effect. Please supply an
independent resolved-bus decoder and verify stretching, response-before-STOP,
reset recovery assumptions and STOP ownership through stored execution.

The current probe costs 31 words and does not fit 16. This is a measured cost of
this program, not a lower bound for every possible I2C implementation. The earlier
loop result still makes longer SPI programs fit 16 words; it did not settle
I2C program fit. No storage branch is selected. The new combinational selector
requires updated whole-top area and timing evidence; previous loop-only figures
are historical. Claude-owned tests, formal, flow and reports were not edited.

Next protocol work is payload write/read transfers, ACK policy across bytes,
repeated START and explicit bus recovery, with their program-size tradeoffs.
The real host interface, target-process gates and exact board wiring remain open.
