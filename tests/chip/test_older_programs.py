"""The older UART and SPI programs on the complete 48-word chip, through its pins.

Their own tests drive a smaller sequencer fixture. The wire side here is written from the
UART and SPI definitions, with a sender whose clock is off. Settings and wire timing are in
clocks, so USB_CLOCK_HZ=60000000 runs the same programs three times as fast.
"""
from pathlib import Path
import random
import sys

import cocotb
from cocotb.clock import Clock
from cocotb.task import bridge, resume
from cocotb.triggers import First, Timer
from cocotb.utils import get_sim_time

ROOT = Path(__file__).resolve().parents[2]
sys.path[:0] = [str(ROOT / "tools/host"), str(ROOT / "tests/chip")]
import test_usb as chip  # noqa: E402
from proto_asm import make_image  # noqa: E402
from spi_client import SpiClient  # noqa: E402

CLOCK_PS = chip.CLOCK_PS


async def boot(dut, program, period, **tail):
    dut.ena.value, dut.rst_n.value, dut.uio_in.value = 1, 0, 0xFF
    pins = chip.Pins(dut)
    cocotb.start_soon(Clock(dut.clk, CLOCK_PS, unit="ps").start())
    await Timer(10 * CLOCK_PS, unit="ps")
    dut.rst_n.value = 1
    await Timer(10 * CLOCK_PS, unit="ps")

    @resume
    async def exchange(frame):
        return await chip.spi(dut, pins, frame)
    client = SpiClient(exchange, depth=48)

    @bridge
    def start():
        client.control(1)
        text = (ROOT / f"programs/{program}_proto.asm").read_text(encoding="utf-8")
        client.upload(make_image(text, 48, 1, 1, 1, period, **tail)[0])
        client.commit(1, 60000, enable=True)
        client.wait_active(1, 1, 1)
    await start()
    return client


@bridge
def drain(client):
    got = []
    while client.queues(1)["rx_count"]:
        got.append(client.get_byte(1))
    status = client.basic_status(1)
    assert not status["error"] and not status["sequencer_fault"]
    return got


async def uart_send(dut, value, bit_ps, stop=1):
    for level in [0] + [(value >> i) & 1 for i in range(8)] + [stop]:
        dut.uio_in.value = 0xEF | level << 4
        await Timer(round(bit_ps), unit="ps")
    dut.uio_in.value = 0xFF


