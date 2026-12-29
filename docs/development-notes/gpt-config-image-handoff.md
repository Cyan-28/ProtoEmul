# Banked configuration and startup-data handoff

25 September 2026. Adds a configuration tail to each private program bank and
checks selection, transfer integrity and activation using the real channel
assembly. Loaded values now control transfer timing and format in the configured
development fixture; program instructions themselves still are not executed.

## 1. Storage implementation

`src/pe_image_store.v` wraps the existing local-reset program store with an opaque
configuration tail. It accepts the same serialized write path and uses the
**program store's active-bank pointer** to select both program and configuration.
There is no second configuration selector to update or reconcile.

- Indices `0 .. PROGRAM_WORDS-1` address program words.
- Indices `PROGRAM_WORDS .. PROGRAM_WORDS+CONFIG_WORDS-1` address configuration.
- Other indices reject without modifying either component.
- Configuration writes target only the addressed channel's inactive, unlocked
  bank. A promotion request excludes a same-edge new write to that channel.
- Configuration uses edge-written DFF storage. An accepted configuration write
  completes on that edge; it does not need an additional pending flag.
- Program writes retain the existing pipeline. A following configuration write
  can be accepted while the preceding program write finishes. Promotion still
  waits for any outstanding program write belonging to that channel.
- Global/local reset masks that channel's configuration output to zero. The
  memory words themselves are unreset; loader bank-valid bits determine whether
  an image may be used after reset.

Program storage supports 16/32 words and the existing latch/DFF variants. The
generic store permits 1..16 tail words; this handoff's integrated tests use four.
All four private images have their own tail. With four words this adds **256
stored bits total**, plus write decode/read-selection logic. It is additional to
the unchanged fixed storage/SHIFT benchmark.

## 2. Development configuration profile

`pe_system_fixture` now has `CONFIG_WORDS=0` (original behavior) or `4`. In
configured mode, the loader's fixed image length is `DEPTH+4` words. Its existing
CRC envelope covers that new length and **every tail word**, so a formerly valid
program-only transfer cannot be mistaken for the configured image.

The temporary profile used for behavioral tests is:

| Tail word | Meaning in this fixture |
|---|---|
| 0 | Opaque 16-bit startup value, captured on activation's initialization edge |
| 1 | 16-bit first transfer delay |
| 2 | 16-bit repeating period |
| 3 | Bits 5:0 = event count, 7:6 = SHIFT width, 8 = LSB-first; 15:9 unused |

This is an explicit **development profile**, not the final complete-image or ISA
encoding. Word 0 is observable initialized startup data; it is **not an implemented
PC or executable entry point**. Final PC bounds/entry semantics belong to the
sequencer. Pin routing/modes and other final configuration fields are still absent.

Configured mode supplies timing/format from the selected tail, ignoring the
fixture's external launch-setting inputs. The test deliberately drives those
external inputs invalid to catch accidental dependence on them. The actual DIV
is 16 bits in configured mode; program-only fixture behavior retains its original
8-bit simulation settings. Watchdogs in the fixture remain 8 bits.

During activation, the actual pointer changes first, then startup state captures
the newly selected word on `initialize_o`. Runtime initialization and resident
checks precede release. Pin data/OE and queues retain their existing hold/flush
rules. A new launch then captures the selected settings in the transfer engine.
CRC-valid but illegal transfer values still cannot start an invalid primitive
bundle; CRC validity is not protocol correctness.

## 3. Reproduction and evidence

Source dependencies use `channel.f`; exact hashes are in
[config-image-sources.sha256](../../archive/docs/config-image-sources.sha256).

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File ./run-config-image-smoke.ps1 `
  -IcarusBin .local-tools/iverilog/ucrt64/bin -RuntimeBin C:/msys64/ucrt64/bin
```

Icarus Verilog 13.0, `-g2012 -Wall`, no compile warnings:

| Program-bank variant | Configured-image checks | Peer transfers started |
|---|---:|---:|
| 32-word latch | PASS, 8,002 | 151 |
| 16-word latch | PASS, 4,796 | 89 |
| 16-word DFF | PASS, 4,796 | 89 |

The driver repeatedly launches generic peer transfers. An oracle based on the
expected image values checks each event's exact clock and output bit, including
changed bit order and delays after activation. It does not derive expectations
from the DUT configuration outputs.

Checks cover:

- Every staging write leaves active configuration unchanged.
- Program and all tail words change on the same accepted promotion edge.
- Startup captures the new word, not the old image's value.
- New images change actual transfer delay/period/bit order.
- Queued RX data and held pin data/OE survive the update.
- Omitting the configuration tail rejects completion.
- Every one of the 64 possible single-bit tail errors rejects completion in
  each of the three variants; active settings remain intact.
- Repeated promotion alternates private program/configuration banks correctly.
- Local reset masks configuration, invalidates the complete development image,
  and requires a fresh transfer while the peer keeps running.

The original `run-channel-smoke.ps1` regression was rerun with `CONFIG_WORDS=0`:
3,166 / 2,006 / 2,006 checks still pass. Its source manifest is refreshed because
the shared fixture/filelist now includes the optional configuration path.

Yosys 0.69+150 passes flattened `check -assert` and `scc -expect 0` on configured
fixtures for all three variants. Latches are required in latch-program variants;
none are allowed in the DFF variant. Exact preparation uses all files in
`channel.f`, plus `src/bench/pe_system_fixture.v`, and:

```text
chparam -set DEPTH 16 -set USE_LATCHES 0 -set CONFIG_WORDS 4 pe_system_fixture
hierarchy -check -top pe_system_fixture
proc; flatten; opt; check -assert
select -assert-none t:$dlatch t:$adlatch
scc -expect 0
```

Three temporary mutants are caught by explicit assertions: a fixed configuration
selector, configuration writes hitting both banks, and missing startup capture.
Logs are under `build/config-image/`. Production RTL was not mutated.

These remain developer simulation and structural results. Configuration-tail
isolation, parameter-general correctness and physical timing need independent
verification. Previously delivered primitive, loader, controller and fixed
benchmark RTL are unchanged.

## 4. Area evidence and next handoff

Claude's newer report includes **SG13G2 proxy-library** mapping: the original
32-word latch storage/SHIFT benchmark is reported at 5.985 equivalents using
50% utilization, and the assembled channel excluding storage at 2.050. These
figures do not include this configuration extension.

SG13G2 measurements are useful estimates; they do **not** establish an upper or
lower bound on CMOS5L area. The reported 0.25% benchmark margin is too small to
carry across libraries or assume timing/routing closure. The target template
smoke test and target-library latch/timing checks are still needed before applying
the precommitted area/depth decision. No gate is marked passed here.

Claude should add the configuration memory, decode/mux and startup state to the
channel projection, keeping the fixed benchmark unchanged. Include the remaining
sequencer, actual startup/PC logic, routing, synchronizers and host allowances.

Please independently verify that accepted configuration writes cannot affect the
active or peer bank; pending program completion and configuration writes compose;
promotion changes the whole selected development image once; and loader CRC/count
cover the complete tail. Include reset and rejected/locked writes. Final ISA and
complete-image serialization remain gated on physical feasibility.
