"""10BASE-T receive under a poor line: edge jitter, uneven pulses, a cut preamble and frames 9.6 us apart.

IEEE 802.3 asks a receiver to accept edges up to 13.5 ns early or late, and a clock 100 ppm off. Edges spread
evenly over that range are all accepted at 60 MHz; at 40 MHz only 11 ns is. With every single edge at the limit
some frames are lost at either clock. STRESS_FIND=1 measures that, and how far each fault can go.
"""
import binascii
import os
import random

from cocotb.triggers import Timer
import cocotb

import test_ethernet_duplex as ethernet
from test_ethernet import frame_bytes

HIGH, LOW = 0xF4, 0xF8
JITTER = 13.5 if ethernet.CLOCK_HZ == 60_000_000 else 11


async def burst(dut, body, *, jitter=0.0, uneven=0.0, preamble=64, ppm=0, worst=False, phase=0.0):
    """jitter: each edge moves by up to this many ns either way; worst: always by all of it.
    uneven: high halves are this much longer. preamble: bits of it that arrive, start mark included."""
    raw = b"\x55" * 7 + b"\xd5" + body + binascii.crc32(body).to_bytes(4, "little")
    bits = [(b >> i) & 1 for b in raw for i in range(8)][64 - preamble:]
    half, edges, last = 50 * (1 + ppm * 1e-6), [], 0
    for i, level in enumerate(v for b in bits for v in (1 - b, b)):
        if level != last:
            move = random.choice((-jitter, jitter)) if worst else random.uniform(-jitter, jitter)
            edges.append((20 + phase + i * half + move + (0 if level else uneven), level))
            last = level
    end = 20 + phase + 2 * len(bits) * half
    if not last:
        edges.append((end, 1))
    edges.append((end + 300, 0))
    now = 0
    for at, level in edges:
        at = round(at * 1000)
        await Timer(max(1, at - now), unit="ps")
        now = max(now + 1, at)
        dut.uio_in.value = HIGH if level else LOW


async def score(dut, client, count, **line):
    """How many of `count` frames arrive whole; a wrong message is always an error."""
    good = 0
    for _ in range(count):
        message = ethernet.message_of(random.randint(1, 31))
        await burst(dut, ethernet.frame(message), phase=random.uniform(0, 25), **line)
        await Timer(12, unit="us")
        got = await ethernet.read_message(client)
        assert got in (b"", message), f"a damaged frame was accepted: {got.hex()} for {message.hex()}"
        good += got == message
    return good


@cocotb.test(timeout_time=100, timeout_unit="ms")
async def poor_line(dut):
    random.seed(ethernet.SEED)
    client, _ = await ethernet.boot(dut)
    for name, line in {
        f"{JITTER} ns jitter, 100 ppm fast": dict(jitter=JITTER, ppm=-100),
        f"{JITTER} ns jitter, 100 ppm slow": dict(jitter=JITTER, ppm=100),
        "high halves 8 ns longer": dict(uneven=8.0, jitter=4.0),
        "high halves 8 ns shorter": dict(uneven=-8.0, jitter=4.0),
        "24 bits of preamble lost": dict(preamble=40, jitter=9.0),
    }.items():
        good = await score(dut, client, 12, **line)
        dut._log.info(f"{name}: {good} of 12")
        assert good == 12, name
    if ethernet.CLOCK_HZ == 60_000_000:
        good = await score(dut, client, 60, jitter=13.5, worst=True)
        dut._log.info(f"every edge 13.5 ns off: {good} of 60")
        assert good >= 30, "the preamble no longer steadies the receiver"
    if os.environ.get("STRESS_FIND"):
        for key, values, more in (("jitter", (13.5, 15, 17, 19), {}), ("jitter", (9, 11, 13.5, 15), {"worst": True}),
                                  ("uneven", (12, 16, 20, 24, -12, -16, -20, -24), {}),
                                  ("preamble", (32, 24, 16, 12), {}), ("ppm", (1000, 5000, 10000, -1000, -5000, -10000), {})):
            for value in values:
                dut._log.info(f"limit {key}={value} {more}: {await score(dut, client, 12, **{key: value}, **more)} of 12")
    await ethernet.healthy(dut, client)


@cocotb.test(timeout_time=100, timeout_unit="ms")
async def close_frames(dut):
    """Three short frames 9.6 us apart, the closest allowed, before the host reads anything."""
    random.seed(ethernet.SEED)
    client, _ = await ethernet.boot(dut)
    for other in (False, True):         # with a frame for somebody else in the middle
        messages = [ethernet.message_of(size) for size in (9, 7, 12)]
        for n, message in enumerate(messages):
            to = bytes.fromhex("020000000003") if other and n == 1 else ethernet.ADDRESS
            await burst(dut, ethernet.frame(message, to), jitter=9.0)
            await Timer(9600 - 300, unit="ns")
        await Timer(12, unit="us")
        want = b"".join(m for n, m in enumerate(messages) if not (other and n == 1))
        assert await ethernet.read_message(client) == want
    await ethernet.healthy(dut, client)


@cocotb.test(timeout_time=100, timeout_unit="ms")
async def both_talk_at_once(dut):
    """The peer starts a frame at every sort of moment around one of ours. We cannot hear while sending, so
    its frame may be lost, but ours goes out whole, no garbage reaches the host, and the next is heard."""
    random.seed(ethernet.SEED)
    client, bursts = await ethernet.boot(dut)
    heard = 0
    for n in range(24):
        reply, message = ethernet.message_of(random.randint(1, 31)), ethernet.message_of(random.randint(1, 31))
        before = sum(len(b) > 1 for b in bursts)
        await ethernet.write_message(client, reply)
        # Our frame lasts about 58 us and starts within about 70 us of the message being queued.
        await Timer(round(n * 6000 + random.uniform(0, 6000)), unit="ns")
        await burst(dut, ethernet.frame(message, size=random.choice((46, 200))), jitter=9.0)
        await Timer(400, unit="us")
        got = await ethernet.read_message(client)
        assert got in (b"", message), f"round {n}: garbage {got.hex()}"
        heard += got == message
        frames = [b for b in bursts if len(b) > 1][before:]
        assert len(frames) == 1, f"round {n}: {len(frames)} frames sent"
        body = frame_bytes(frames[0])[8:]
        assert body[14:14 + len(reply)] == reply and body[-4:] == binascii.crc32(body[:-4]).to_bytes(4, "little"), n
        message = ethernet.message_of(random.randint(1, 31))
        await burst(dut, ethernet.frame(message), jitter=9.0)
        await Timer(12, unit="us")
        assert await ethernet.read_message(client) == message, f"round {n}: deaf after a collision"
    dut._log.info(f"heard {heard} of 24 overlapping frames")
    assert 0 < heard < 24, "the frames never overlapped, or always did"
    await ethernet.healthy(dut, client)
