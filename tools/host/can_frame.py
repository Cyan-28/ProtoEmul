"""Host half of programs/can_tx.asm and can_listen.asm: CAN 2.0A frames as line bits."""


def crc15(bits):
    crc = 0
    for bit in bits:
        crc = ((crc << 1) & 0x7FFF) ^ (0x4599 if (crc >> 14) ^ bit else 0)
    return crc


def stuff(bits):
    out, run = [], 0
    for bit in bits:
        run = run + 1 if out and out[-1] == bit else 1
        out.append(bit)
        if run == 5:
            out.append(1 - bit)
            run = 1
    return out


def number(value, width):
    return [(value >> i) & 1 for i in range(width - 1, -1, -1)]


def line_bits(identifier, data, remote=False, length=None):
    """The bits from the start bit up to the ACK slot, whose index is the length returned less one.

    A remote frame has the length of its data, but not the data.
    """
    length = len(data) if length is None else length
    body = [0] + number(identifier, 11) + [int(remote), 0, 0] + number(length, 4)
    for byte in [] if remote else data:
        body += number(byte, 8)
    return stuff(body + number(crc15(body), 15)) + [1, 1]


def message(bits):
    """Bytes for can_tx: a count to wait for, then the bits with ACK delimiter and end of frame."""
    bits = bits + [1] * 8
    bits += [1] * (-len(bits) % 8)
    data = [int("".join(map(str, bits[i:i + 8])), 2) for i in range(0, len(bits), 8)]
    return [min(15, len(data))] + data


def outcome(bits, sent, left, reply):
    """What became of a frame, from the program's three bytes and the bytes left unsent."""
    value = int.from_bytes(bytes(reply), "little")
    if not value:
        return "no acknowledgement", None
    k = value.bit_length() - 9
    position = 8 * (sent - left - 1) + k - 1
    if position == len(bits) - 1:
        return "acknowledged", position
    return ("arbitration lost" if 1 <= position < 15 and bits[position] else "error"), position


def parse(data):
    """(identifier, data) from can_listen's bytes for one frame, or None if it is damaged."""
    bits = [b for byte in data for b in number(byte, 8)] + [1] * 8
    out, run, i = [], 0, 0
    need = None
    while need is None or len(out) < need:
        if i >= len(bits):
            return None
        bit = bits[i]
        i += 1
        run = run + 1 if out and bit == last else 1
        last = bit
        if run == 6:
            return None
        out.append(bit)
        if run == 5 and i < len(bits):
            if bits[i] == bit:
                return None
            last, run = bits[i], 1
            i += 1
        if len(out) == 19:
            length = min(8, int("".join(map(str, out[15:19])), 2))
            need = 19 + 8 * (0 if out[12] else length) + 15
    if crc15(out[:-15]) != int("".join(map(str, out[-15:])), 2):
        return None
    payload = out[19:-15]
    return (int("".join(map(str, out[1:12])), 2),
            [int("".join(map(str, payload[n:n + 8])), 2) for n in range(0, len(payload), 8)])
