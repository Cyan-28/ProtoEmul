"""Requests for programs/tm1637.asm and the meaning of its replies. The wire is least significant bit first;
the program does that itself for writes, but key bits arrive the other way up and are turned round here."""

OK, NACK, STUCK, NOT_LOADED = 2, 3, 4, 5        # reply bytes
KEYS = bytes([0])                               # request: read the key scan byte


def transaction(*data):
    """Start, these bytes, stop."""
    if not 1 <= len(data) <= 255:
        raise ValueError("a transaction has 1 to 255 bytes")
    return bytes([len(data), *data])


def display(segments, address=0):
    """Write digits from `address` on, with the address counting up. Two requests."""
    if not 0 <= address <= 5 or not 1 <= len(segments) <= 6 - address:
        raise ValueError("the six registers are addresses 0 to 5")
    return [transaction(0x40), transaction(0xC0 | address, *segments)]


def digit(address, segments):
    """Write one register, fixed address. Two requests."""
    if not 0 <= address <= 5:
        raise ValueError("the six registers are addresses 0 to 5")
    return [transaction(0x44), transaction(0xC0 | address, segments)]


def control(on=True, brightness=7):
    """Display control: brightness 0 to 7 is a pulse width of 1, 2, 4, 10, 11, 12, 13 or 14 sixteenths."""
    if not 0 <= brightness <= 7:
        raise ValueError("brightness is 0 to 7")
    return transaction(0x80 | (8 if on else 0) | brightness)


def key(reply):
    """None for no key, else (1 or 2 for K1 or K2, segment line 1 to 8)."""
    if reply in (NACK, STUCK, NOT_LOADED):
        raise ValueError(f"the keys were not read: {reply}")
    code = int(f"{reply:08b}"[::-1], 2)         # the byte as the datasheet prints it
    if code == 0xFF:
        return None
    if 0xF0 <= code <= 0xF7:
        return 1, 0xF8 - code
    if 0xE8 <= code <= 0xEF:
        return 2, 0xF0 - code
    raise ValueError(f"not a key code: {code:#04x}")
