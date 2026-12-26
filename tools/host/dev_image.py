"""Pack the existing development loader profile, not executable ISA or SPI bytes."""

import argparse
import binascii
import hashlib
import json
from pathlib import Path


PROFILE = "pe-development-image-v1"


def fields(value, required, where):
    if not isinstance(value, dict) or set(value) != set(required):
        raise ValueError(f"{where}: expected exactly {', '.join(sorted(required))}")


def integer(value, low, high, where):
    if isinstance(value, str):
        try:
            value = int(value, 0)
        except ValueError:
            raise ValueError(f"{where}: invalid integer") from None
    if type(value) is not int or not low <= value <= high:
        raise ValueError(f"{where}: expected integer {low}..{high}")
    return value


def pack(source):
    fields(source, {"profile", "channel", "bank", "tag", "program_words",
                    "program", "config"}, "image")
    if source["profile"] != PROFILE:
        raise ValueError(f"unsupported profile; expected {PROFILE}")
    channel = integer(source["channel"], 0, 1, "channel")
    bank = integer(source["bank"], 0, 1, "bank")
    tag = integer(source["tag"], 0, 65535, "tag")
    depth = integer(source["program_words"], 16, 64, "program_words")
    if depth not in (16, 32, 48, 64):
        raise ValueError("program_words must be 16, 32, 48 or 64")
    program = source["program"]
    if not isinstance(program, list) or len(program) != depth:
        raise ValueError(f"program must contain exactly {depth} words; no implicit padding")
    words = [integer(word, 0, 65535, f"program[{i}]") for i, word in enumerate(program)]
    config = source["config"]
    if config is not None:
        fields(config, {"startup", "first_delay", "period", "count", "width", "lsb_first"}, "config")
        startup = integer(config["startup"], 0, 65535, "startup")
        delay = integer(config["first_delay"], 1, 65535, "first_delay")
        period = integer(config["period"], 1, 65535, "period")
        count = integer(config["count"], 1, 63, "count")
        width = integer(config["width"], 8, 32, "width")
        if width not in (8, 16, 32):
            raise ValueError("width must be 8, 16 or 32")
        if type(config["lsb_first"]) is not bool:
            raise ValueError("lsb_first must be a JSON boolean")
        # The fixture has a six-bit count, independent of SHIFT width.
        format_word = count | ({8: 0, 16: 1, 32: 2}[width] << 6) | (int(config["lsb_first"]) << 8)
        words.extend([startup, delay, period, format_word])
    envelope = [0xA100 | (channel << 1) | bank, len(words), tag] + words
    checksum_bytes = b"".join(word.to_bytes(2, "big") for word in envelope)
    checksum = binascii.crc_hqx(checksum_bytes, 0xFFFF)
    commands = [{"operation": "BEGIN", "operation_i": 0, "bank": bank,
                 "tag": tag, "expected_crc": checksum}]
    commands += [{"operation": "WORD", "operation_i": 1, "bank": bank,
                  "index": i, "data": word} for i, word in enumerate(words)]
    commands.append({"operation": "FINISH", "operation_i": 2, "bank": bank})
    return {"profile": PROFILE, "channel": channel, "bank": bank, "tag": tag,
            "program_words": depth, "config_words": len(words) - depth,
            "image_words": len(words), "words": words, "expected_crc": checksum,
            "checksum_envelope_hex": checksum_bytes.hex(),
            "checksum_envelope_sha256": hashlib.sha256(checksum_bytes).hexdigest(),
            "commands": commands}


def vector_words(image):
    """Simulation exchange only: four header words, then exactly image_words data."""
    return [image["channel"], image["bank"], image["tag"], image["expected_crc"]] + image["words"]


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source", type=Path)
    parser.add_argument("--output", required=True, type=Path, help="JSON loader transaction plan")
    parser.add_argument("--mem", type=Path, help="optional simulation vector, not a flash image")
    args = parser.parse_args(argv)
    paths = [args.source.resolve(), args.output.resolve()]
    if args.mem:
        paths.append(args.mem.resolve())
    if len(set(paths)) != len(paths):
        parser.error("source and output paths must be distinct")
    try:
        # Reject duplicate keys instead of silently accepting a last bank/tag value.
        def unique_fields(pairs):
            result = {}
            for key, value in pairs:
                if key in result:
                    raise ValueError(f"duplicate JSON key: {key}")
                result[key] = value
            return result
        image = pack(json.loads(args.source.read_text(encoding="utf-8"), object_pairs_hook=unique_fields))
    except (ValueError, OSError) as exc:
        parser.error(str(exc))
    args.output.parent.mkdir(parents=True, exist_ok=True)
    args.output.write_text(json.dumps(image, indent=2) + "\n", encoding="utf-8")
    if args.mem:
        args.mem.parent.mkdir(parents=True, exist_ok=True)
        args.mem.write_text("".join(f"{word:04x}\n" for word in vector_words(image)), encoding="ascii")
    print(f"Packed {image['image_words']} words for channel {image['channel']}, "
          f"bank {image['bank']}; CRC 0x{image['expected_crc']:04x} ({PROFILE})")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
