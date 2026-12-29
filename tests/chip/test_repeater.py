"""Two Ethernet networks joined by the chip alone, 60 MHz: both channels run ethernet_repeater.asm.

The host loads the programs and turns the link on. After that it only looks at the levels.
"""
import os

os.environ["ETH_CLOCK_HZ"] = "60000000"
import random  # noqa: E402

import test_ethernet_duplex as wire  # noqa: E402
from test_ethernet_duplex import ROOT, Timer, binascii, bridge, chip, cocotb, frame_bytes, line_config, record  # noqa: E402
import network  # noqa: E402

PROGRAM = (ROOT / "programs/ethernet_repeater.asm").read_text(encoding="utf-8")
HOMES = [bytes.fromhex("0200000000a0"), bytes.fromhex("0200000000b1")]      # a computer on each side
IPS = [bytes([10, 0, 0, 1]), bytes([10, 0, 0, 2])]


class Side:
    """One of the chip's Ethernet ports, and the computer plugged into it."""
    levels = [8, 8]

    def __init__(self, dut, port):
        self.dut, self.port, self.bursts = dut, port, []
        cocotb.start_soon(record(dut, self.bursts, first=4 * port))

    def drive(self, level):
        self.levels[self.port] = 4 if level else 8
        self.dut.uio_in.value = self.levels[0] | self.levels[1] << 4

    async def send(self, frame, **how):
        await wire.transmit(self.dut, frame.ljust(60, b"\0"), drive=self.drive, **how)

    def heard(self):
        frames = [frame_bytes(b) for b in self.bursts if len(b) > 1]
        for frame in frames:
            assert frame[:8] == b"\x55" * 7 + b"\xd5" and binascii.crc32(frame[8:-4]).to_bytes(4, "little") == frame[-4:]
        return [frame[8:-4] for frame in frames]

    async def next(self, had, microseconds=2500):
        for _ in range(microseconds // 20):
            await Timer(20, unit="us")
            if len(self.heard()) > had:
                assert len(self.heard()) == had + 1
                return self.heard()[-1]
        raise AssertionError("nothing came through")


async def start(dut, text=wire.quick(PROGRAM)):
    chip.CLOCK_PS, chip.loopback = wire.CLOCK_PS, wire.no_loopback
    pins, client = await chip.boot(dut)
    dut.uio_in.value = 0x88
    sides = [Side(dut, 0), Side(dut, 1)]

    @bridge
    def host():
        for channel in (0, 1):
            client.control(channel)
            client.line_setup(line_config.ethernet_10base_t(60_000_000), channel, counted=True, link=True)
            chip.load(client, channel, text, channel + 1, wire.PERIOD)
    await host()
    return client, sides


def check(sides, want):
    for side, expected in zip(sides, want):
        got = side.heard()
        assert got == expected, ([len(f) for f in got], [len(f) for f in expected])


async def healthy(client):
    @bridge
    def look():
        return [(client.basic_status(c), client.queues(c)) for c in (0, 1)]
    for status, queues in await look():
        assert not status["sequencer_fault"] and not status["error"] and not queues["line_underrun"], (status, queues)
        assert not queues["rx_count"] and not queues["tx_used"], queues


@cocotb.test(timeout_time=60, timeout_unit="ms")
async def ping_through(dut):
    """The computer on one side finds and pings the one on the other. The programs are exactly those shipped."""
    random.seed(5)
    client, (here, there) = await start(dut, PROGRAM)
    other = network.Station(HOMES[1], IPS[1])
    arp = b"\xff" * 6 + HOMES[0] + network.ARP + bytes.fromhex("0001080006040001") + HOMES[0] + IPS[0] + bytes(6) + IPS[1]
    data = random.randbytes(56)
    icmp = bytes([8, 0, 0, 0]) + bytes([0, 7, 0, 1]) + data
    icmp = icmp[:2] + network.checksum(icmp).to_bytes(2, "big") + icmp[4:]
    ip = bytes([0x45, 0]) + (20 + len(icmp)).to_bytes(2, "big") + bytes([0, 1, 0, 0, 64, 1, 0, 0]) + IPS[0] + IPS[1]
    ip = ip[:10] + network.checksum(ip).to_bytes(2, "big") + ip[12:]
    ping = HOMES[1] + HOMES[0] + network.IPV4 + ip + icmp
    for number, question in enumerate((arp, ping)):
        await here.send(question)
        arrived = await there.next(number, 400)
        assert arrived == question.ljust(60, b"\0")
        answer = other.answer(arrived)
        assert answer
        await there.send(answer)
        assert await here.next(number, 400) == answer.ljust(60, b"\0")
    assert here.heard()[0][20:22] == b"\0\2" and here.heard()[0][22:32] == HOMES[1] + IPS[1]
    assert here.heard()[1][34:36] == b"\0\0" and here.heard()[1].endswith(data)
    await healthy(client)


@cocotb.test(timeout_time=60, timeout_unit="ms")
async def sizes_and_damage(dut):
    random.seed(6)
    client, sides = await start(dut)
    want = [[], []]
    for size, to in ((1514, 1), (60, 0), (256, 1), (511, 0)):
        frame = random.randbytes(size)
        await sides[1 - to].send(frame, ppm=random.choice((-200, 200)))
        want[to].append(frame)
        await sides[to].next(len(want[to]) - 1)
    await sides[0].send(random.randbytes(300), flip=64 + 8 * 200)       # damaged: goes nowhere
    await Timer(500, unit="us")
    check(sides, want)
    await healthy(client)


@cocotb.test(timeout_time=60, timeout_unit="ms")
async def both_at_once_and_bursts(dut):
    random.seed(7)
    client, sides = await start(dut)
    want = [[], []]
    # Both networks send at the same time. Each port has all of its frame before it has one to send.
    frames = [random.randbytes(200), random.randbytes(200)]
    both = [cocotb.start_soon(sides[n].send(frames[n])) for n in (0, 1)]
    for one in both:
        await one
    want[1].append(frames[0])
    want[0].append(frames[1])
    # Three with ordinary gaps wait in the queue while the first goes out, on the other pair.
    for _ in range(3):
        await Timer(400, unit="us")
        burst = [random.randbytes(size) for size in (60, 400, 90)]
        for frame in burst:
            await sides[0].send(frame)
        want[1] += burst
    await Timer(1200, unit="us")
    check(sides, want)
    await healthy(client)
