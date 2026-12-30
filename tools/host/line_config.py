"""Settings for the packet line engine, as the words SpiClient.line_setup sends."""

NRZ, NRZI, MANCHESTER = 0, 1, 2


def words(clock_hz, cell_hz, code, *, stuff=0, idle_level=0, eop_level=0, eop_zero=0, eop_drive=0,
          tx_skip=0, rx_skip=0, poly=0, residue=0, crc_bits=0, crc_ones=True, crc_invert=True, sync=0, high_pins=0):
    """cell_hz is the symbol rate: the bit rate, or twice that for Manchester.
    high_pins receives on pins 2 and 3; sending always uses pins 0 and 1."""
    step = round((1 << 24) * cell_hz / clock_hz)
    if step == 1 << 24:
        step -= 1  # the encoder treats all ones as one cell per clock; sending only
    elif not 0 < step <= 1 << 23:
        raise ValueError("a cell needs exactly one clock, or at least two")
    limits = dict(code=(code, 2), stuff=(stuff, 7), idle_level=(idle_level, 1), eop_level=(eop_level, 1),
                  eop_zero=(eop_zero, 15), eop_drive=(eop_drive, 15), tx_skip=(tx_skip, 15), rx_skip=(rx_skip, 15),
                  crc_bits=(crc_bits, 32), sync=(sync, 255), high_pins=(high_pins, 1), poly=(poly, 2**32 - 1), residue=(residue, 2**32 - 1))
    for name, (value, limit) in limits.items():
        if not 0 <= value <= limit:
            raise ValueError(f"{name} must be 0..{limit}")
    return [step & 0xFFFF,
            (step >> 16) | (code << 8) | (stuff << 10) | (idle_level << 13) | (eop_level << 14) | (high_pins << 15),
            eop_zero | (eop_drive << 4) | (tx_skip << 8) | (rx_skip << 12),
            poly & 0xFFFF, poly >> 16, residue & 0xFFFF, residue >> 16,
            crc_bits | (int(crc_ones) << 6) | (int(crc_invert) << 7) | (sync << 8)]


def usb_low_speed(clock_hz):
    """Pin 0 is D+, pin 1 is D-."""
    return words(clock_hz, 1.5e6, NRZI, stuff=6, eop_zero=2, eop_drive=1, tx_skip=2, rx_skip=1,
                 poly=0xA001, residue=0xB001, crc_bits=16, sync=0x80)


def usb_full_speed(clock_hz):
    """The same as low speed but for the rate and the idle level, which is D+ high. Needs 48 or 60 MHz."""
    return words(clock_hz, 12e6, NRZI, stuff=6, idle_level=1, eop_level=1, eop_zero=2, eop_drive=1,
                 tx_skip=2, rx_skip=1, poly=0xA001, residue=0xB001, crc_bits=16, sync=0x80)


def ethernet_10base_t(clock_hz):
    """Sends on pins 0 and 1 at 20 or 40 MHz. Receives on pins 2 and 3, and needs 40 or 60 MHz for that."""
    return words(clock_hz, 20e6, MANCHESTER, eop_drive=6, eop_level=1, tx_skip=8, poly=0xEDB88320,
                 residue=0xDEBB20E3, crc_bits=32, sync=0xD5, high_pins=1)


def can():
    """For the check over single bits, with the engine off: CAN's CRC-15 and its stuffing."""
    return words(2, 1, NRZ, stuff=5, poly=0x4CD1, crc_bits=15, crc_ones=False, crc_invert=False)


def can_timing(clock_hz, bit_rate):
    """The timer settings of can_node.asm. A received bit is F + 5P + 4 clocks, and starts again at edges. A sent one is 3F + 4P + 6.

    The program knows the end of a frame by 59 periods of silence. That must be over 10 bits, as fewer can follow a
    frame, and well under the 11 that part two frames, or it misses the second.
    """
    bit = round(clock_hz / bit_rate)
    if not 100 <= bit <= 4000:
        raise ValueError("can_node.asm needs 100 to 4000 clocks a bit, and the rate in bits per second")
    choices = [(abs(3 * first + 4 * period + 6 - bit) * 4 + abs(first + 5 * period + 4 - bit), first, period)
               for period in range(2, bit // 3) for first in range(1, period) if 10 * bit < 59 * period <= 10.7 * bit]
    error, first, period = min(choices, default=(bit, 0, 0))
    if abs(3 * first + 4 * period + 6 - bit) > bit / 200 or abs(first + 5 * period + 4 - bit) > bit / 50:
        raise ValueError(f"can_node.asm cannot keep time at {bit} clocks a bit")
    return dict(first_delay=first, period=period)


def ethernet_at_60_mhz(program):
    """The source of ethernet_10base_t.asm with its counted delays made right for 60 MHz."""
    for old, new in (("        NOP\n" * 3, "        NOP\n" * 5),              # 100 ns link pulse
                     ("gap:    NOP ", "gap:    NOP\n        NOP ")):      # 12.8 us between frames
        assert program.count(old) == 1
        program = program.replace(old, new)
    return program


def usb_token(address, endpoint):
    """The two token bytes as the accumulator holds them, CRC5 included."""
    value = address | (endpoint << 7)
    crc = 0x1F
    for bit in range(11):
        crc = (crc >> 1) ^ (0x14 if (crc ^ (value >> bit)) & 1 else 0)
    value |= (crc ^ 0x1F) << 11
    return ((value & 255) << 8) | (value >> 8)
