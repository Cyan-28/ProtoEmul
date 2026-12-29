"""The ready-made programs must stay what the host makes of their sources."""
from pathlib import Path
import sys
import unittest

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "tools/assembler"))
from line_config import ethernet_at_60_mhz  # noqa: E402
from proto_asm import assemble_halves  # noqa: E402
from usb_firmware import for_full_speed  # noqa: E402


def program(name):
    return (ROOT / f"programs/{name}.asm").read_text(encoding="utf-8")


def code(text):
    """The lines that count: no comments, blank lines or extra spaces."""
    lines = [" ".join(line.split(";")[0].split()) for line in text.splitlines()]
    return [line for line in lines if line]


class ReadyMade(unittest.TestCase):
    def check(self, name, made):
        self.assertEqual(code(program(name)), code(made))
        self.assertEqual(assemble_halves(program(name), 48), assemble_halves(made, 48))

    def test_full_speed_usb(self):
        self.check("usb_device_full_speed", for_full_speed(program("usb_device")))

    def test_ethernet_at_60_mhz(self):
        self.check("ethernet_10base_t_60mhz", ethernet_at_60_mhz(program("ethernet_10base_t")))

    def test_a_difference_is_noticed(self):
        with self.assertRaises(AssertionError):
            self.check("usb_device_full_speed", program("usb_device"))


if __name__ == "__main__":
    unittest.main()
