# Development image packer handoff

25 September 2026. GPT added host-side packing for the **existing development
loader/configuration profile**, plus a cross-language simulation against the
production `pe_image_loader`. Production RTL is unchanged. This is not an
assembler, SPI framing implementation, or final image ABI.

## Contract and use

Implementation: [dev_image.py](../../tools/host/dev_image.py). Example input:
[image-16-config.json](../../tools/host/examples/image-16-config.json). The example's
program words are opaque test data, not a UART program. The fixture still does
not execute stored instructions.

```powershell
python tools/host/dev_image.py tools/host/examples/image-16-config.json `
  --output build/host-image/example.json --mem build/host-image/example.mem
```

On this machine, replace `python` with
`& ./.local-tools/oss-cad-suite/lib/python3.exe` if Python is not on PATH. Only the
Python standard library is required, with no serial dependency or port access.

Input must name `profile: "pe-development-image-v1"`, channel and bank (0/1),
16-bit tag, `program_words` (16/32), an exact-length `program` list, and `config`.
Integers may be JSON integers or explicit integer strings such as `"0xabcd"`.
Boolean values are not accepted as integers. No implicit truncation or padding
occurs. Unknown/missing fields, duplicate JSON keys and out-of-range values reject.

`config: null` selects the program-only profile. Otherwise all six fields are
required: startup (0..65535), first_delay/period (1..65535), count (1..63),
width (8/16/32), and lsb_first (JSON boolean). They pack into the four words
specified in [the configuration handoff](gpt-config-image-handoff.md): startup,
delay, period, then count bits 5:0, width bits 7:6 and LSB-first bit 8. Upper format
bits are zero. The count is independent of SHIFT width, matching the generic
engine; these checks do not establish protocol validity or program fit.

The checksum processes high byte then low byte of each 16-bit word:
`0xa100 | channel<<1 | bank`, total payload length, tag, and every payload word,
including configuration. It uses polynomial 0x1021, initial 0xffff, no reflection
or final XOR. Python uses standard-library `binascii.crc_hqx`; the RTL uses its
existing bit-injection implementation. Only the default RTL CRC parameters are
supported by this packer.

Output JSON contains payload words, expected CRC, the checksum envelope and its
SHA256, plus a BEGIN/WORD/FINISH transaction plan using the existing synchronous
loader operation numbers. Those numbers are not SPI command bytes. Channel is
stored at the plan's top level; each WORD has its exact index. No commit command
is emitted, and nothing is transmitted to hardware.

The selected bank must be inactive when loading starts. The packer cannot query
hardware state. A future host transport must wait for each command outcome,
advance only on ACCEPT, retry the same command only on explicit RETRY, and stop
on REJECT. It must not blindly replay accepted WORD/FINISH commands; an unexpected
duplicate can invalidate an uncommitted image. An ambiguous transport failure
needs resynchronization rather than assumed success. FINISH is not activation.

Optional `.mem` output is a **simulation exchange file**: four header words
(channel, bank, tag, CRC), followed by exactly the payload words. It is not a
program-memory initialization file, flash image or wire protocol. Length is
provided separately by the consuming bench's parameters.

## Verification

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File ./run-host-image-smoke.ps1 -Mutations
```

The runner uses the local Python and Icarus installs by default; parameters can
override their paths. Logs and generated vectors are in `build/host-image/`.
Six Python tests cover strict input validation, configuration boundaries, CRC
known-answer `123456789 -> 0x29b1`, byte order, metadata binding and CLI output.

The new bench [tb_host_image.sv](../../src/bench/tb_host_image.sv) consumes eight
software-packed images per profile across both channels and both target banks.
It instantiates two production loaders and stubs store acceptance/pending state.
No CRC oracle is implemented in this bench: expected CRC comes from Python.

| Program words | Configuration words | Assertions | Valid images | Corrupt images rejected |
|---|---|---:|---:|---:|
| 16 | 0 | 2,272 | 8 | 48 |
| 16 | 4 | 2,720 | 8 | 48 |
| 32 | 0 | 4,064 | 8 | 48 |
| 32 | 4 | 4,512 | 8 | 48 |

Negative cases independently change the first/last payload word, expected CRC,
tag, bank or channel. The final-word case covers the configuration tail when
present. Blocked WORD offers must leave CRC/count unchanged, and FINISH must
retry while a write is pending. The unaddressed loader produces no response.

An initial run emitted an Icarus `system.vpi` load error even though assertions
passed. It was not accepted as clean evidence. The runner now includes Icarus's
binary directory before the MSYS runtime, keeps its Python DLL path separate,
and rejects tool errors as well as nonzero exits and missing PASS markers. The
final four simulations compile and run without those errors.

Two temporary mutation checks are under `build/host-image/`: removing the RTL CRC
comparison, and swapping bytes of the expected CRC in generated vectors. Both
must fail explicit assertions; a compiler/plugin failure cannot count as detection.
Source identities are recorded in [host-image-sources.sha256](../../archive/docs/host-image-sources.sha256).

## Limits and Claude follow-up

Follow-up: [host-generated images through real storage and activation](gpt-host-activation-handoff.md)
now supplements this loader-only bench with full development-fixture simulation.

This establishes agreement between host packing and loader CRC/admission, not
complete storage, activation or executable protocol behavior. Existing loader
and configured-system regressions cover real stores/activation separately. The
new bench does not supersede those tests or P1-P10 proofs, and does not establish
arbitrary CRC parameter support, a final ISA, live SPI loading or physical fit.

Claude should independently decode the profile and consume the generated JSON/
vectors using an independent CRC reference, then extend its real-store tests
with these host-produced images. No Claude-owned file was changed.
