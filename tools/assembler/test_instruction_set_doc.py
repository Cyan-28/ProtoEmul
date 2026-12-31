"""docs/instruction-set.md must list every instruction, with examples that assemble as shown."""
from pathlib import Path
import re
import unittest

import proto_asm

TEXT = (Path(__file__).resolve().parents[2] / "docs/instruction-set.md").read_text(encoding="utf-8")
ROWS = re.findall(r"^\| (`.+?) \|.*\| `([^`]+)` \| `([0-9a-f]{4})` \|$", TEXT, re.M)


class InstructionSetDoc(unittest.TestCase):
    def test_examples(self):
        self.assertGreater(len(ROWS), 30)
        for names, example, word in ROWS:
            self.assertEqual(f"{proto_asm.assemble(example, 56)[0][0]:04x}", word, example)
            self.assertIn(example.split()[0], names)

    def test_nothing_missing(self):
        source = Path(proto_asm.__file__).read_text(encoding="utf-8")
        body = source[source.index("simple = {"):source.index("unknown instruction")]
        known = set(re.findall(r'"([A-Z][A-Z0-9]+)"', body))
        listed = {word for names, _, _ in ROWS for word in re.findall(r"`([A-Z0-9]+)", names)}
        self.assertEqual(known, listed)


if __name__ == "__main__":
    unittest.main()
