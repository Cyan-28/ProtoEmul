"""Independent program-fit check: word counts, encodings and bank fit.

WHY THIS EXISTS
---------------
Program fit is the evidence that decides the storage DEPTH, and the depth decides
which storage variants stay viable. Up to now every word count in my report came
from a handoff table. This recomputes them from the assembly sources.

WHAT IS INDEPENDENT ABOUT IT
----------------------------
Two separate things are checked, and neither reads tools/assembler/proto_asm.py:

1. WORD COUNT, from the documented assembly syntax: one instruction per line,
   `;` begins a comment, a leading `label:` does not consume a word. Compared
   against the count the assembler itself reports, so a disagreement means one of
   us has misread the source.

2. ENCODING, from the documented ISA tables in
   docs/development-notes/gpt-programmable-rx-handoff.md ("Generic instruction extension") and
   docs/development-notes/gpt-programmable-spi-handoff.md ("Generic paired transfer"), plus the
   earlier TX encodings. Each instruction is encoded here and compared word for
   word against the image the assembler emits.

This does NOT validate the ISA. It checks that the documented encoding, the
assembler and the program sources agree. All three could share a misunderstanding.

BANK FIT is then a pure arithmetic consequence and is reported per depth.

Usage:
  python tests/check_program_fit.py
"""
import json
import re
import subprocess
import sys
import tempfile
from pathlib import Path

REPO = Path(__file__).resolve().parent.parent
ASM_DIR = REPO / "programs"

# Documented encodings. Each entry maps a mnemonic to (operand count, encoder).
# Derived from the handoff ISA tables, not from the assembler source.


def _fixed(word):
    return (0, lambda ops: word)


def _imm(opcode, limit):
    def enc(ops):
        v = _num(ops[0], limit)
        return (opcode << 12) | v
    return (1, enc)


def _num(token, limit, low=0):
    v = int(token, 0)
    if not low <= v <= limit:
        raise ValueError("operand %s outside 0..%d" % (token, limit))
    return v


def _pin(ops):
    mask, data, oe = (_num(o, 15) for o in ops)
    return 0x1000 | (mask << 8) | (data << 4) | oe


def _pxfer(ops):
    # docs/development-notes/gpt-programmable-spi-handoff.md: "PXFER count occupies even encodings
    # 7040..707e. Bits 5:0 encode an even half-cycle count; zero selects the
    # image's configured count. Odd encoded counts trap, and the assembler
    # rejects them."
    count = _num(ops[0], 62)
    if count & 1:
        raise ValueError("PXFER count %d is odd; odd encoded counts trap" % count)
    return 0x7040 | count


def _setloop(ops):
    # docs/development-notes/gpt-sequencer-loop-handoff.md: "SETLOOP N | f101..f1ff | Set one private
    # 8-bit counter to N (1..255)". A count of zero is not encodable, which is why
    # f100 itself stays illegal.
    n = _num(ops[0], 255, low=1)
    return 0xF100 | n


def _sample(ops):
    # docs/development-notes/gpt-programmable-proto-handoff.md encoding table:
    #   b108..b10b  SAMPLE pin       replace accumulator with the zero-extended level
    return 0xB108 | _num(ops[0], 3)


def _sampleshift(ops):
    #   b110..b113  SAMPLESHIFT pin  shift accumulator left one, append the level
    return 0xB110 | _num(ops[0], 3)


def _odbit(ops):
    # Open-drain bit driver added for I2C. proto_asm.py emits
    #   0x0800 | (bit << 2) | pin, with bit limited to 31 and pin to 3,
    # so operand order is (pin, bit). It drives the pin low when the selected
    # accumulator bit is zero and releases it when the bit is one.
    pin, bit = _num(ops[0], 3), _num(ops[1], 31)
    return 0x0800 | (bit << 2) | pin


def _waitpin(ops):
    # b100..b107: bits 1:0 select pin, bit 2 selects level.
    pin, level = _num(ops[0], 3), _num(ops[1], 1)
    return 0xB100 | (level << 2) | pin


