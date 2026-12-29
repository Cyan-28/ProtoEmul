# GPT handoff: private program storage and SHIFT

16 September 2026. **Ready for Claude's independent tests and flow integration.**
This is the first local implementation milestone authorized by the user's
instruction to get working on GPT's half.

## 1. Delivered boundary

Top: `pe_storage_shift_benchmark`. Source list: [`benchmark.f`](../../archive/benchmark.f).
Sources and developer smoke test are under [`src/`](../../src/). There is no Git
revision yet; [`benchmark-sources.sha256`](../../archive/docs/benchmark-sources.sha256) identifies
the delivered RTL, source list, smoke test and runner by SHA-256.

| Variant | `DEPTH` | `USE_LATCHES` | Program bits |
|---|---:|---:|---:|
| Baseline | 32 | 1 | 2,048 |
| Reduced latch trial | 16 | 1 | 1,024 |
| Latch-support fallback | 16 | 0 | 1,024 |

All variants contain **four private banks**, shared registered host-write
admission, independent combinational instruction-fetch paths, two active-bank
bits, and **one identical SHIFT with 32-bit TX and 32-bit RX registers**. Nothing
is conditionally removed from SHIFT in a reduced-depth trial. The register-level
description adds 26 control/write-pipeline bits and 64 SHIFT bits before synthesis
optimization. This count is a structural check, not measured cell area.

This is a cell-area benchmark with wide observable ports, not the final pad
wrapper or a complete channel. Do not tie off inputs, remove outputs, replace
program words with ROM constants, or include the testbench in synthesis. Any
hardening wrapper and its area overhead must be identified separately. Keep all
four banks and both independent fetch ports observable after optimization.

## 2. Clock and storage contract

All control inputs are already synchronous to `clk_i`; there is no host CDC here.
`reset_n_i` asserts asynchronously; its release must be synchronized externally.
Reset clears active pointers to bank 0, the write-pending flag and SHIFT registers.
Write channel/bank/address/data registers are intentionally unreset and meaningful
only with a pending write. Program words are **not reset**. Fetch is zero during
reset; an unwritten in-range word
after reset is unspecified. Full integration must gate execution on image validity.
Reset invalidates every image at the external loader even if some bits remain.

| Interface | Meaning |
|---|---|
| `write_valid_i`, `write_channel_i`, `write_addr_i[4:0]`, `write_data_i[15:0]` | One shared host write request, sampled at a rising edge |
| `write_accept_o` / `write_reject_o` | Combinational, mutually exclusive results while valid and out of reset; sample at the same edge as the request |
| `write_pending_o`, `pending_channel_o` | One registered write is still in flight; channel is meaningful only while pending |
| `staging_locked_i[1:0]` | External per-channel loader/lifecycle lock; prevents new writes, not completion of an accepted write |
| `promote_i[1:0]` / `promote_accept_o[1:0]` | Per-channel request/accept handshake, sampled on a rising edge |
| `active_bank_o[1:0]` | Current local bank pointers, updated after an accepted promotion edge |
| `fetch_addr_0_i`, `fetch_addr_1_i` | Independent 5-bit addresses into the respective active banks |
| `fetch_data_0_o`, `fetch_data_1_o` | Combinational 16-bit reads; addresses outside `DEPTH` return zero |

A write is accepted only when its address is in range, its channel is unlocked,
and that channel has no simultaneous promotion request. It always captures that
channel's **inactive** bank. There is no externally selectable bank number.
One request can be accepted per system edge, including back-to-back requests to
different channels. Invalid addresses are rejected, never truncated to alias a
valid word. A rejected request has no storage effect.

An accepted write at rising edge **k** captures bank/channel/address/data:

- Latch variant: the registered command opens only its selected word during the
  following low clock phase. The word is closed during the high phase.
- DFF variant: the registered command updates its selected word at edge **k+1**.
- Both variants guarantee completion by edge **k+1**, unless reset aborts the
  transaction. Locking after acceptance does not cancel it. Reset during the low
  phase can occur after latch storage has already captured the word but before
  DFF storage commits at k+1. Post-reset contents may therefore differ between
  variants; every image must be invalidated, and no uniform abort window is promised.
