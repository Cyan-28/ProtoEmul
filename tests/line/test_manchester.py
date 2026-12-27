"""Ethernet receive at the packet engine's pins, from an encoder that shares no code with the RTL."""
import binascii
import os
from pathlib import Path
import random
import sys

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import FallingEdge, Timer

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "tools/host"))
import line_config

JITTER = float(os.environ.get("JITTER_NS", "9"))
FRAMES = int(os.environ.get("FRAMES", "40"))
CLOCK_NS = float(os.environ.get("CLOCK_NS", "25"))


def frame_bits(body, crc=None):
    raw = b"\x55" * 7 + b"\xd5" + body + (binascii.crc32(body).to_bytes(4, "little") if crc is None else crc)
    return [(b >> i) & 1 for b in raw for i in range(8)]


async def drive(dut, bits, ppm=0, jitter=0.0, invert=0):
    """Pins 2 and 3 carry the pair. Each edge moves by up to jitter; errors do not add up."""
    cell = 100 * (1 + ppm * 1e-6)
    await Timer(random.randint(1, 100_000), unit="ps")
    levels, edges = [v ^ invert for b in bits for v in (1 - b, b)], []
    last = 0
    for i, level in enumerate(levels):
        if level != last:
            edges.append((i * cell / 2 + jitter + random.uniform(-jitter, jitter), level))
            last = level
    end = len(levels) * cell / 2 + jitter
    if not last:
        edges.append((end, 1))              # the end marker is 300 ns high
    edges.append((end + 300, 0))
    now = 0
    for at, level in edges:
        at = round(at * 1000)
        await Timer(at - now, unit="ps")
        now = at
        dut.pins.value = 0b0100 if level else 0b1000
    dut.pins.value = 0b1000
    await Timer(1000, unit="ns")


async def start(dut):
    for name in ("rst_n", "config_write", "config_index", "config_data", "next", "get"):
        getattr(dut, name).value = 0
    dut.pins.value = 0b1000
    cocotb.start_soon(Clock(dut.clk, round(CLOCK_NS * 1000), unit="ps").start())
    for _ in range(3):
        await FallingEdge(dut.clk)
    dut.rst_n.value = 1
    for index, word in enumerate(line_config.ethernet_10base_t(1e9 / CLOCK_NS) + [0, 0, 1]):
        dut.config_write.value, dut.config_index.value, dut.config_data.value = 1, index, word
        await FallingEdge(dut.clk)
    dut.config_write.value = 0


async def collect(dut, got):
    """Behaves like a program: LNEXT, then LGET until the end."""
    while True:
        dut.next.value = 1
        await Timer(1, unit="ns")
        while not int(dut.next_ready.value):
            await FallingEdge(dut.clk)
            await Timer(1, unit="ns")
        await FallingEdge(dut.clk)
        dut.next.value, data = 0, bytearray()
        while True:
            dut.get.value = 1
            await Timer(1, unit="ns")
            while not int(dut.get_ready.value):
                await FallingEdge(dut.clk)
                await Timer(1, unit="ns")
            is_byte, value = int(dut.get_byte.value), int(dut.get_data.value)
            await FallingEdge(dut.clk)
            dut.get.value = 0
            if not is_byte:
                break
            data.append(value)
        good = int(dut.good.value)
        assert data or not good
        if data:                        # a link pulse ends at once, with no bytes
            got.append((bytes(data), good))


@cocotb.test()
async def good_frames(dut):
    await start(dut)
    got, lost = [], 0
    cocotb.start_soon(collect(dut, got))
    for n in range(FRAMES):
        body = random.randbytes(random.choice((60, 61, 100))) if n else random.randbytes(1514)
        got.clear()
        await drive(dut, frame_bits(body), ppm=random.choice((-200, 0, 200)), jitter=JITTER)
        ok = got == [(body + binascii.crc32(body).to_bytes(4, "little"), 1)]
        lost += not ok
    dut._log.info(f"RESULT clock {CLOCK_NS} ns, jitter {JITTER} ns: {lost} of {FRAMES} frames lost")
    assert lost == 0 or "MEASURE" in os.environ


@cocotb.test()
async def damaged_frames_are_refused(dut):
    await start(dut)
    got = []
    cocotb.start_soon(collect(dut, got))
    body = random.randbytes(60)
    good = frame_bits(body)
    sent = body + binascii.crc32(body).to_bytes(4, "little")
    for at in random.sample(range(64, len(good)), 25):
        bad = list(good)
        bad[at] ^= 1
        got.clear()
        await drive(dut, bad, jitter=5)
        assert len(got) == 1 and got[0][1] == 0, f"accepted damage at bit {at}"
    for cut in (100, 104, 300, len(good) - 32, len(good) - 9, len(good) - 8, len(good) - 1):
        got.clear()
        await drive(dut, good[:cut], jitter=5)
        assert len(got) == 1
        if cut == len(good) - 1 and good[-2:] == [0, 1]:
            # The high end marker after a 0 reads as the missing 1, so the frame is whole again.
            assert got[0] == (sent, 1), "the last bit was completed wrongly"
        else:
            assert got[0][1] == 0, f"accepted a frame cut to {cut} bits"
    for extra in range(1, 12):
        got.clear()
        await drive(dut, good + [random.getrandbits(1) for _ in range(extra)] , jitter=5)
        assert len(got) == 1 and (got[0][1] == 0 or extra <= 1), f"accepted {extra} extra bits"
    got.clear()
    await drive(dut, good, jitter=5)
    assert len(got) == 1 and got[0][1] == 1, "did not recover"


@cocotb.test()
async def noise_and_link_pulses_are_ignored(dut):
    await start(dut)
    got = []
    cocotb.start_soon(collect(dut, got))
    body = random.randbytes(60)
    for _ in range(12):
        for _ in range(random.randint(1, 5)):   # link pulses and short spikes
            dut.pins.value = 0b0100
            await Timer(random.choice((100, 100, 13, 40)), unit="ns")
            dut.pins.value = 0b1000
            await Timer(random.randint(200, 2000), unit="ns")
        assert not got
        await drive(dut, frame_bits(body), jitter=5)
        assert len(got) == 1 and got[0][1] == 1
        got.clear()
