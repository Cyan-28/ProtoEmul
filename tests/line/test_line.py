"""Independent wire-level checks of pe_line_tx and pe_line_rx.

The decoders and encoders here work from recorded or generated wire levels and
share no code with the RTL. USB CRC16 is anchored to the published
GET_DESCRIPTOR(device) packet; Ethernet uses Python's CRC-32.
"""
import binascii
import random

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import FallingEdge, Timer

CLK_HZ = 40_000_000
SETUP = bytes.fromhex("8006000100004000")  # wire CRC is dd 94
random.seed(20261226)


def crc16_usb(data):
    crc = 0xFFFF
    for byte in data:
        for i in range(8):
            mix = (crc ^ (byte >> i)) & 1
            crc = (crc >> 1) ^ (0xA001 if mix else 0)
    return (crc ^ 0xFFFF).to_bytes(2, "little")


assert crc16_usb(SETUP) == bytes.fromhex("dd94")


def bits_of(data):
    return [(b >> i) & 1 for b in data for i in range(8)]


def bytes_of(bits):
    assert len(bits) % 8 == 0, f"{len(bits)} bits is not whole bytes"
    return bytes(sum(b << i for i, b in enumerate(bits[n:n + 8])) for n in range(0, len(bits), 8))


async def start(dut, **config):
    values = dict(loop=0, ext_pos=0, ext_neg=1, rx_enable=1, valid=0, last=0, data=0, step=0, code=0,
                  stuff=0, idle_level=0, eop_level=0, eop_zero=0, eop_drive=0, tx_skip=0, rx_skip=0,
                  poly=0, residue=0, init=0, crc_bits=0, sync=0x80, rst_n=0)
    values.update(config)
    for name, value in values.items():
        getattr(dut, name).value = value
    cocotb.start_soon(Clock(dut.clk, 25, unit="ns").start())
    await FallingEdge(dut.clk)
    await FallingEdge(dut.clk)
    dut.rst_n.value = 1
    for _ in range(4):
        await FallingEdge(dut.clk)


USB = dict(step=round(2**24 * 1.5e6 / CLK_HZ), code=1, stuff=6, idle_level=0, eop_zero=2, eop_drive=1,
           eop_level=0, poly=0xA001, residue=0xB001, init=0xFFFF, crc_bits=16, tx_skip=2, rx_skip=1)
ETHERNET = dict(step=2**23, code=2, eop_drive=6, eop_level=1, poly=0xEDB88320, init=0xFFFFFFFF, crc_bits=32, tx_skip=8)


async def send(dut, packet, wire, gap_at=None):
    """Offer bytes and record (pos, neg, oe) once per clock until idle again."""
    index = 0
    dut.valid.value, dut.data.value, dut.last.value = 1, packet[0], len(packet) == 1
    for _ in range(400_000):
        await Timer(1, unit="ns")
        taken = int(dut.ready.value) and int(dut.valid.value)
        await FallingEdge(dut.clk)
        wire.append((int(dut.pos.value), int(dut.neg.value), int(dut.oe.value)))
        if taken:
            index += 1
            more = index < len(packet) and index != gap_at
            dut.valid.value = int(more)
            if more:
                dut.data.value, dut.last.value = packet[index], int(index == len(packet) - 1)
        if index and not int(dut.valid.value) and not int(dut.busy.value):
            return
    raise AssertionError("transmitter never finished")


def runs(wire):
    """Driven part of the wire as [(pos, neg), clocks] runs."""
    driven = [w[:2] for w in wire if w[2]]
    first = next(i for i, w in enumerate(wire) if w[2])
    assert all(w[2] for w in wire[first:first + len(driven)]), "output enable glitched"
    out = []
    for pair in driven:
        if out and out[-1][0] == pair:
            out[-1][1] += 1
        else:
            out.append([pair, 1])
    return out


