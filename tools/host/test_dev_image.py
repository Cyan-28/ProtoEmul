"""Developer image validation plus generation of vectors for the real RTL loader."""

import argparse
import binascii
import copy
import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

import dev_image as image


def source(depth=16, configured=True, case=0):
    return {"profile": image.PROFILE, "channel": case % 2, "bank": (case // 2) % 2,
            "tag": (0xB731 + case * 117) & 65535, "program_words": depth,
            "program": [(0xFA35 ^ (i * 1093) ^ (case * 1979)) & 65535 for i in range(depth)],
            "config": {"startup": 0x8123 + case, "first_delay": 11 + case,
                       "period": 23 + case, "count": 8 + case,
                       "width": (8, 16, 32)[case % 3], "lsb_first": bool(case % 2)} if configured else None}


class ImageChecks(unittest.TestCase):
    def test_crc_known_answer_and_envelope(self):
        self.assertEqual(binascii.crc_hqx(b"123456789", 0xFFFF), 0x29B1)
        result = image.pack(source())
        self.assertEqual(bytes.fromhex(result["checksum_envelope_hex"])[:6], b"\xa1\x00\x00\x14\xb7\x31")
        self.assertEqual(result["words"][-4:], [0x8123, 11, 23, 8])
        self.assertEqual(len(result["commands"]), 22)
        self.assertEqual([c["index"] for c in result["commands"][1:-1]], list(range(20)))

    def test_all_supported_profiles(self):
        for depth in (16, 32):
            for configured in (False, True):
                for case in range(8):
                    doc = image.pack(source(depth, configured, case))
                    self.assertEqual(doc["image_words"], depth + 4 * configured)
                    self.assertEqual(len(image.vector_words(doc)), doc["image_words"] + 4)
                    if configured:
                        self.assertEqual(doc["words"][-1], (8 + case) | ((case % 3) << 6) | ((case % 2) << 8))

    def test_invalid_input(self):
        mutations = [("channel", True), ("bank", 2), ("tag", -1), ("tag", 65536),
                     ("program_words", 17), ("program", [0] * 15), ("program", [0] * 17),
                     ("program", [65536] * 16), ("profile", "unknown"), ("config", {})]
        for key, value in mutations:
            doc = source()
            doc[key] = value
            with self.subTest(key=key, value=value), self.assertRaises(ValueError):
                image.pack(doc)
        for key, value in [("period", 0), ("count", 64), ("width", 24), ("lsb_first", 1)]:
            doc = source()
            doc["config"][key] = value
            with self.subTest(key=key), self.assertRaises(ValueError):
                image.pack(doc)
        doc = source()
        doc["unknown"] = 0
        with self.assertRaises(ValueError):
            image.pack(doc)

    def test_config_boundaries(self):
        doc = source()
        doc["config"].update(startup=65535, first_delay=65535, period=65535,
                             count=63, width=32, lsb_first=True)
        self.assertEqual(image.pack(doc)["words"][-4:], [65535, 65535, 65535, 0x1BF])
        doc["config"].update(startup=0, first_delay=1, period=1, count=1, width=8, lsb_first=False)
        self.assertEqual(image.pack(doc)["words"][-4:], [0, 1, 1, 1])

    def test_hex_input_and_metadata_binding(self):
        original = source()
        hex_doc = copy.deepcopy(original)
        hex_doc["tag"] = hex(original["tag"])
        hex_doc["program"] = [hex(word) for word in original["program"]]
        self.assertEqual(image.pack(original), image.pack(hex_doc))
        crc = image.pack(original)["expected_crc"]
        for field in ("channel", "bank", "tag"):
            other = copy.deepcopy(original)
            other[field] ^= 1
            self.assertNotEqual(image.pack(other)["expected_crc"], crc)
        other = copy.deepcopy(original)
        other["config"]["period"] ^= 1
        self.assertNotEqual(image.pack(other)["expected_crc"], crc)

    def test_cli_outputs_and_rejects_duplicates(self):
        with tempfile.TemporaryDirectory() as folder:
            path = Path(folder)
            spec, out, mem = (path / name for name in ("input.json", "output.json", "image.mem"))
            spec.write_text(json.dumps(source()), encoding="utf-8")
            with patch("builtins.print"):
                self.assertEqual(image.main([str(spec), "--output", str(out), "--mem", str(mem)]), 0)
            self.assertEqual(json.loads(out.read_text()), image.pack(source()))
            self.assertEqual([int(line, 16) for line in mem.read_text().splitlines()], image.vector_words(image.pack(source())))
            spec.write_text('{"bank":0,"bank":1}', encoding="utf-8")
            with patch("sys.stderr"), self.assertRaises(SystemExit) as error:
                image.main([str(spec), "--output", str(out)])
            self.assertEqual(error.exception.code, 2)


def generate(folder):
    folder.mkdir(parents=True, exist_ok=True)
    for depth in (16, 32):
        for configured in (False, True):
            images = [image.pack(source(depth, configured, case)) for case in range(8)]
            stem = f"{depth}_{4 if configured else 0}"
            (folder / (stem + ".mem")).write_text(
                "".join(f"{word:04x}\n" for doc in images for word in image.vector_words(doc)), encoding="ascii")
            (folder / (stem + ".json")).write_text(json.dumps(images, indent=2) + "\n", encoding="utf-8")


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--generate", type=Path, required=True)
    args = parser.parse_args()
    generate(args.generate)
