"""Nintendo 64 bytes for programs/n64_console.asm and programs/n64_controller.asm."""

IDENTIFY, POLL, RESET = 0x00, 0x01, 0xFF
REPLY = {IDENTIFY: 3, POLL: 4, RESET: 3}
BUTTONS = ("A", "B", "Z", "START", "UP", "DOWN", "LEFT", "RIGHT",
           "RST", None, "L", "R", "C_UP", "C_DOWN", "C_LEFT", "C_RIGHT")


def command(code):
    """What the console program wants queued for one exchange."""
    return bytes([REPLY[code], code])


def reply(code, data):
    """Check the REPLY[code] + 1 bytes read back; the bytes, or None if the exchange failed."""
    assert len(data) == REPLY[code] + 1, "read the reply and its status"
    return bytes(data[:-1]) if data[-1] in (0x3F, 0x7F) else None


def state(*buttons, x=0, y=0):
    """Four bytes for the controller program. Queue them with one write, so that they arrive whole."""
    bits = sum(0x8000 >> BUTTONS.index(name) for name in set(buttons))
    return bytes([bits >> 8, bits & 255, x & 255, y & 255])
