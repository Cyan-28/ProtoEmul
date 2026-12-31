"""Assembler for pe_seq_proto. Experimental encoding, not the final ISA."""
import argparse
import json
from pathlib import Path
import sys

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "host"))
import dev_image

# JIF/JNOT conditions in encoding order. END: the last LGET found the packet end.
# GOOD: that packet passed its checks and every PUSHT fitted. PACKET: the send
# queue holds a length byte and that many bytes after it.
CONDITIONS = ("END", "GOOD", "PACKET", "RXEMPTY", "TXDATA", "UNDERRUN", "MATCH0", "MATCH1")
CHECKS = ("STUFFED", "CHECKED")          # branches on the check over single bits


def assemble(text, depth):
    halves = assemble_halves(text, depth)
    if len(halves) != 1:
        raise ValueError("this program has a second half; use make_images")
    return halves[0]


SIZES = range(16, 65, 2)


def assemble_halves(text, depth):
    """Words and used length of each half. A line saying SECOND starts the second half,
    which the chip keeps in the channel's other bank. Only FJMP crosses between them."""
    if depth not in SIZES:
        raise ValueError("depth must be even, 16 to 64")
    labels, halves = {}, [[]]
    for line_number, line in enumerate(text.splitlines(), 1):
        line = line.split(";", 1)[0].strip()
        if not line:
            continue
        if ":" in line:
            label, line = (part.strip() for part in line.split(":", 1))
            if not label.isidentifier() or label in labels:
                raise ValueError(f"line {line_number}: invalid or duplicate label")
            labels[label] = (len(halves) - 1, len(halves[-1]))
        if line.upper() == "SECOND":
            if len(halves) == 2:
                raise ValueError(f"line {line_number}: a program has at most two halves")
            halves.append([])
        elif line:
            halves[-1].append((line_number, line.replace(",", " ").split()))
    for records in halves:
        if not records or len(records) > depth:
            raise ValueError(f"program length {len(records)} does not fit depth {depth}")
    return [encode(records, half, labels, depth) for half, records in enumerate(halves)]


def encode(records, half, labels, depth):
    words = []
    for line_number, tokens in records:
        name, operands = tokens[0].upper(), tokens[1:]
        def args(count):
            if len(operands) != count:
                raise ValueError(f"line {line_number}: {name} requires {count} operand(s)")
        def number(token, limit):
            try:
                value = int(token, 0)
            except ValueError:
                raise ValueError(f"line {line_number}: invalid integer {token}") from None
            if not 0 <= value <= limit:
                raise ValueError(f"line {line_number}: operand must be 0..{limit}")
            return value
        simple = {"NOP": 0, "SAFE": 0x2000, "POP": 0x3000, "WAIT": 0x8000,
                  "READRX": 0xB000, "PUSH": 0xC000, "TRYPUSH": 0xC001, "TRAP": 0xF000,
                  # Extended core only: tentative queues, SETLOOPA, packet line.
                  "POPT": 0x3001, "PUSHT": 0xC002, "LNEXT": 0x0400, "LGET": 0x0401,
                  "LPUTA": 0x0402, "LEND": 0x0403, "LENDCRC": 0x0404, "KEEPTX": 0x0405,
                  "REWIND": 0x0406, "KEEPRX": 0x0407, "DROPRX": 0x0408, "SETLOOPA": 0x0409,
                  "STOP": 0x040A, "SETLOOPW": 0x040B,
                  "CHECKNEW": 0x040C, "CHECKBIT": 0x040D, "READCHECK": 0x040E, "SWAP": 0x040F, "COPY": 0x0410, "POPS": 0x3002, "RET": 0xFE00}
        if name in simple:
            args(0); word = simple[name]
        elif name in ("SAMPLE", "SAMPLESHIFT"):
            args(1)
            word = (0xB108 if name == "SAMPLE" else 0xB110) | number(operands[0], 3)
        elif name == "ODBIT":
            args(2)
            word = 0x0800 | (number(operands[1], 31) << 2) | number(operands[0], 3)
        elif name == "PIN":
            args(3)
            mask, data, oe = [number(token, 15) for token in operands]
            word = 0x1000 | (mask << 8) | (data << 4) | oe
        elif name == "PXFER":
            args(1)
            count = number(operands[0], 62)
            if count & 1:
                raise ValueError(f"line {line_number}: PXFER count must be even (zero uses config)")
            word = 0x7040 | count
        elif name == "XORI":
            args(1)
            word = 0xE800 | number(operands[0], 2047)
        elif name in ("MOVI", "ORI", "SHL", "SHR", "XFER", "RXFER"):
            args(1)
            opcode, limit = {"MOVI": (4, 4095), "ORI": (5, 4095), "SHL": (6, 31),
                             "SHR": (14, 31), "XFER": (7, 63), "RXFER": (10, 63)}[name]
            word = (opcode << 12) | number(operands[0], limit)
        elif name == "ADDI":
            args(1)
            try:
                value = int(operands[0], 0)
            except ValueError:
                raise ValueError(f"line {line_number}: invalid integer {operands[0]}") from None
            if not -1024 <= value <= 1023:
                raise ValueError(f"line {line_number}: ADDI takes -1024..1023")
            word = 0x6800 | (value & 0x7FF)
        elif name in ("WAITPIN", "WAITPINT", "QUALIFY"):
            args(3 if name == "QUALIFY" else 2)
            pin, level = number(operands[0], 3), number(operands[1], 1)
            word = {"WAITPIN": 0xB100, "WAITPINT": 0xB118, "QUALIFY": 0xB400}[name] | (level << 2) | pin
            if name == "QUALIFY":
                periods = number(operands[2], 127)
                if periods == 0:
                    raise ValueError(f"line {line_number}: QUALIFY needs 1..127 periods")
                word |= periods << 3
        elif name == "SETLOOP":
            args(1)
            count = number(operands[0], 255)
            if count == 0:
                raise ValueError(f"line {line_number}: SETLOOP needs 1..255 iterations")
            word = 0xF100 | count
        elif name in ("SKEQ", "SKNE", "LPUT"):
            args(1)
            word = {"SKEQ": 0x0100, "SKNE": 0x0200, "LPUT": 0x0300}[name] | number(operands[0], 255)
        elif name in ("JMP", "JBIT", "LOOP", "JIF", "JNOT", "JPIN", "FJMP", "CALL", "FCALL"):
            args({"JBIT": 3, "JPIN": 3, "JIF": 2, "JNOT": 2}.get(name, 1))
            target = labels.get(operands[-1])
            if target is None:
                target = number(operands[-1], depth - 1)
            else:
                if (target[0] != half) != (name in ("FJMP", "FCALL")):
                    raise ValueError(f"line {line_number}: FJMP and FCALL go to the other half, and nothing else does")
                target = target[1]
            if not 0 <= target < depth:
                raise ValueError(f"line {line_number}: branch target outside bank")
            if name == "FCALL" and half:
                raise ValueError(f"line {line_number}: FCALL is for the first half: RET could not come back to the second")
            word = {"JMP": 0x9000, "JBIT": 0xD000, "LOOP": 0xF200, "JIF": 0xF440, "JNOT": 0xF400, "JPIN": 0xF800,
                    "FJMP": 0xFA00, "FCALL": 0xFB00, "CALL": 0xFD00}[name]
            if name in ("JIF", "JNOT"):
                if operands[0].upper() in CHECKS:
                    word = (0xFC40 if name == "JIF" else 0xFC00) | CHECKS.index(operands[0].upper()) << 7
                elif operands[0].upper() not in CONDITIONS:
                    raise ValueError(f"line {line_number}: unknown condition {operands[0]}")
                else:
                    word |= CONDITIONS.index(operands[0].upper()) << 7
            # JBIT keeps its sixth target bit in bit 11.
            word |= target if name != "JBIT" else (target & 31) | ((target >> 5) << 11)
            if name == "JBIT":
                word |= (number(operands[0], 31) << 6) | (number(operands[1], 1) << 5)
            if name == "JPIN":
                word |= (number(operands[0], 3) << 7) | (number(operands[1], 1) << 6)
        else:
            raise ValueError(f"line {line_number}: unknown instruction {name}")
        words.append(word)
    return words + [0xF000] * (depth - len(words)), len(words)