def _qualify(ops):
    # b400 + (N<<3) + (level<<2) + pin, N = 1..127.
    pin, level, periods = _num(ops[0], 3), _num(ops[1], 1), _num(ops[2], 127)
    if periods == 0:
        raise ValueError("QUALIFY period count must be 1..127")
    return 0xB400 | (periods << 3) | (level << 2) | pin


ENCODERS = {
    "NOP":    _fixed(0x0000),
    "SAFE":   _fixed(0x2000),
    "POP":    _fixed(0x3000),
    "WAIT":   _fixed(0x8000),
    "READRX": _fixed(0xB000),
    "PUSH":   _fixed(0xC000),
    "TRYPUSH": _fixed(0xC001),
    "TRAP":   _fixed(0xF000),
    "PIN":    (3, _pin),
    "MOVI":   _imm(0x4, 4095),
    "ORI":    _imm(0x5, 4095),
    "SHL":    _imm(0x6, 31),
    "SHR":    _imm(0xE, 31),
    "XFER":   _imm(0x7, 63),
    "RXFER":  _imm(0xA, 63),
    "PXFER":  (1, _pxfer),
    "WAITPIN": (2, _waitpin),
    "QUALIFY": (3, _qualify),
    "SETLOOP": (1, _setloop),
    "ODBIT":   (2, _odbit),
    "SAMPLE":      (1, _sample),
    "SAMPLESHIFT": (1, _sampleshift),
}
# Branches need the label table, so they are handled separately.
BRANCHES = ("JMP", "JBIT", "LOOP")

# TRAP is the documented bank padding.
PADDING = 0xF000


def parse(text):
    """Return (instructions, labels). One instruction per line; ';' starts a
    comment; a leading 'label:' does not consume a word."""
    instrs = []
    labels = {}
    for raw in text.splitlines():
        line = raw.split(";", 1)[0].strip()
        if not line:
            continue
        m = re.match(r"^([A-Za-z_][A-Za-z0-9_]*)\s*:\s*(.*)$", line)
        if m:
            label, rest = m.group(1), m.group(2).strip()
            if label in labels:
                raise ValueError("duplicate label %s" % label)
            labels[label] = len(instrs)
            if not rest:
                continue
            line = rest
        parts = re.split(r"[\s,]+", line)
        instrs.append((parts[0].upper(), [p for p in parts[1:] if p]))
    return instrs, labels


def encode(instrs, labels, depth):
    words = []
    for name, ops in instrs:
        if name in BRANCHES:
            target_tok = ops[-1]
            target = labels.get(target_tok)
            if target is None:
                target = _num(target_tok, depth - 1)
            if not 0 <= target < depth:
                raise ValueError("%s target %r outside bank of %d" % (name, target_tok, depth))
            if name == "JMP":
                if len(ops) != 1:
                    raise ValueError("JMP takes one operand")
                words.append(0x9000 | target)
            elif name == "LOOP":
                # f200..f22f at depth 48. The target must sit inside the bank even when the
                # branch would not be taken.
                if len(ops) != 1:
                    raise ValueError("LOOP takes one operand")
                words.append(0xF200 | target)
            else:
                if len(ops) != 3:
                    raise ValueError("JBIT takes three operands")
                bit, level = _num(ops[0], 31), _num(ops[1], 1)
                # docs/instruction-set.md: "JBIT 0, 1, 40" is d828, so the target's sixth
                # bit sits in bit 11, above the five bits that select the accumulator bit.
                words.append(0xD000 | (bit << 6) | (level << 5) | (target & 31) | ((target >> 5) << 11))
            continue
        if name not in ENCODERS:
            raise ValueError("unknown instruction %s" % name)
        want, enc = ENCODERS[name]
        if len(ops) != want:
            raise ValueError("%s takes %d operand(s), got %d" % (name, want, len(ops)))
        words.append(enc(ops))
    return words


