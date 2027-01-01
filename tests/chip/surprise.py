"""Shared bench for the protocols the chip was not designed for: pads, host and mutations."""
import os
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
from proto_asm import assemble, make_image  # noqa: E402
from spi_client import SpiClient  # noqa: E402

CLOCK_NS = 50
# The settings in these tests are for 20 MHz. At another clock (USB_CLOCK_HZ) load() stretches them.
SCALE = chip.CLOCK_HZ / 20_000_000
SWAP_LATE = int(os.environ.get("SWAP_LATE", "0"))     # asks for every swap this many host commands later


def now():
    return get_sim_time("ns")


def program(name):
    return (ROOT / f"programs/{name}.asm").read_text(encoding="utf-8")


def words(name):
    return assemble(program(name), 58)[1]


def mutate(text, old, new):
    """A deliberately wrong program, to show that a check can fail."""
    assert text.count(old) == 1, f"pattern found {text.count(old)} times"
    return text.replace(old, new)


def reverse(byte):
    return int(f"{byte:08b}"[::-1], 2)


class Client(SpiClient):
    """The host. SWAP_LATE moves each swap against the traffic: reading the status disturbs nothing."""

    def __init__(self, *args, **kwargs):
        super().__init__(*args, **kwargs)
        self.started = set()

    def commit(self, channel, *args, **kwargs):
        if channel in self.started:
            for _ in range(SWAP_LATE):
                self.status(channel)
        self.started.add(channel)
        return super().commit(channel, *args, **kwargs)


class Pads:
    """The eight bidirectional wires, each pulled up. Peers drive with drive(pin, 0, 1 or None).

    A wire with a rise time goes high that long after the last low driver lets go.
    Two drivers at different levels are an error. Listeners get (time, pin, level).
    """

    def __init__(self, dut):
        self.dut, self.level = dut, [1] * 8
        self.peer, self.rise, self.pull = [None] * 8, [0] * 8, [1] * 8
        self.poke, self.listeners, self.log = Event(), [], []
        self.release = [None] * 8
        self.fights = []
        dut.uio_in.value = 0xFF

    def drive(self, pin, level):
        self.peer[pin] = level
        self.poke.set()

    def chip_drives(self, pin):
        return bool((int(self.dut.uio_oe.value) >> pin) & 1)

    def edges(self, pin):
        return [(t, level) for t, p, level in self.log if p == pin]

    def target(self, pin):
        ours = (int(self.dut.uio_out.value) >> pin) & 1 if self.chip_drives(pin) else None
        theirs = self.peer[pin]
        if None not in (ours, theirs) and ours != theirs:
            self.fights.append((now(), pin))
        driven = [v for v in (ours, theirs) if v is not None]
        return (min(driven), True) if driven else (self.pull[pin], False)

    def set(self, pin, level):
        self.level[pin] = level
        self.dut.uio_in.value = sum(v << i for i, v in enumerate(self.level))
        self.log.append((now(), pin, level))
        for listener in self.listeners:
            listener(now(), pin, level)

    async def later(self, pin):
        await Timer(self.rise[pin], unit="ns")
        self.release[pin] = None
        if self.target(pin) == (1, False) and not self.level[pin]:
            self.set(pin, 1)

    async def run(self):
        while True:
            for pin in range(8):
                level, driven = self.target(pin)
                if level != self.level[pin]:
                    if level and not driven and self.rise[pin]:
                        if self.release[pin] is None:
                            self.release[pin] = cocotb.start_soon(self.later(pin))
                        continue
                    self.set(pin, level)
                if self.release[pin] is not None:
                    self.release[pin].cancel()
                    self.release[pin] = None
            await First(self.dut.uio_out.value_change, self.dut.uio_oe.value_change, self.poke.wait())
            self.poke.clear()
            await Timer(1, unit="ns")   # level and enable can change together


async def boot(dut):
    """Reset the chip and return its pads and a host client."""
    dut.ena.value, dut.rst_n.value = 1, 0
    host_pins = chip.Pins(dut)
    pads = Pads(dut)
    cocotb.start_soon(Clock(dut.clk, chip.CLOCK_PS, unit="ps").start())
    await Timer(500, unit="ns")
    dut.rst_n.value = 1
    await Timer(500, unit="ns")
    cocotb.start_soon(pads.run())

    @resume
    async def exchange(frame):
        return await chip.spi(dut, host_pins, frame)
    return pads, Client(exchange, depth=58)


def load(client, channel, text, tag, period, first=False, exact=False, **config):
    """Upload and start a program. first releases the channel from reset.

    exact: the settings are for the clock in use already.
    """
    if not exact:
        period = round(period * SCALE)
        if "first_delay" in config:
            config["first_delay"] = round(config["first_delay"] * SCALE)
    if first:
        client.control(channel)
    bank = int(not client.status(channel)["bank"])
    client.upload(make_image(text, 58, channel, bank, tag, period, **config)[0])
    client.commit(channel, 60000, enable=True)
    client.wait_active(channel, bank, tag, max_polls=200)


def put(client, channel, data):
    client.send(channel, data)


def get(client, channel, count, polls=400):
    data = []
    while len(data) < count:
        waiting = client.queues(channel)["rx_count"]
        data += client.get_bytes(channel, min(waiting, count - len(data)))
        polls -= not waiting
        assert polls, f"no reply: got {data}"
    return data


def healthy(client, channel):
    status = client.basic_status(channel)
    assert not status["sequencer_fault"] and not status["error"], status


def fails(check, reason, *args):
    """The check must object, and for the stated reason."""
    try:
        check(*args)
    except AssertionError as problem:
        assert reason in str(problem), f"failed for another reason: {problem}"
        cocotb.log.info(f"noticed as intended: {str(problem).splitlines()[0]}")
        return
    raise AssertionError(f"wrong behaviour was not noticed: {reason}")


__all__ = ["bridge", "Timer", "cocotb"]