@cocotb.test(timeout_time=60, timeout_unit="ms")
@cocotb.parametrize(period=[32, 174], error=[-0.03, 0.0, 0.03])
async def uart_paced(dut, period, error):
    """The receiver that wants an idle line between frames, then a broken frame, then recovery."""
    client = await boot(dut, "uart_rx_8n1", period, first_delay=period // 2)
    bit = period * CLOCK_PS * (1 + error)
    await Timer(round(12 * bit), unit="ps")
    data = [0x00, 0xFF, 0x55, 0xA3]
    for value, stop in [(v, 1) for v in data] + [(0x3C, 0), (0x81, 1)]:
        await uart_send(dut, value, bit, stop)
        await Timer(round(12 * bit), unit="ps")
    got = await drain(client)
    assert got == data + [0x81], bytes(got).hex()


@cocotb.test(timeout_time=60, timeout_unit="ms")
@cocotb.parametrize(program=["uart_tx_8n1", "uart_tx_8n2"], period=[8, 174])
async def uart_sends(dut, program, period):
    """Every edge is a whole number of bits after its start bit, and the stop is long enough."""
    client = await boot(dut, program, period, count=10 if program.endswith("8n1") else 11)
    bit, edges, data = period * CLOCK_PS, [], [0x00, 0xFF, 0x55, 0xC1]

    async def watch():
        while True:
            await dut.uio_out.value_change
            level = int(dut.uio_out.value) >> 4 & 1
            if not edges or edges[-1][1] != level:
                edges.append((round(get_sim_time("ps")), level))
    cocotb.start_soon(watch())
    await bridge(client.send)(1, data)
    await Timer(60 * bit, unit="ps")
    assert int(dut.uio_oe.value) >> 4 & 1 and int(dut.uio_out.value) >> 4 & 1, "not idle high"
    stop, end, got = 1 if program.endswith("8n1") else 2, 0, []
    while edges:
        begin, level = edges.pop(0)
        assert not level and begin >= end, "a stop bit was cut short"
        value, before, last = 0x100, 0, 0
        while edges and edges[0][0] < begin + 9 * bit + CLOCK_PS:
            at, level = edges.pop(0)
            count, rest = divmod(at - begin, bit)
            assert not rest, f"an edge is {rest} ps late"
            value |= sum(before << n for n in range(last, count))
            before, last = level, count
        value |= sum(before << n for n in range(last, 10))
        assert value >> 9 & 1 and not value & 1, "bad frame"
        got.append(value >> 1 & 255)
        end = begin + (9 + stop) * bit
    assert got == data, bytes(got).hex()


@cocotb.test(timeout_time=60, timeout_unit="ms")
@cocotb.parametrize((("period", "error"), [(p, e) for p, limit in ((32, 0.02), (40, 0.025), (174, 0.03)) for e in (-limit, 0.0, limit)]))
async def uart_stream(dut, period, error):
    """Frames with one stop bit and nothing between them, then a broken one, then recovery."""
    client = await boot(dut, "uart_rx_stream_8n1", period, first_delay=period // 2)
    bit = period * CLOCK_PS * (1 + error)
    rng = random.Random(f"{period} {error}")
    await Timer(round(12 * bit), unit="ps")
    for _ in range(2):
        data = [0x00, 0xFF, 0x55, 0xAA] + [rng.randrange(256) for _ in range(12)]
        await Timer(rng.randrange(1, 60_000), unit="ps")
        for value in data:
            await uart_send(dut, value, bit)
        await Timer(round(2 * bit), unit="ps")
        got = await drain(client)
        assert got == data, (bytes(got).hex(), bytes(data).hex())
        await uart_send(dut, 0x3C, bit, stop=0)
        await Timer(round(12 * bit), unit="ps")
        assert await drain(client) == [], "a frame without its stop bit was accepted"


class Device:
    """SPI mode 0: samples MOSI on the rising clock, changes MISO `late` ns after the falling one."""

    def __init__(self, dut, late=1):
        self.dut, self.selections, self.bad, self.late, self.seen = dut, [], [], late, {}

    def note(self, name, since, now):
        if since is not None:
            self.seen[name] = min(self.seen.get(name, 1e12), (now - since) / 1000)

    async def answer(self, level):
        await Timer(self.late, unit="ns")
        self.dut.uio_in.value = int(self.dut.uio_in.value) & ~0x40 | level << 6

    async def run(self):
        dut, before, miso = self.dut, 0xF0, 1
        changed, risen, fallen, released, selected = 0, None, None, None, None
        while not (dut.uio_out.value.is_resolvable and dut.uio_oe.value.is_resolvable):
            await First(dut.uio_out.value_change, dut.uio_oe.value_change)  # before the reset
        while True:
            out, enable = int(dut.uio_out.value), int(dut.uio_oe.value)
            now = (out & enable | 0xFF & ~enable) & ~0x40 | miso << 6
            fell, rose, time = before & ~now, now & ~before, get_sim_time("ps")
            if (fell | rose) & 0x10:
                changed = time
                if not now & 0x80:
                    self.note("data hold", risen, time)
            if fell & 0x80:
                count, value, risen, selected = 0, 0, None, time
                self.note("select high", released, time)
                self.selections.append([])
                miso = self.reply(0) >> 7
                if now & 0x20:
                    self.bad.append("clock high at select")
            elif not now & 0x80 and rose & 0x20:
                if time - changed < 2 * CLOCK_PS:
                    self.bad.append("MOSI set up too late")
                self.note("data set-up", changed, time)
                self.note("select set-up", selected if count == 0 else None, time)
                risen = time
                value, count = value << 1 & 255 | now >> 4 & 1, count + 1
                if count % 8 == 0:
                    self.selections[-1].append(value)
            elif not now & 0x80 and fell & 0x20:
                miso = self.reply(count // 8) >> (7 - count % 8) & 1
                fallen = time
            elif rose & 0x80:
                self.note("select hold", fallen, time)
                released = time
                if count % 8 or now & 0x20:
                    self.bad.append(f"released after {count} bits")
            dut.uio_in.value = now & ~0x40 | int(dut.uio_in.value) & 0x40
            cocotb.start_soon(self.answer(miso))
            before = now & ~0x40 | miso << 6
            await First(dut.uio_out.value_change, dut.uio_oe.value_change)
            await Timer(1, unit="ns")

    @staticmethod
    def reply(index):
        return (0x9D, 0x62, 0x01, 0x80, 0x00)[index]


BURSTS = {"spi_master_mode0": 1, "spi_master_mode0_burst2": 2, "spi_master_mode0_burst4": 4, "spi_master_mode0_loop4": 4}


@cocotb.test(timeout_time=60, timeout_unit="ms")
@cocotb.parametrize(name=list(BURSTS), half=[4, 11])
async def spi_mode0(dut, name, half):
    size = BURSTS[name]
    # As late as the header allows: two clocks go to the synchronizer, and a little for set-up.
    device = Device(dut, (half - 2) * CLOCK_PS // 1000 - 2)
    cocotb.start_soon(device.run())
    client = await boot(dut, name, half, count=16, width=8, lsb_first=False)
    sent = [0x01, 0x80, 0xA5, 0x3C, 0xFF, 0x00, 0x5A, 0xC3]

    @bridge
    def send():
        for value in sent:
            client.put_byte(1, value)
    await send()
    await Timer(40, unit="us")
    got = await drain(client)
    assert not device.bad, device.bad
    assert device.selections == [sent[i:i + size] for i in range(0, 8, size)], device.selections
    assert got == [Device.reply(i % size) for i in range(8)], got
    cocotb.log.info(f"{name}, half cycle of {half} clocks, ns: " + ", ".join(f"{k} {v:.0f}" for k, v in device.seen.items()))
    clocks = {k: v * 1000 / CLOCK_PS + 0.01 for k, v in device.seen.items()}
    assert min(clocks["data set-up"], clocks["data hold"], clocks["select set-up"]) >= half, clocks
    assert clocks["select hold"] >= 1 and clocks["select high"] >= 6, clocks


@cocotb.test(timeout_time=60, timeout_unit="ms")
@cocotb.parametrize(half=[20, 40])
async def spi_device_byte(dut, half):
    """The chip as a device, with an SPI mode 0 controller here."""
    half_ns = half * CLOCK_PS // 1000
    client = await boot(dut, "spi_peripheral_id", 8)
    levels = {"mosi": 0, "sclk": 0, "cs": 1}

    def drive(**changes):
        levels.update(changes)
        dut.uio_in.value = 0x40 | levels["mosi"] << 4 | levels["sclk"] << 5 | levels["cs"] << 7
    drive()
    await Timer(3, unit="us")
    for value, bits in ((0x96, 8), (0x01, 8), (0xFF, 5), (0x80, 8)):
        drive(cs=0, mosi=value >> 7)
        await Timer(2 * half_ns, unit="ns")
        read = 0
        for i in range(bits):
            drive(mosi=value >> (7 - i) & 1)
            await Timer(half_ns, unit="ns")
            assert int(dut.uio_oe.value) & 0x40, "MISO not driven"
            read = read << 1 | int(dut.uio_out.value) >> 6 & 1
            drive(sclk=1)
            await Timer(half_ns, unit="ns")
            drive(sclk=0)
        await Timer(half_ns, unit="ns")
        drive(cs=1)
        await Timer(3, unit="us")
        assert read == 0xA5 >> (8 - bits), hex(read)
        assert not int(dut.uio_oe.value) & 0x40, "MISO still driven"
        assert await drain(client) == ([value] if bits == 8 else [])


@cocotb.test(timeout_time=60, timeout_unit="ms")
@cocotb.parametrize(half=[20, 40])
async def spi_register_pair(dut, half):
    """Two registers behind a command byte, with a pull-up on the open-drain MISO."""
    half_ns = half * CLOCK_PS // 1000
    client = await boot(dut, "spi_register_pair", 8)
    dut.uio_in.value = 0xDF
    await Timer(4 * half_ns, unit="ns")
    for register, bits in ((0, 16), (1, 16), (1, 9), (0, 16), (1, 16)):
        read, word = 0, (0xFE | register) << 8 | 0xA6
        for i in range(bits):
            mosi = word >> (15 - i) & 1
            dut.uio_in.value = 0x4F | mosi << 4
            await Timer(half_ns * (1 if i else 2), unit="ns")
            low = int(dut.uio_oe.value) >> 6 & 1
            assert not low or not int(dut.uio_out.value) >> 6 & 1, "open-drain MISO driven high"
            read = read << 1 | (not low)
            dut.uio_in.value = 0x6F | mosi << 4
            await Timer(half_ns, unit="ns")
        dut.uio_in.value = 0x4F
        await Timer(half_ns, unit="ns")
        dut.uio_in.value = 0xDF
        await Timer(3 * half_ns, unit="ns")
        assert not int(dut.uio_oe.value) >> 6 & 1, "MISO still driven"
        assert read == (0x5A if register else 0xA5) >> (16 - bits), hex(read)
    assert await drain(client) == []