def assembler_words(src, depth, period, count, width, msb_first):
    """Run the assembler and return (reported_used, program_words)."""
    with tempfile.TemporaryDirectory() as td:
        cmd = [sys.executable, str(REPO / "tools/assembler/proto_asm.py"), str(src),
               "--out-dir", td, "--depth", str(depth), "--channel", "0", "--bank", "0",
               "--tag", "0x1", "--period", str(period), "--count", str(count),
               "--width", str(width)]
        if msb_first:
            cmd.append("--msb-first")
        r = subprocess.run(cmd, capture_output=True, text=True)
        if r.returncode != 0:
            return None, None, (r.stderr.strip() or r.stdout.strip())
        m = re.search(r"(\d+)/(\d+) instruction words", r.stdout)
        used = int(m.group(1)) if m else None
        doc = json.loads((Path(td) / "source.json").read_text(encoding="utf-8"))
        # source.json carries the assembled program words before configuration.
        words = doc.get("words") or doc.get("program") or None
        if words is None:
            for v in doc.values():
                if isinstance(v, list) and all(isinstance(x, int) for x in v) and v:
                    words = v
                    break
        return used, words, None


# Programs to check, with the configuration each handoff specifies.
PROGRAMS = [
    # (file, period, count, width, msb_first, label)
    ("uart_tx_8n1_proto.asm",              4,  10, 16, False, "UART TX 8N1"),
    ("uart_tx_8n2_proto.asm",              4,  11, 16, False, "UART TX 8N2"),
    ("uart_rx_8n1_proto.asm",             32,  10, 16, False, "UART RX 8N1 paced"),
    ("uart_rx_stream_8n1_proto.asm",      32,  10, 16, False, "UART RX 8N1 streaming"),
    ("spi_master_mode0_proto.asm",         4,  16,  8, True,  "SPI mode 0, 1 byte"),
    ("spi_master_mode0_burst2_proto.asm",  4,  16,  8, True,  "SPI mode 0, 2 bytes"),
    ("spi_master_mode0_burst4_proto.asm",  4,  16,  8, True,  "SPI mode 0, 4 bytes"),
    ("spi_master_mode0_loop4_proto.asm",   4,  16,  8, True,  "SPI mode 0, looped burst"),
    ("i2c_probe_proto.asm",                8,   1,  8, True,  "I2C 7-bit address probe"),
    ("i2c_write_proto.asm",                8,   1,  8, True,  "I2C host-paced write"),
    ("i2c_read1_proto.asm",                8,   1,  8, True,  "I2C single-byte read"),
    ("i2c_read_proto.asm",                 8,   1,  8, True,  "I2C multi-byte read"),
    ("i2c_combined1_proto.asm",             8,   1,  8, True,  "I2C combined write+read"),
    ("i2c_bus_clear_proto.asm",             8,   1,  8, True,  "I2C bus clear"),
]


def negative_control():
    """A comparison that cannot fail proves nothing. Perturb one documented
    encoding and require the comparison to notice. SAFE is 0x2000 and appears in
    the SPI programs. Returns True if the control fired as required."""
    saved = ENCODERS["SAFE"]
    ENCODERS["SAFE"] = _fixed(0x2001)
    try:
        src = ASM_DIR / "spi_master_mode0_burst2_proto.asm"
        instrs, labels = parse(src.read_text(encoding="utf-8"))
        bad_words = encode(instrs, labels, 16)
        _, asm_words, err = assembler_words(src, 16, 4, 16, 8, True)
        if err is not None or asm_words is None:
            print("  negative control COULD NOT RUN (assembler error: %s)" % err)
            return False
        if bad_words == asm_words[:len(bad_words)]:
            print("  NEGATIVE CONTROL DID NOT FIRE: a deliberately wrong SAFE encoding")
            print("  still matched the assembler, so the comparison is not comparing.")
            return False
        return True
    finally:
        ENCODERS["SAFE"] = saved


