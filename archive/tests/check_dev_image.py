"""Independent verification of the development image profile and its checksum.

Answers the host-image handoff's ask: decode the profile and consume the generated
JSON using an INDEPENDENT CRC reference. It also closes the checksum-ORDER gap
recorded in reports/claude-verification-status.md section 4h, which the loader
formal harness pins only as a comparison, not as a serialization order.

This file does NOT import tools/host/dev_image.py and does not call any GPT code.
Everything is recomputed from the documented contract:

  - 16-bit words are fed high byte first, then low byte.
  - Envelope order: header, total payload length, tag, then every payload word
    including configuration.
  - header = 0xa100 | (channel << 1) | bank
  - CRC-16 with polynomial 0x1021, initial value 0xffff, no reflection, no final
    XOR (the CRC-16/CCITT-FALSE parameters).

Usage:
  python tests/check_dev_image.py build/host-image/example.json
"""
import json
import sys


def crc16_ccitt_false(data: bytes) -> int:
    """Independent bitwise CRC-16/CCITT-FALSE. Deliberately naive, not table-driven,
    so it is obviously the specified algorithm rather than a copied optimisation."""
    crc = 0xFFFF
    for byte in data:
        crc ^= byte << 8
        for _ in range(8):
            if crc & 0x8000:
                crc = ((crc << 1) ^ 0x1021) & 0xFFFF
            else:
                crc = (crc << 1) & 0xFFFF
    return crc


def build_envelope(channel: int, bank: int, tag: int, words: list) -> bytes:
    """Rebuild the checksum envelope from the documented order, big-endian per word."""
    header = 0xA100 | (channel << 1) | bank
    sequence = [header, len(words), tag] + list(words)
    out = bytearray()
    for w in sequence:
        if not 0 <= w <= 0xFFFF:
            raise ValueError("word out of 16-bit range: %r" % (w,))
        out.append((w >> 8) & 0xFF)   # high byte first
        out.append(w & 0xFF)          # then low byte
    return bytes(out)


def main(path: str) -> int:
    doc = json.load(open(path, encoding="utf-8"))
    failures = []

    def check(cond, msg):
        if cond:
            print("  ok   %s" % msg)
        else:
            failures.append(msg)
            print("  FAIL %s" % msg)

    print("independent check of %s" % path)

    # Profile identity.
    check(doc.get("profile") == "pe-development-image-v1",
          "profile is pe-development-image-v1")

    channel = doc["channel"]
    bank = doc["bank"]
    tag = doc["tag"]
    words = doc["words"]
    program_words = doc["program_words"]
    config_words = doc["config_words"]

    # Structural expectations from the contract.
    check(channel in (0, 1), "channel is 0 or 1")
    check(bank in (0, 1), "bank is 0 or 1")
    check(0 <= tag <= 0xFFFF, "tag fits 16 bits")
    check(program_words in (16, 32), "program_words is 16 or 32")
    check(len(words) == program_words + config_words,
          "word count equals program_words + config_words (%d)" % len(words))
    check(doc["image_words"] == len(words), "image_words agrees with the word list")
    check(all(0 <= w <= 0xFFFF for w in words), "every payload word fits 16 bits")

    # Envelope rebuilt independently from the documented ORDER.
    envelope = build_envelope(channel, bank, tag, words)
    stated_hex = doc.get("checksum_envelope_hex", "")
    check(envelope.hex() == stated_hex,
          "recomputed envelope matches the stated envelope byte for byte")

    # This is the ORDER check: the first three words must be header, length, tag,
    # each high byte before low byte.
    expected_header = 0xA100 | (channel << 1) | bank
    check(envelope[0] == (expected_header >> 8) & 0xFF
          and envelope[1] == expected_header & 0xFF,
          "envelope begins with the header, high byte first (0x%04x)" % expected_header)
    check(envelope[2] == (len(words) >> 8) & 0xFF and envelope[3] == len(words) & 0xFF,
          "payload length follows the header, high byte first (%d)" % len(words))
    check(envelope[4] == (tag >> 8) & 0xFF and envelope[5] == tag & 0xFF,
          "tag follows the length, high byte first (0x%04x)" % tag)

    # Independent CRC over that envelope.
    crc = crc16_ccitt_false(envelope)
    check(crc == doc["expected_crc"],
          "independent CRC 0x%04x matches stated expected_crc 0x%04x"
          % (crc, doc["expected_crc"]))

    # A wrong order must produce a different CRC, otherwise the order is not
    # actually pinned by the checksum and the ok above would be vacuous.
    swapped = bytearray(envelope)
    swapped[0], swapped[1] = swapped[1], swapped[0]
    check(crc16_ccitt_false(bytes(swapped)) != crc,
          "swapping the header bytes changes the CRC, so byte order is pinned")

    if len(words) >= 2:
        reordered = list(words)
        reordered[0], reordered[1] = reordered[1], reordered[0]
        if reordered != list(words):
            check(crc16_ccitt_false(build_envelope(channel, bank, tag, reordered)) != crc,
                  "swapping two payload words changes the CRC, so word order is pinned")

    # Command stream, if present, must carry exactly the payload in order.
    if isinstance(doc.get("commands"), list):
        data_words = [c.get("data") for c in doc["commands"] if c.get("op") == "WORD"]
        if data_words:
            check(data_words == list(words),
                  "WORD commands carry the payload in the same order")

    print()
    if failures:
        print("FAIL check_dev_image: %d failure(s)" % len(failures))
        return 1
    print("PASS check_dev_image: profile, envelope order and independent CRC agree")
    return 0


if __name__ == "__main__":
    if len(sys.argv) != 2:
        print("usage: check_dev_image.py <packed-image.json>")
        raise SystemExit(2)
    raise SystemExit(main(sys.argv[1]))