- The pre-edge pending flag blocks promotion on edge **k+1** for that channel.
  With no newer write, its earliest promotion edge is **k+2**. The other channel
  can promote on k+1 or accept writes while this write completes.

Promotion requires its channel's staging lock and no pending write to that
channel. A promotion request suppresses a new same-channel write even if the
promotion itself cannot proceed. Both channels can promote on the same edge.
The caller must deassert each request after acceptance; leaving it high requests
another promotion on every eligible edge. Locks do not automatically clear.

**The caller must qualify promotion with a complete, CRC-accepted image and the
safe-boundary lifecycle.** The benchmark only enforces the storage-side conditions.
It does not prove P6 complete-image atomicity, SAFE admission, or activation safety.

The latch implementation is intentional RTL inference using the low phase of the
system clock. Claude must check inferred cells and actual enable/data setup/hold,
clock skew, and read timing. Ideal event simulation is not latch timing evidence.
No generated clock or independently gated clock is present in RTL.

### 24 September correction following Claude's F1/F2 review

`pe_program_store.v` now leaves all captured write payload/selection fields
unreset, including the channel selector. Reset only disables the pending write;
it no longer asynchronously moves the address, bank, channel or data while a latch
may still be closing. This removes the identified reset-driven payload/selector
race structurally; ordinary latch timing and reset timing still require physical
checks. Input write acceptance stays suppressed during reset. The public ports
and normal write/promotion cycle contract are unchanged.

The source manifest is updated. Claude's existing results refer to the prior
store hash `ab8ede61474c612781270825f78388eb4967b6c95f1a3ced664dfacef955651b`;
its generic synthesis must be rerun before being attributed to this revision.
The four-bank/control/one-SHIFT benchmark boundary is unchanged. The clarification
above records F1's variant-dependent reset abort window; it does not attempt to
make post-reset memory contents equal. See the queue handoff for this revision's
validation and the separate new queue implementation.

## 3. Fixed SHIFT contract

`shift_width_i`: `00` = 8 bits, `01` = 16 bits, `10` = 32 bits, `11` = reserved.
`shift_lsb_first_i` selects wire order. Data always occupies the low selected-width
bits; upper bits are cleared on loads/samples/advances at a valid width.

- TX load takes priority over TX advance. A load samples the low selected-width
  bits of `shift_tx_data_i`; advance removes the current outgoing bit and shifts
  zero in. `shift_serial_o` is the pre-advance bit sampled by a synchronous peer.
- RX clear takes priority over RX sample. Sample inserts `shift_serial_i` so a
  complete word reconstructs the received payload in its low selected-width bits.
- TX and RX controls are independent; simultaneous advance/sample supports full
  duplex. With no operation the registers hold, regardless of clock activity.
- Reserved width ignores TX loads/advances and RX samples and drives serial zero.
  Explicit RX clear still works. Reset always clears both registers.
- The caller holds width/direction stable throughout a word and supplies the
  required number of events. No autonomous bit counter or divider is included.
- Parallel TX/RX outputs expose the stored values for integration/measurement.
  Serial output is combinational and **must not directly drive the final pad**;
  registered pin data/OE and hold semantics belong to later channel integration.

## 4. Build and developer validation

Icarus Verilog **13.0 stable (`v13_0`)** compiled and simulated all three variants.
The final clean run produced no compiler warnings or plugin-load errors:

```text
PASS depth=32 latches=1: banks, protection, promotion, SHIFT
PASS depth=16 latches=1: banks, protection, promotion, SHIFT
PASS depth=16 latches=0: banks, protection, promotion, SHIFT
```

From the repository root, with Icarus on PATH:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File ./run-smoke.ps1
```

The local Windows run used an isolated download and the already installed MSYS2
runtime libraries; it did not change global PATH or install an ASIC flow:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File ./run-smoke.ps1 `
  -IcarusBin .local-tools/iverilog/ucrt64/bin -RuntimeBin C:/msys64/ucrt64/bin
