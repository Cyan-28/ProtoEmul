"""A USB keyboard on the chip: descriptors and key reports for UsbFirmware."""
from usb_firmware import UsbFirmware

# USB HID 1.11 appendix B and E: the standard boot keyboard.
REPORT_MAP = bytes.fromhex(
    "05010906a1010507" "19e029e715002501" "7501950881029501" "7508810195057501"
    "0508190129059102" "9501750391019506" "7508150025650507" "190029658100c0")
DEVICE = bytes.fromhex("1201100100000008" "0912020000010102" "0001")
CONFIG = (bytes.fromhex("09022200010100a032" "090400000103010100" "092111010001223f00")
          + bytes.fromhex("0705810308000a"))
NAME = "Protocol chip keyboard"

SHIFT = 0x02
KEYS = {" ": (0, 0x2C), "\n": (0, 0x28), "-": (0, 0x2D), ".": (0, 0x37), ",": (0, 0x36), "/": (0, 0x38),
        "!": (SHIFT, 0x1E), "?": (SHIFT, 0x38), "0": (0, 0x27)}
KEYS |= {str(n): (0, 0x1D + n) for n in range(1, 10)}
KEYS |= {chr(97 + n): (0, 4 + n) for n in range(26)}
KEYS |= {chr(65 + n): (SHIFT, 4 + n) for n in range(26)}


def text(value):
    data = value.encode("utf-16-le")
    return bytes([len(data) + 2, 3]) + data


class UsbKeyboard(UsbFirmware):
    def __init__(self, client, channel, **options):
        super().__init__(client, channel, {
            0x0100: DEVICE, 0x0200: CONFIG, 0x0300: bytes.fromhex("04030904"),
            0x0301: text("ProtoEmul"), 0x0302: text(NAME), 0x2100: CONFIG[18:27], 0x2200: REPORT_MAP}, reports=True, **options)
        self.lights = 0

    def type(self, words):
        for character in words:
            modifier, key = KEYS[character]
            self.report([modifier, 0, key, 0, 0, 0, 0, 0])
            self.report(bytes(8))  # every key released

    def on_write(self, kind, request, value, written):
        if (kind, request) == (0x21, 9) and written:
            self.lights = written[0]  # bit 0 num lock, bit 1 caps lock
        return kind == 0x21 and request in (9, 10, 11)  # report, idle rate, protocol

    def read(self, kind, request, value):
        if (kind, request) == (0xA1, 1):
            return bytes(8)
        return super().read(kind, request, value)