def usb_decode(wire):
    cell = CLK_HZ / 1.5e6
    segments = runs(wire)
    assert segments[-1][0] == (0, 1) and abs(segments[-1][1] / cell - 1) < 0.1, "EOP must end in one J"
    assert segments[-2][0] == (0, 0) and abs(segments[-2][1] / cell - 2) < 0.1, "EOP needs two SE0"
    bits, level, ones = [], 0, 0
    for (pos, neg), clocks in segments[:-2]:
        assert pos != neg, "SE0 or SE1 inside the packet"
        n = round(clocks / cell)
        assert n and abs(clocks - n * cell) <= 1.5, "bit width off"
        for i in range(n):
            bit = int(pos == level)
            level = pos
            if ones == 6:
                assert bit == 0, "missing stuffed bit"
                ones = 0
                continue
            ones = ones + 1 if bit else 0
            bits.append(bit)
    assert ones < 6, "a trailing run of six ones needs a stuffed bit"
    return bytes_of(bits)


@cocotb.test()
async def usb_transmit(dut):
    await start(dut, **USB)
    payloads = [SETUP, b"", b"\xff" * 8, b"\x00" * 8, b"\x7f\xfe\xff\x3f"]
    # Random data, plus one whose CRC ends in six ones: the trailing-stuff case.
    payloads += [random.randbytes(random.randint(1, 8)) for _ in range(25)]
    while True:
        tail = random.randbytes(8)
        if crc16_usb(tail)[1] >> 2 == 0x3F:
            payloads.append(tail)
            break
    for payload in payloads:
        wire = []
        await send(dut, b"\x80\xc3" + payload, wire)
        assert usb_decode(wire) == b"\x80\xc3" + payload + crc16_usb(payload), payload.hex()
        assert not int(dut.underrun.value)


@cocotb.test()
async def usb_handshake_has_no_crc(dut):
    await start(dut, **{**USB, "crc_bits": 0})
    wire = []
    await send(dut, b"\x80\xd2", wire)
    assert usb_decode(wire) == b"\x80\xd2"