```

The execution-policy override is confined to that PowerShell process. The runner
restores PATH, fails on nonzero exits or explicit tool-error diagnostics, requires
each PASS marker, and writes compile/simulation logs to ignored `build/smoke/`.
Early runs reported a Windows application-control VPI load failure despite exit
zero; a later clean run passed the stricter runner. No application-control policy
was changed. Treat recurrence as a failed tool run, not a clean simulation result.

Equivalent portable commands for one variant (change both parameters as above):

```sh
iverilog -g2012 -Wall -s tb_storage_shift \
  -Ptb_storage_shift.DEPTH=32 -Ptb_storage_shift.USE_LATCHES=1 \
  -o storage.vvp -c benchmark.f src/bench/tb_storage_shift.sv
vvp storage.vvp
```

The smoke test fills and reads every word in every bank, checks simultaneous and
pending-write promotion, locked-channel isolation, rejected writes, invalid
16-word addresses, reset, all six width/direction combinations, TX/RX control
priority, disabled holds and reserved-width behavior. It is a GPT developer check;
Claude's independent tests and P1-P10 acceptance evidence remain outstanding.

### Local simulator provenance

Archives were downloaded from `https://mirror.msys2.org/mingw/ucrt64/` and verified
against SHA-256 on the corresponding official MSYS2 package pages. Package names
below omit the common `mingw-w64-ucrt-x86_64-` prefix and `-any.pkg.tar.zst` suffix.

| Package | Archive SHA-256 |
|---|---|
| [iverilog-1~13.0-2](https://packages.msys2.org/packages/mingw-w64-ucrt-x86_64-iverilog) | `fd4d7d7cb60cda1eb437f5476673503d92964cf47ce6c11b460eb3bd05c43582` |
| [bzip2-1.0.8-4](https://packages.msys2.org/packages/mingw-w64-ucrt-x86_64-bzip2) | `f03a2174034ddd2d96cecd34f617c5f8e2ef86c812b8d2bb3b8875257f2c8bfa` |
| [readline-8.3.003-1](https://packages.msys2.org/packages/mingw-w64-ucrt-x86_64-readline) | `de2423c2e10fcd88272a0ab2f833f6a082cfe613d4c17c2f548cc50a5d2190c4` |
| [termcap-1.3.1-7](https://packages.msys2.org/packages/mingw-w64-ucrt-x86_64-termcap) | `17b78eb63e89458a6ae4d56aa1dc357e1decb2f845b29fded79bccdd628d9d41` |

The run also used existing `C:/msys64/ucrt64/bin` runtime DLLs; their hashes are
recorded separately in [`benchmark-runtime.sha256`](../../archive/docs/benchmark-runtime.sha256).
These local simulator binaries are ignored, not proposed as the project's
release toolchain. Claude still owns tool/PDK pinning and clean flow reproduction.

## 5. Claude's next handoff

1. Independently test the storage contract, especially accepted-write completion
   when a lock rises, same-channel promotion races, other-channel service, and
   reset during an in-flight write. Report defects against the hashed sources.
2. Complete the **unmodified CMOS5L template smoke test before an area verdict**.
3. Synthesize the benchmark with the parameters above. Inspect all four banks,
   latch inference, read muxes and the registered write path. Constrain the system
   clock and external port timing; verify latch timing with the actual library.
4. Report mapped cell area, fixed utilization, timing and missing costs. Apply
   proposal section 8.2: viable 32-word latches above six equivalents trigger
   16-word latches; unsupported/untimeable latches trigger 16-word DFFs even when
   area passes. No measured area, physical fit, or program-fit result exists yet.

Excluded from this first benchmark: configuration/startup metadata, CRC/transfer
tracking, complete-image validity, SAFE/swap/watchdog/ERROR controllers, sequencer,
EDGE/DIV/CNT, FIFOs and flush responses, SPI host/CDC, pad ownership/registered
drivers, and the second channel's SHIFT. Those are separate costs in the complete
channel/shared-host ledger; the six-equivalent experiment is necessary, not
sufficient. The week-5 C/H/20-equivalent gate is unchanged. ISA, model, assembler,
program images and full-channel integration follow the feasibility handoff.