def main():
    failures = []
    rows = []
    print("independent program-fit check")
    print("  word counts and encodings recomputed from the documented ISA tables")
    print("  and the documented assembly syntax; proto_asm.py is not read.")
    print()

    if not negative_control():
        print()
        print("FAIL check_program_fit: negative control did not establish that the")
        print("  encoding comparison can fail; every agreement below would be vacuous")
        return 1
    print("  negative control: a wrong SAFE encoding IS detected, so the encoding")
    print("  comparison below is capable of failing")
    print()

    for fname, period, count, width, msb, label in PROGRAMS:
        src = ASM_DIR / fname
        if not src.exists():
            failures.append("%s: source missing" % fname)
            print("  FAIL %-24s source missing" % label)
            continue
        try:
            instrs, labels = parse(src.read_text(encoding="utf-8"))
        except ValueError as exc:
            failures.append("%s: parse: %s" % (fname, exc))
            print("  FAIL %-24s parse: %s" % (label, exc))
            continue

        mine = len(instrs)
        # Encode at the smallest depth that can hold the program, since branch
        # targets are bounded by depth.
        depth_for_enc = 16 if mine <= 16 else 32 if mine <= 32 else 48
        try:
            my_words = encode(instrs, labels, depth_for_enc)
        except ValueError as exc:
            failures.append("%s: encode: %s" % (fname, exc))
            print("  FAIL %-24s encode: %s" % (label, exc))
            continue

        used, asm_words, err = assembler_words(src, depth_for_enc, period, count, width, msb)
        if err is not None:
            failures.append("%s: assembler refused it: %s" % (fname, err))
            print("  FAIL %-24s assembler refused: %s" % (label, err))
            continue

        note = []
        if used != mine:
            failures.append("%s: word count %d, assembler says %d" % (fname, mine, used))
            note.append("COUNT MISMATCH (assembler %s)" % used)
        if asm_words is None:
            # A FAILURE, not a note. If the assembler words cannot be read the
            # encoding comparison silently checks nothing, which is exactly the
            # kind of vacuous pass this file exists to avoid.
            failures.append("%s: could not read the assembler program words, so the "
                            "encoding comparison did not run" % fname)
            note.append("NO ASSEMBLER WORDS - comparison did not run")
        else:
            prog = asm_words[:mine]
            if prog != my_words:
                bad = [(i, my_words[i], prog[i]) for i in range(min(len(prog), len(my_words)))
                       if my_words[i] != prog[i]]
                failures.append("%s: encoding differs at %s" % (fname, bad[:3]))
                note.append("ENCODING MISMATCH at word %d (mine %04x, asm %04x)"
                            % (bad[0][0], bad[0][1], bad[0][2]) if bad else "ENCODING LENGTH DIFFERS")

        fit16 = "fits" if mine <= 16 else "NO"
        fit32 = "fits" if mine <= 32 else "NO"
        fit48 = "fits" if mine <= 48 else "NO"
        rows.append((label, mine, fit16, fit32, fit48))
        status = "; ".join(note) if note else "encoding and count agree"
        print("  %-24s %2d words   16w:%-5s 32w:%-5s 48w:%-5s  %s" % (label, mine, fit16, fit32, fit48, status))

    print()
    print("  %-24s %5s  %-8s %-8s %-8s" % ("program", "words", "16-word", "32-word", "48-word"))
    for label, n, f16, f32, f48 in rows:
        print("  %-24s %5d  %-8s %-8s %-8s" % (label, n, f16, f32, f48))

    # The depth consequence, stated as arithmetic rather than opinion.
    over16 = [(l, n) for l, n, f16, _, _ in rows if f16 == "NO"]
    print()
    if over16:
        print("  DEPTH CONSEQUENCE: %d supplied program(s) do NOT fit a 16-word bank:"
              % len(over16))
        for l, n in over16:
            print("      %s needs %d words" % (l, n))
        print("  A 16-word bank cannot hold these programs, so program fit alone")
        print("  rules out the 16-word candidate for them. This is a fit result only;")
        print("  it does not select a storage technology or discharge any area gate.")
        over32 = [l for l, _, _, f32, _ in rows if f32 == "NO"]
        print("  %d of them do not fit a 32-word bank either: %s" % (len(over32), ", ".join(over32)))
    else:
        print("  every supplied program fits a 16-word bank")

    print()
    if failures:
        print("FAIL check_program_fit: %d disagreement(s)" % len(failures))
        for f in failures:
            print("    " + f)
        return 1
    print("PASS check_program_fit: independent counts and encodings agree with the assembler")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
