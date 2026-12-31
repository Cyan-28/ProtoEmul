"""Swaps asked for at random moments during real traffic, with short time limits.

A cancelled swap must leave the traffic perfect and be possible to retry without a new upload.
A completed one must lose nothing either. The other channel runs a free-running pattern, and no
edge of it may move by a single nanosecond. One result line per run gives the measured delays.
"""
import binascii
import os
import random

import cocotb
from cocotb.task import bridge
from cocotb.triggers import First, Timer

import surprise
from surprise import chip, make_image, now, program
import line_config
from spi_client import ActivationFailed, SwapCancelled
import test_ethernet

SEED = int(os.environ.get("SWAP_SEED", "1"))
NEIGHBOUR = """
        PIN 1 1 1
main:   MOVI 0x0a6
        XFER 10
        WAIT
        JMP main
"""


class Uart:
    """Channel 0 sends bytes at 115,200 baud; an independent receiver reads the wire."""
    name, channel, period, settings = "uart_tx_8n1_proto", 0, 174, {}

    def __init__(self, dut, pads):
        self.sent, self.got, self.pads = [], [], pads
        cocotb.start_soon(self.receive())

    def prepare(self, client):
        pass

    def feed(self, client):
        room = 32 - client.queues(0)["tx_used"]
        if room >= 8:
            data = random.randbytes(4)
            client.put_bytes(0, data)
            self.sent.append(data)

    async def receive(self):
        bit, line = 174 * 50, self.pads.level
        while True:
            while line[0]:
                await self.pads.dut.uio_in.value_change
                await Timer(1, unit="ns")
            await Timer(bit * 3 // 2, unit="ns")
            value = 0
            for n in range(8):
                value |= line[0] << n
                await Timer(bit, unit="ns")
            self.got.append(value if line[0] else "framing error")

    def check(self):
        assert self.got == list(b"".join(self.sent)), "bytes lost, changed or added"
        return f"{len(self.got)} bytes"


class I2c:
    """Channel 1 writes two bytes to a device that acknowledges; every START needs its STOP."""
    name, channel, period, settings = "i2c_write_proto", 1, 29, {}
    SDA, SCL = 4, 5

    def __init__(self, dut, pads):
        self.sent, self.done, self.answers, self.open, self.pads = [], [], 0, None, pads
        pads.listeners.append(self.wire)

    def prepare(self, client):
        pass

    def feed(self, client):
        # Finish the last transaction and start the next, so that a request meets it.
        while self.answers < 3 * len(self.sent):
            for _ in range(client.queues(1)["rx_count"]):
                assert client.get_byte(1) == 0, "the device acknowledged, the program says it did not"
                self.answers += 1
        data = random.randbytes(2)
        self.sent.append(data)
        client.put_bytes(1, bytes([0x42 << 1, 1, data[0], 1, data[1], 0]))

    def wire(self, time, pin, level):
        sda, scl = self.pads.level[self.SDA], self.pads.level[self.SCL]
        if pin == self.SDA and scl:
            if not sda:
                assert self.open is None, "START inside a transaction"
                self.open = []
            elif self.open is not None:
                self.done.append(self.open)
                self.open = None
        elif pin == self.SCL and self.open is not None:
            if scl:
                self.open.append(sda)
            else:       # acknowledge every ninth clock
                self.pads.drive(self.SDA, 0 if len(self.open) % 9 == 8 else None)

    def check(self):
        def value(bits):
            return int("".join(map(str, bits)), 2)
        assert self.open is None, "a transaction never got its STOP"
        got = []
        for bits in self.done:
            assert bits.pop() == 0 and len(bits) == 27, f"{len(bits)} clocks"   # the STOP's own clock rise
            assert not any(bits[8::9])
            got.append(bytes(value(bits[n:n + 8]) for n in (0, 9, 18)))
        assert got == [bytes([0x84]) + data for data in self.sent]
        return f"{len(got)} transactions"


class Ethernet:
    """Channel 0 sends 10BASE-T frames, each decoded and checked."""
    name, channel, period, settings = "ethernet_10base_t_tx", 0, 40, dict(first_delay=1)

    def __init__(self, dut, pads):
        self.sent, self.bursts = [], []
        cocotb.start_soon(test_ethernet.record(dut, self.bursts))

    def prepare(self, client):
        client.line_setup(line_config.ethernet_10base_t(20_000_000), channel=0)

    def feed(self, client):
        if client.queues(0)["tx_used"] == 0:
            data = random.randbytes(7)
            self.sent.append(data)
            client.put_bytes(0, bytes([7]) + data)

    def check(self):
        frames = [test_ethernet.frame_bytes(b) for b in self.bursts if len(b) > 1]
        assert [f[22:30] for f in frames] == [b"\x07" + data for data in self.sent]
        for f in frames:
            assert len(f) == 72 and f[-4:] == binascii.crc32(f[8:-4]).to_bytes(4, "little")
        return f"{len(frames)} frames"


KINDS = {"uart": Uart, "i2c": I2c, "ethernet": Ethernet}


async def delays(dut, channel, taken):
    """Clocks from each accepted request to the new program's first."""
    core = dut.user_project.core.core
    since = None
    while True:
        await First(core.update_pending_o.value_change, core.initialize_o.value_change)
        await Timer(1, unit="ns")
        if int(core.initialize_o.value) >> channel & 1:
            taken.append(round((now() - since) / surprise.CLOCK_NS))
        elif int(core.update_pending_o.value) >> channel & 1:
            since = now()


def steady(edges):
    """The pattern repeats exactly: every edge is one whole repeat after an earlier one."""
    times = [t for t, _ in edges]
    for size in range(2, 20, 2):
        gaps = {b - a for a, b in zip(times, times[size:])}
        if len(gaps) == 1:
            return len(times)
    raise AssertionError("the other channel's timing changed")


@cocotb.test(timeout_time=100, timeout_unit="ms")
@cocotb.parametrize(kind=list(KINDS))
async def nothing_is_cut(dut, kind):
    random.seed(SEED)
    chip.CLOCK_PS = 50_000
    pads, client = await surprise.boot(dut)
    traffic = KINDS[kind](dut, pads)
    channel, taken, counts = traffic.channel, [], {"cancelled": 0, "swapped": 0}

    @bridge
    def start():
        client.control(0)
        client.control(1)
        traffic.prepare(client)
        surprise.load(client, 1 - channel, NEIGHBOUR, 9, 16)
        surprise.load(client, channel, program(traffic.name), 1, traffic.period, **traffic.settings)
    await start()
    cocotb.start_soon(delays(dut, channel, taken))
    begin = len(pads.edges(4 * (1 - channel)))

    @bridge
    def ask(tag, bank, limit):
        client.commit(channel, limit, enable=True, keep=True)
        try:
            client.wait_active(channel, bank, tag, max_polls=2000)
            return "swapped"
        except SwapCancelled as cancelled:
            assert cancelled.status["resident_tag"] == tag - 1 and cancelled.status["active_valid"]
            return "cancelled"

    @bridge
    def feed():
        traffic.feed(client)

    @bridge
    def upload(tag, bank):
        client.upload(make_image(program(traffic.name), 56, channel, bank, tag, traffic.period, **traffic.settings)[0])

    # Short limits, until enough requests have ended inside a transaction; then one long one.
    tag = 1
    while counts["cancelled"] < 6 or outcome != "swapped":
        assert tag < 6, f"too few requests met a busy channel to prove much: {counts}"
        tag, bank = tag + 1, await bridge(lambda: int(not client.status(channel)["bank"]))()
        await feed()
        await upload(tag, bank)
        outcome = "cancelled"
        while outcome == "cancelled":
            await feed()
            await Timer(random.randint(0, 40_000), unit="ns")
            outcome = await ask(tag, bank, 60000 if counts["cancelled"] >= 6 else random.randint(1, 150))
            counts[outcome] += 1
    await feed()
    await Timer(1500, unit="us")
    if kind == "i2c":
        await feed()
        await Timer(900, unit="us")
    moved = steady(pads.edges(4 * (1 - channel))[begin:])
    checked = traffic.check()
    status = await bridge(lambda: client.basic_status(channel))()
    assert not status["error"] and not status["sequencer_fault"]
    dut._log.info(f"RESULT {kind} seed {SEED}: {counts['cancelled']} cancelled, {counts['swapped']} swapped, "
                  f"{checked} intact, waits {taken} clocks, other channel {moved} edges exact")


@cocotb.test(timeout_time=60, timeout_unit="ms")
async def without_keep_it_stops(dut):
    """The other choice: the same request without keep ends the channel, and cuts the byte short."""
    random.seed(SEED)
    chip.CLOCK_PS = 50_000
    pads, client = await surprise.boot(dut)
    traffic = Uart(dut, pads)

    @bridge
    def software():
        client.control(0)
        surprise.load(client, 0, program(traffic.name), 1, traffic.period)
        client.upload(make_image(program(traffic.name), 56, 0, 0, 2, traffic.period)[0])
        client.put_bytes(0, b"\0\0")
        client.commit(0, 20, enable=True)
        try:
            client.wait_active(0, 0, 2)
        except ActivationFailed as failed:
            return failed.status
        raise AssertionError("the channel should have stopped")
    status = await software()
    assert status["error"] and status["timeout_seen"] and not status["active_valid"]
    before = len(pads.edges(0))
    await Timer(300, unit="us")
    assert len(pads.edges(0)) == before, "the pins must hold"
