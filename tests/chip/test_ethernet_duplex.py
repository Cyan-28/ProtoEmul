"""10BASE-T in both directions at the chip's pins, at 40 or 60 MHz, against an independent encoder and decoder."""
import binascii
import json
import os
from pathlib import Path
import random
import sys

import cocotb
from cocotb.task import bridge
from cocotb.triggers import Timer

ROOT = Path(__file__).resolve().parents[2]
sys.path[:0] = [str(ROOT / "tools/host"), str(ROOT / "tests/chip")]
import test_usb as chip  # noqa: E402
from test_ethernet import frame_bytes, record  # noqa: E402
import line_config  # noqa: E402

CLOCK_HZ = int(os.environ.get("ETH_CLOCK_HZ", "40000000"))
CLOCK_PS = 2 * round(5e11 / CLOCK_HZ)
PERIOD = CLOCK_HZ // 1_000_000
PROGRAM = (ROOT / "programs/ethernet_10base_t.asm").read_text(encoding="utf-8")
if CLOCK_HZ == 60_000_000:
    PROGRAM = line_config.ethernet_at_60_mhz(PROGRAM)


def quick(program, waits=5):
    """Link pulses every 315 us instead of 16 ms, so that a test sees many of them."""
    assert program.count("SETLOOP 255             ; as many waits") == 1
    return program.replace("SETLOOP 255             ; as many waits", f"SETLOOP {waits}             ; as many waits")


PROGRAM = quick(PROGRAM)
ADDRESS = bytes.fromhex("020000000001")
BROADCAST = b"\xff" * 6
SEED = int(os.environ.get("ETH_SEED", "1227"))


def frame(message, to=ADDRESS, kind=b"\x88\xb5", size=46):
    return to + bytes.fromhex("020000000002") + kind + message.ljust(size, b"\0")


async def transmit(dut, body, jitter=9.0, flip=None, bits=None, ppm=0, drive=None):
    """Drive the receive pair, pins 2 and 3, and leave it idle. drive(level) replaces how the wires are set."""
    raw = b"\x55" * 7 + b"\xd5" + body + binascii.crc32(body).to_bytes(4, "little")
    data = [(b >> i) & 1 for b in raw for i in range(8)][:bits]
    if flip is not None:
        data[flip] ^= 1
    half = 50 * (1 + ppm * 1e-6)
    edges, last = [], 0
    for i, level in enumerate(v for b in data for v in (1 - b, b)):
        if level != last:
            edges.append((i * half + jitter + random.uniform(-jitter, jitter), level))
            last = level
    end = 2 * len(data) * half + jitter
    edges += [(end + 0.001, 1), (end + 300, 0)]
    now = 0
    for at, level in edges:
        at = round(at * 1000)
        await Timer(max(1, at - now), unit="ps")
        now = max(now + 1, at)
        if drive:
            drive(level)
        else:
            dut.uio_in.value = 0xF4 if level else 0xF8
    await Timer(10, unit="us")


async def no_loopback(dut, pins):
    pass


async def boot(dut):
    chip.CLOCK_PS = CLOCK_PS
    chip.loopback = no_loopback         # the USB test's version would drive the receive pair
    pins, client = await chip.boot(dut)
    dut.uio_in.value = 0xF8
    bursts = []
    cocotb.start_soon(record(dut, bursts))

    @bridge
    def setup():
        client.control(0)
        client.line_setup(line_config.ethernet_10base_t(CLOCK_HZ), channel=0)
        client.line_word(8, ADDRESS[4] << 8 | ADDRESS[5])  # MATCH0
        client.line_word(9, 0xFFFF)  # MATCH1
        chip.load(client, 0, PROGRAM, 1, PERIOD)
    await setup()
    dut.uio_in.value = 0xF8
    return client, bursts


@bridge
def read_message(client):
    count = client.queues(0)["rx_count"]
    return bytes(client.get_byte(0) for _ in range(count))


@bridge
def read_long_message(client):
    return client.get_bytes(0, client.levels(0)["rx_count"])


@bridge
def write_message(client, message):
    for byte in message:
        client.put_byte(0, byte)


def message_of(size):
    return bytes([size]) + random.randbytes(size)


async def healthy(dut, client):
    @bridge
    def look():
        return client.basic_status(0), client.queues(0)
    status, queues = await look()
    assert not status["sequencer_fault"] and not status["error"] and not queues["line_underrun"], (status, queues)