def make_images(text, depth, channel, bank, tag, period, **settings):
    """One image, or two for a program with a second half: load and start the first, then
    load the second. They share a tag, which is how the chip knows they belong together."""
    return [_image(words, depth, channel, bank ^ half, tag, period, **settings)
            for half, (words, _) in enumerate(assemble_halves(text, depth))]


def make_image(text, depth, channel, bank, tag, period, count=10, width=16, lsb_first=True, first_delay=None):
    words, used = assemble(text, depth)
    source = _image(words, depth, channel, bank, tag, period, count, width, lsb_first, first_delay)
    return source, dev_image.pack(source), used


def _image(words, depth, channel, bank, tag, period, count=10, width=16, lsb_first=True, first_delay=None):
    return {"profile": dev_image.PROFILE, "channel": channel, "bank": bank, "tag": tag,
              "program_words": depth, "program": words,
              "config": {"startup": 0, "first_delay": period if first_delay is None else first_delay, "period": period,
                         "count": count, "width": width, "lsb_first": lsb_first}}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source", type=Path)
    parser.add_argument("--out-dir", type=Path, required=True)
    parser.add_argument("--depth", type=int, choices=SIZES, default=16)
    parser.add_argument("--channel", type=int, choices=(0, 1), required=True)
    parser.add_argument("--bank", type=int, choices=(0, 1), required=True)
    parser.add_argument("--tag", type=lambda value: int(value, 0), required=True)
    parser.add_argument("--period", type=int, required=True)
    parser.add_argument("--count", type=int, default=10)
    parser.add_argument("--first-delay", type=int, help="Initial transfer delay; defaults to period")
    parser.add_argument("--width", type=int, choices=(8,16,32), default=16)
    parser.add_argument("--msb-first", action="store_true")
    args = parser.parse_args()
    try:
        source, packed, used = make_image(args.source.read_text(encoding="utf-8"), args.depth,
            args.channel, args.bank, args.tag, args.period, args.count, width=args.width,
            lsb_first=not args.msb_first, first_delay=args.first_delay)
    except (ValueError, OSError) as exc:
        parser.error(str(exc))
    args.out_dir.mkdir(parents=True, exist_ok=True)
    (args.out_dir / "source.json").write_text(json.dumps(source, indent=2)+"\n", encoding="utf-8")
    (args.out_dir / "load.json").write_text(json.dumps(packed, indent=2)+"\n", encoding="utf-8")
    (args.out_dir / "image.mem").write_text("".join(f"{word:04x}\n" for word in dev_image.vector_words(packed)), encoding="ascii")
    print(f"{used}/{args.depth} instruction words, {packed['image_words']} total words; CRC {packed['expected_crc']:04x}")


if __name__ == "__main__":
    main()
