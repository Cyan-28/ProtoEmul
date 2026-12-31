"""I2C bus timing at the chip's pins against the Standard and Fast mode limits.

Each mode runs twice: with the slowest rise it allows, and with sharp edges, where the
same program is at its fastest. The device answers as late as the mode allows. Limits are
from the I2C-bus specification, UM10204 table 10 and its note 3 (hold_data). hold_data is
measured on the chip's own pins, because a slow rise would hide an early release.

USB_CLOCK_HZ sets the chip's clock, 20 MHz if absent. The programs stay the same: only
their period follows the clock.
"""
from pathlib import Path
import sys

import cocotb
from cocotb.clock import Clock
from cocotb.task import bridge, resume
from cocotb.triggers import Event, First, Timer
from cocotb.utils import get_sim_time

ROOT = Path(__file__).resolve().parents[2]
sys.path[:0] = [str(ROOT / "tools/assembler"), str(ROOT / "tools/host"), str(ROOT / "tests/chip")]
import test_usb as chip  # noqa: E402
from spi_client import SpiClient  # noqa: E402

SDA, SCL = 4, 5   # channel 1's pins 0 and 1
# Nanoseconds. rise and answer are what we inflict; the rest are minimums we must meet.
def period(khz):
    """The rule in the programs' headers: 27 and 6 clocks at 20 MHz, 85 and 20 at 60 MHz."""
    return -(-(chip.CLOCK_HZ // (1000 * khz) - 11) // 7)


MODES = {
    "standard": dict(period=period(100), khz=100, rise=1000, answer=3450, low=4700, high=4000, hold_start=4000,
                     setup_start=4700, setup_data=250, setup_stop=4000, bus_free=4700, hold_data=300),
    "fast": dict(period=period(400), khz=400, rise=300, answer=900, low=1300, high=600, hold_start=600,
                 setup_start=600, setup_data=100, setup_stop=600, bus_free=1300, hold_data=300),
}
ADDRESS, REGISTER = 0x50, 0xA7


class Bus:
    """Open-drain wires plus one device. Any low wins; a released wire rises late."""

    def __init__(self, dut, mode):
        self.dut, self.mode = dut, mode
        self.level = {SDA: 1, SCL: 1}
        self.device_low = {SDA: False, SCL: False}
        self.changed, self.events = Event(), []
        self.written, self.starts, self.stops, self.stretch = [], 0, 0, 0
        self.bit = None
        self.holds, self.driven, self.pulled = [], 0, 0

    def low(self, pin):
        enable, out = int(self.dut.uio_oe.value), int(self.dut.uio_out.value)
        if (enable >> pin) & 1:
            assert not (out >> pin) & 1, "an open-drain wire was driven high"
            return True
        return self.device_low[pin]

    async def wires(self):
        while True:
            await First(self.dut.uio_out.value_change, self.dut.uio_oe.value_change, self.changed.wait())
            self.changed.clear()
            await Timer(1, unit="ns")
            now, driven = get_sim_time("ns"), int(self.dut.uio_oe.value)
            moved, self.driven = driven ^ self.driven, driven
            if moved >> SCL & 1 and driven >> SCL & 1:
                self.pulled = now
            if moved >> SDA & 1 and driven >> SCL & 1:
                self.holds.append(now - self.pulled)
            for pin in (SDA, SCL):
                if self.low(pin) and self.level[pin]:
                    self.set(pin, 0)
                elif not self.low(pin) and not self.level[pin]:
                    cocotb.start_soon(self.rise(pin))

    async def rise(self, pin):
        await Timer(self.mode["rise"], unit="ns")
        if not self.low(pin) and not self.level[pin]:
            self.set(pin, 1)

    def set(self, pin, level):
        self.level[pin] = level
        self.dut.uio_in.value = 0xCF | (self.level[SDA] << SDA) | (self.level[SCL] << SCL)
        self.events.append((get_sim_time("ns"), pin, level))
        self.device(pin, level)

    def device(self, pin, level):
        if pin == SDA and self.level[SCL]:
            if level:
                self.stops, self.bit = self.stops + 1, None
            else:
                self.starts, self.bit, self.shift, self.reading, self.first = self.starts + 1, -1, 0, False, True
        elif pin == SCL and self.bit is not None:
            if level:
                if 0 <= self.bit < 8:
                    self.shift = (self.shift << 1) | self.level[SDA]
                elif self.bit == 8 and self.reading and not self.first and self.level[SDA]:
                    self.bit = None       # controller's NACK ends the read
            else:
                self.bit = (self.bit + 1) % 9
                if self.bit == 8:
                    self.byte_done()
                elif self.bit == 0:
                    if self.reading:
                        self.first = False
                    self.shift = 0
                    cocotb.start_soon(self.answer(self.reading and not REGISTER >> 7))
                    if self.stretch:
                        cocotb.start_soon(self.hold_clock(self.stretch))
                        self.stretch = 0
                elif self.reading and not self.first:
                    cocotb.start_soon(self.answer(not (REGISTER >> (7 - self.bit)) & 1))

    def byte_done(self):
        if self.reading and not self.first:
            cocotb.start_soon(self.answer(False))
        elif self.first and self.written_address():
            cocotb.start_soon(self.answer(True))
        elif not self.first:
            self.written.append(self.shift)
            cocotb.start_soon(self.answer(True))
        if self.first and not self.reading:
            self.first = False

    def written_address(self):
        if self.shift >> 1 != ADDRESS:
            return False
        self.reading = bool(self.shift & 1)
        return True

    async def answer(self, low):
        # A low must be valid by the limit; a released wire also needs its rise time.
        await Timer(self.mode["answer"] - (0 if low else self.mode["rise"]), unit="ns")
        self.device_low[SDA] = low
        self.changed.set()

    async def hold_clock(self, nanoseconds):
        self.device_low[SCL] = True
        await Timer(nanoseconds, unit="ns")
        self.device_low[SCL] = False
        self.changed.set()


def measure(events):
    """Smallest value seen for each limit, and the shortest full clock cycle."""
    seen, last = {}, {}
    level = {SDA: 1, SCL: 1}

    def note(name, since, now):
        if since is not None:
            seen[name] = min(seen.get(name, 1e12), now - since)
    started = False
    for now, pin, value in events:
        if pin == SDA and level[SCL]:
            if value:
                note("setup_stop", last.get("rise"), now)
                last["stop"], started = now, False
            else:
                note("setup_start" if started else "bus_free", last.get("rise" if started else "stop"), now)
                last["start"], started = now, True
        elif pin == SDA:
            last["data"] = now
        elif value:
            note("low", last.get("fall"), now)
            note("setup_data", last.get("data"), now)
            note("cycle", last.get("rise") if last.get("rise", 0) > last.get("start", 0) else None, now)
            last["rise"] = now
        else:
            if last.get("start", -1) > last.get("rise", -1):
                note("hold_start", last["start"], now)
            else:
                note("high", last.get("rise"), now)
            last["fall"] = now
        level[pin] = value
    return seen


LIMITS = ("low", "high", "hold_start", "setup_start", "hold_data", "setup_data", "setup_stop", "bus_free")


def choose(name, edges):
    return dict(MODES[name], **({"rise": 10} if edges == "sharp" else {}))


def check(bus, title, limits=LIMITS):
    """Every limit in the list must have been exercised, and met."""
    mode, seen = bus.mode, measure(bus.events)
    if bus.holds:
        seen["hold_data"] = min(bus.holds)
    cocotb.log.info(f"{title}: up to {1e6 / seen['cycle']:.0f} kHz; " + ", ".join(f"{k} {v:.0f}" for k, v in seen.items()))
    for limit in limits:
        assert seen[limit] >= mode[limit], f"{limit}: {seen[limit]} ns, needs {mode[limit]}"
    assert seen["cycle"] >= 1e6 / mode["khz"], f"faster than {mode['khz']} kHz"


@cocotb.test(timeout_time=60, timeout_unit="ms")
@cocotb.parametrize(name=list(MODES), edges=["slow", "sharp"])
async def meets_limits(dut, name, edges):
    mode = choose(name, edges)
    dut.ena.value, dut.rst_n.value, dut.uio_in.value = 1, 0, 0xFF
    pins, bus = chip.Pins(dut), Bus(dut, mode)
    dut.uio_in.value = 0xFF
    cocotb.start_soon(Clock(dut.clk, chip.CLOCK_PS, unit="ps").start())
    await Timer(10 * chip.CLOCK_PS, unit="ps")
    dut.rst_n.value = 1
    await Timer(10 * chip.CLOCK_PS, unit="ps")
    cocotb.start_soon(bus.wires())

    @resume
    async def exchange(frame):
        return await chip.spi(dut, pins, frame)
    client = SpiClient(exchange, depth=56)

    def get():
        while not client.queues(1)["rx_count"]:
            pass
        return client.get_byte(1)

    @bridge
    def software():
        client.control(1)
        chip.load(client, 1, (ROOT / "programs/i2c_write_proto.asm").read_text(encoding="utf-8"), 1, mode["period"])
        answers = []
        for data in ([0x12, 0xED], [0x55]):
            client.put_byte(1, ADDRESS << 1)
            answers.append(get())
            for byte in data:
                bus.stretch = 3 * mode["low"]    # the device holds the clock low in this byte
                client.put_byte(1, 1)
                client.put_byte(1, byte)
                answers.append(get())
            client.put_byte(1, 0)
        client.put_byte(1, 0x22)                 # nobody is at this address
        answers.append(get())
        chip.load(client, 1, (ROOT / "programs/i2c_read1_proto.asm").read_text(encoding="utf-8"), 2, mode["period"], enable=False)
        for _ in range(2):                       # both waiting, so the bus-free time is the program's own
            client.put_byte(1, (ADDRESS << 1) | 1)
        client.control(1, enabled=True)
        answers += [get() for _ in range(4)]
        # A register read: START, address, register number, repeated START, address, data, STOP.
        chip.load(client, 1, (ROOT / "programs/i2c_combined1_proto.asm").read_text(encoding="utf-8"), 3, mode["period"])
        for command, byte in ((3, None), (0, ADDRESS << 1), (0, 0x3C), (3, None), (0, ADDRESS << 1 | 1), (0, 0xFF), (2, None)):
            client.put_byte(1, command)
            if byte is not None:
                client.put_byte(1, byte)
                answers += [get(), get()]
        return answers, client.basic_status(1)
    answers, status = await software()
    await Timer(50, unit="us")
    assert not status["sequencer_fault"] and not status["error"]
    assert bus.written == [0x12, 0xED, 0x55, 0x3C], bus.written
    # A write answers with the NACK bit; a read with the address byte's NACK, then the data.
    assert [a & 1 for a in answers[:6]] == [0, 0, 0, 0, 0, 1], answers
    assert answers[7:10:2] == [REGISTER, REGISTER] and answers[6] & 1 == answers[8] & 1 == 0, answers
    assert [a & 1 for a in answers[10::2]] == [0, 0, 0, 1] and answers[-1] == REGISTER, answers
    assert (bus.starts, bus.stops) == (7, 6) and bus.level == {SDA: 1, SCL: 1}
    check(bus, f"{name}, {edges} edges")
