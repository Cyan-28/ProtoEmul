"""Host half of programs/dshot600.asm and dshot600_bidir.asm: frames, check words and the eRPM reply."""
import line_config

SETTINGS = dict(first_delay=36, period=17, width=16, lsb_first=False)    # 60 MHz
FULL_SETTINGS = dict(SETTINGS, width=32)                                # dshot600_full.asm
STOP = 0                                                                # throttle 0; 1-47 are commands

# Bidirectional reply, in clocks of 60 MHz: the chip samples it 16 times, 17 apart, in seven groups.
FIRST, GROUP, SAMPLE, REPLY_BIT = 39, 292, 17, 80                       # 80 clocks: 750 kbit/s
GCR = [0x19, 0x1B, 0x12, 0x13, 0x1D, 0x15, 0x16, 0x17, 0x1A, 0x09, 0x0A, 0x0B, 0x1E, 0x0D, 0x0E, 0x0F]


def checksum(value):
    return (value ^ (value >> 4) ^ (value >> 8)) & 15


def frame(throttle, telemetry=False, bidir=False):
    """The 16 bits, most significant first: throttle, telemetry request, checksum (inverted if bidir)."""
    if not 0 <= throttle <= 2047:
        raise ValueError("throttle is 0..2047")
    value = (throttle << 1) | int(telemetry)
    return (value << 4) | (checksum(value) ^ (15 if bidir else 0))


def message(throttle, telemetry=False, bidir=False):
    """The three bytes to queue in one write. The bidirectional program takes the line levels, inverted."""
    word = frame(throttle, telemetry, bidir) ^ (0xFFFF if bidir else 0)
    return [2, word >> 8, word & 255]


def decode_reply(data):
    """14 bytes from the chip to the 12-bit eRPM field, or None if the reply is damaged.

    The speed controller's clock may differ from the chip's, so the bit length is fitted to the edges.
    The reply's checksum is inverted, as Betaflight's decoder expects.
    """
    samples = []
    for group in range(7):
        word = data[2 * group] | data[2 * group + 1] << 8
        samples += [(FIRST + group * GROUP + n * SAMPLE, (word >> (15 - n)) & 1) for n in range(16)]
    edges, level, last = [], 0, 0                   # the chip started on the fall of the start bit
    for time, value in samples:
        if value != level:
            edges.append((last + time) / 2)
            level = value
        last = time
    best = None
    for half in range(2 * 68, 2 * 93):              # bit lengths within 15% of nominal
        bit = half / 2
        for start in range(-8, 9, 2):
            places = [round((edge - start) / bit) for edge in edges]
            kept = [(edge, n) for edge, n in zip(edges, places) if n <= 20]
            if any(b <= a for a, b in zip([0] + places, places)):
                continue
            error = sum((edge - start - n * bit) ** 2 for edge, n in kept) / max(len(kept), 1)
            error += ((bit - REPLY_BIT) / 40) ** 2 + (start / 40) ** 2      # prefer nominal
            if best is None or error < best[0]:
                best = error, {n for _, n in kept}
    if best is None:
        return None
    line, level = 0, 0
    for n in range(21):
        level ^= n in best[1]
        line = line << 1 | level
    coded = (line ^ (line >> 1)) & 0xFFFFF
    codes = [(coded >> shift) & 31 for shift in (15, 10, 5, 0)]
    if not all(code in GCR for code in codes):
        return None
    word = sum(GCR.index(code) << shift for code, shift in zip(codes, (12, 8, 4, 0)))
    return word >> 4 if checksum(word >> 4) ^ (word & 15) == 15 else None


def erpm(value):
    """Electrical revolutions a minute from the 12-bit field: 3 bits of shift, 9 of period in us."""
    period = (value & 511) << (value >> 9)
    return 0 if value == 0xFFF or not period else 60_000_000 / period


def check_words():
    """A CRC whose value after exactly 16 zero bits is the residue: the programs' bit counter."""
    crc = 0xFFFF
    for _ in range(16):
        crc = (crc >> 1) ^ (0xA001 if crc & 1 else 0)
    return line_config.words(2, 1, line_config.NRZ, poly=0xA001, residue=crc, crc_bits=16, crc_invert=False)


def setup(client, channel):
    """Once after reset, with the channel's packet engine off. The words outlast program swaps."""
    for index, word in enumerate(check_words()):
        client.line_word(index, word, channel)