@cocotb.test(timeout_time=60, timeout_unit="ms")
async def receives(dut):
    random.seed(SEED)       # cocotb reseeds the generator for each test
    client, bursts = await boot(dut)
    for size in (1, 31, 15, 2):
        for to in (ADDRESS, BROADCAST):
            message = message_of(size)
            await transmit(dut, frame(message, to), ppm=random.choice((-200, 200)))
            assert await read_message(client) == message
    message = message_of(9)
    await transmit(dut, frame(message, size=1500))      # the longest frame allowed
    assert await read_message(client) == message
    for size in (32, 200, 255):         # more than one frame of the shortest kind holds
        message = message_of(size)
        await transmit(dut, frame(message, size=300))
        assert await read_long_message(client) == message
    message = message_of(9)
    good = frame(message)
    ignored = [
        dict(body=frame(message, bytes.fromhex("020000000003"))),
        dict(body=frame(message, kind=b"\x08\x00")),
        dict(body=frame(message, kind=b"\x86\xb5")),
        dict(body=frame(b"\0")), dict(body=frame(b"\x40" + bytes(45))), dict(body=frame(b"\xff" * 40)),
        dict(body=good, flip=64 + 8 * 20), dict(body=good, flip=64 + 8 * 62), dict(body=good, bits=300),
        dict(body=good, bits=64 + 8 * 40), dict(body=good, bits=20), dict(body=good, bits=64),
    ]
    for case in ignored:
        await transmit(dut, **case)
        assert await read_message(client) == b"", case
        await transmit(dut, good)
        assert await read_message(client) == message, ("not received after", case)
    message = message_of(20)
    await transmit(dut, frame(message))
    second = message_of(20)
    await transmit(dut, frame(second))                  # the host has not read the first
    assert await read_message(client) == message + second, "both unread messages must be kept"
    await healthy(dut, client)


@cocotb.test(timeout_time=60, timeout_unit="ms")
async def answers_and_keeps_the_link(dut):
    """Traffic in turn, with the peer's link pulses and spikes in between."""
    random.seed(SEED)       # cocotb reseeds the generator for each test
    client, bursts = await boot(dut)
    sent, taken = [], []
    dut.uio_in.value = 0xFC             # both wires stuck high for a while, with no edges
    await Timer(700, unit="us")
    dut.uio_in.value = 0xF8
    before = len(bursts)
    await Timer(1000, unit="us")
    assert len(bursts) >= before + 2, "link pulses must resume"
    for n in range(6):
        for width in (100, 30, 12, 30, 12, 100, 45, 60):
            dut.uio_in.value = 0xF4
            await Timer(width, unit="ns")
            dut.uio_in.value = 0xF8
            await Timer(random.randint(300, 30_000), unit="ns")
        message = message_of(random.randint(1, 31))
        await transmit(dut, frame(message))
        assert await read_message(client) == message
        taken.append(frame(message))
        reply = message_of(random.randint(1, 31))
        await write_message(client, reply)
        await Timer(500, unit="us")
        sent.append(BROADCAST + bytes.fromhex("020000000001") + b"\x88\xb5" + reply + bytes(45))
    # Three in the queue at once each leave in a frame of their own.
    for size in (4, 0, 255):
        reply = message_of(size)
        await bridge(client.put_bytes)(0, reply)
        sent.append(BROADCAST + bytes.fromhex("020000000001") + b"\x88\xb5" + reply + bytes(45))
    await Timer(700, unit="us")
    frames = [frame_bytes(b) for b in bursts if len(b) > 1]
    got = [f[8:-4] for f in frames]
    for want, have in zip(sent, got):
        assert have == want, f"\nwant {want.hex()}\nhave {have.hex()}"
    assert len(got) == len(sent), (len(got), len(sent))
    if os.environ.get("PIN_LOG"):       # for tests/decode.py, which has Wireshark read both directions
        Path("frames.json").write_text(json.dumps({"sent": [f.hex() for f in sent], "taken": [f.hex() for f in taken]}))
    assert all(f[-4:] == binascii.crc32(f[8:-4]).to_bytes(4, "little") for f in frames)
    pulses = [b for b in bursts if len(b) == 1]
    assert len(pulses) >= 8 and all(level and abs(ns - 100) < 3 for [(level, ns)] in pulses), pulses
    await healthy(dut, client)