@cocotb.test()
@cocotb.parametrize(cell=[1, 2])
async def ethernet_transmit(dut, cell):
    """cell is the clocks per half bit: 20 and 40 MHz system clocks."""
    await start(dut, **{**ETHERNET, "step": min(2**24 // cell, 2**24 - 1)})
    for size in (60, 61, 200, 1514):
        frame = random.randbytes(size)
        wire = []
        await send(dut, b"\x55" * 7 + b"\xd5" + frame, wire)
        levels = [w[0] for w in wire if w[2]]
        assert all(w[0] != w[1] for w in wire if w[2]), "pair must stay differential"
        nbits = 8 * (8 + size + 4)
        assert len(levels) == (2 * nbits + 6) * cell, "steady half bits, then 300 ns of idle marker"
        assert all(levels[2 * nbits * cell:]), "end marker must be high"
        bits = []
        for n in range(nbits):
            first, second = (levels[k * cell:(k + 1) * cell] for k in (2 * n, 2 * n + 1))
            assert len(set(first)) == len(set(second)) == 1 and first[0] != second[0], "no mid-bit transition"
            bits.append(second[0])
        got = bytes_of(bits)
        assert got[:8] == b"\x55" * 7 + b"\xd5" and got[8:-4] == frame
        assert got[-4:] == binascii.crc32(frame).to_bytes(4, "little")


@cocotb.test()
async def underrun_is_reported(dut):
    await start(dut, **USB)
    await send(dut, b"\x80\xc3\x01\x02\x03", [], gap_at=3)
    assert int(dut.underrun.value) == 1
    wire = []
    await send(dut, b"\x80\xc3\x01", wire)
    assert int(dut.underrun.value) == 0 and usb_decode(wire)[2:3] == b"\x01"


async def collect(dut, got):
    data = bytearray()
    while True:
        await FallingEdge(dut.clk)
        if int(dut.rx_valid.value):
            data.append(int(dut.rx_data.value))
        if int(dut.done.value):
            got.append((bytes(data), int(dut.ok.value)))
            data.clear()


def usb_levels(raw, drop_stuff=False, stuff_ones=False):
    """Pair levels per bit, encoded from scratch."""
    level, ones, out = 0, 0, []
    for bit in bits_of(b"\x80" + raw):
        level = level if bit else 1 - level
        out.append((level, 1 - level))
        ones = ones + 1 if bit else 0
        if ones == 6 and not drop_stuff:
            # stuff_ones: right length and CRC, so only the stuffing rule can object.
            level, ones = level if stuff_ones else 1 - level, 0
            out.append((level, 1 - level))
    return out + [(0, 0), (0, 0), (0, 1)]


async def drive(dut, levels, bit_ns, jitter=0.0):
    for pos, neg in levels:
        dut.ext_pos.value, dut.ext_neg.value = pos, neg
        await Timer(round(1000 * (bit_ns + random.uniform(-jitter, jitter))), unit="ps")
    dut.ext_pos.value, dut.ext_neg.value = 0, 1
    await Timer(round(1000 * (3 * bit_ns + random.uniform(0, 25))), unit="ps")


@cocotb.test()
async def usb_receive(dut):
    await start(dut, **USB)
    got = []
    cocotb.start_soon(collect(dut, got))
    nominal = 1e9 / 1.5e6
    for error in (-0.015, 0, 0.015):  # low-speed rate tolerance
        for payload in [SETUP, b"\xff" * 8, b"\x00" * 8] + [random.randbytes(8) for _ in range(8)]:
            raw = b"\xc3" + payload + crc16_usb(payload)
            got.clear()
            await drive(dut, usb_levels(raw), nominal * (1 + error), jitter=30)
            assert got == [(raw, 1)], (error, payload.hex(), got)


@cocotb.test()
async def usb_receive_rejects_damage(dut):
    await start(dut, **USB)
    got = []
    cocotb.start_soon(collect(dut, got))
    nominal = 1e9 / 1.5e6
    good = b"\xc3" + SETUP + crc16_usb(SETUP)
    for bit in range(8, 8 * len(good), 5):  # any flipped payload or CRC bit
        bad = bytearray(good)
        bad[bit // 8] ^= 1 << (bit % 8)
        got.clear()
        await drive(dut, usb_levels(bytes(bad)), nominal)
        assert len(got) == 1 and got[0][1] == 0, f"accepted damage at bit {bit}"
    raw = b"\xc3" + b"\xff" * 8 + crc16_usb(b"\xff" * 8)
    got.clear()
    await drive(dut, usb_levels(raw, drop_stuff=True), nominal)
    assert got and all(ok == 0 for _, ok in got), "accepted a stuffing violation"
    got.clear()
    truncated = usb_levels(good)
    await drive(dut, truncated[:40] + [(0, 0), (0, 0), (0, 1)], nominal)
    assert got and got[0][1] == 0, "accepted a truncated packet"
    got.clear()
    await drive(dut, usb_levels(good), nominal)
    assert got == [(good, 1)], "did not recover after damage"


@cocotb.test()
async def usb_loopback(dut):
    await start(dut, **USB, loop=1)
    got = []
    cocotb.start_soon(collect(dut, got))
    for _ in range(10):
        payload = random.randbytes(8)
        got.clear()
        await send(dut, b"\x80\x4b" + payload, [])
        assert got == [(b"\x4b" + payload + crc16_usb(payload), 1)]


@cocotb.test()
async def usb_receive_rejects_wrong_stuffed_bit(dut):
    await start(dut, **USB)
    got = []
    cocotb.start_soon(collect(dut, got))
    payload = b"\xff\x00\x12"
    raw = b"\xc3" + payload + crc16_usb(payload)
    for bad in (False, True):
        got.clear()
        await drive(dut, usb_levels(raw, stuff_ones=bad), 1e9 / 1.5e6)
        assert got == [(raw, int(not bad))], got
