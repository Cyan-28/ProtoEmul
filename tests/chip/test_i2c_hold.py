"""Every I2C controller program at the chip's pins, against every limit of both modes.

UM10204 table 10, note 3: a device must hold SDA for at least 300 ns after SCL starts to
fall, "to bridge the undefined region of the falling edge of SCL". A clock wire that falls
slowly can otherwise still read high when SDA moves, and the target sees a START or STOP.

test_i2c_speed.py has the limits, the device and the choice of clock.
"""
from pathlib import Path
import sys

import cocotb
from cocotb.clock import Clock
from cocotb.task import bridge, resume
from cocotb.triggers import Timer

ROOT = Path(__file__).resolve().parents[2]
sys.path[:0] = [str(ROOT / "tools/host"), str(ROOT / "tests/chip")]
import test_i2c_speed as speed  # noqa: E402
from test_i2c_speed import ADDRESS, REGISTER, SCL, SDA, chip  # noqa: E402
from spi_client import SpiClient  # noqa: E402

WRITE, READ = ADDRESS << 1, ADDRESS << 1 | 1
# Bytes to queue together, each group with the number of answers to wait for. The second
# transaction is queued before the first has stopped, so the gap between them is the program's own.
PROGRAMS = {
    "i2c_write_proto": [([WRITE], 1), ([1, 0x55], 1), ([1, 0xAA], 1), ([0, WRITE], 1), ([0], 0)],
    "i2c_read1_proto": [([READ, READ], 4)],
    "i2c_read_proto": [([READ], 1), ([0], 1), ([1, READ], 2), ([1], 1)],
    "i2c_probe_proto": [([WRITE, WRITE], 2)],
    "i2c_combined1_proto": [([3, 0, WRITE], 2), ([0, 0x55], 2), ([3, 0, READ], 2), ([0, 0xFF], 2),
                            ([2, 3, 0, WRITE], 2), ([2], 0)],
}


async def boot(dut, bus):
    dut.ena.value, dut.rst_n.value = 1, 0
    pins = chip.Pins(dut)
    dut.uio_in.value = 0xCF | bus.level[SDA] << SDA | bus.level[SCL] << SCL
    cocotb.start_soon(Clock(dut.clk, chip.CLOCK_PS, unit="ps").start())
    await Timer(10 * chip.CLOCK_PS, unit="ps")
    dut.rst_n.value = 1
    await Timer(10 * chip.CLOCK_PS, unit="ps")
    cocotb.start_soon(bus.wires())

    @resume
    async def exchange(frame):
        return await chip.spi(dut, pins, frame)
    return SpiClient(exchange, depth=58)


def source(name):
    return (ROOT / f"programs/{name}.asm").read_text(encoding="utf-8")


async def run(dut, name, mode, fall=0):
    """Play the program against test_i2c_speed's device, whose clock wire falls `fall` ns late."""
    class Bus(speed.Bus):
        falling = False

        def set(self, pin, level):
            if pin == SCL and not level and fall:
                if not self.falling:
                    self.falling = True
                    cocotb.start_soon(self.late_fall())
            else:
                super().set(pin, level)

        async def late_fall(self):
            await Timer(fall, unit="ns")
            self.falling = False
            super().set(SCL, 0)

    bus = Bus(dut, mode)
    client = await boot(dut, bus)

    @bridge
    def software():
        client.control(1)
        chip.load(client, 1, source(name), 1, mode["period"])
        answers = []
        for values, count in PROGRAMS[name]:
            client.send(1, values)
            for _ in range(count):
                for _ in range(200):
                    if client.queues(1)["rx_count"]:
                        break
                else:
                    return answers, "no answer"
                answers.append(client.get_byte(1))
        return answers, client.basic_status(1)
    answers, status = await software()
    await Timer(100, unit="us")
    return bus, answers, status


@cocotb.test(timeout_time=30, timeout_unit="ms")
@cocotb.parametrize(name=list(PROGRAMS), mode=list(speed.MODES), edges=["slow", "sharp"])
async def meets_limits(dut, name, mode, edges):
    bus, answers, status = await run(dut, name, speed.choose(mode, edges))
    assert status != "no answer" and not status["error"], (answers, status)
    combined = "combined" in name
    assert (bus.starts, bus.stops) == (3 if combined else 2, 2), (bus.starts, bus.stops, answers)
    nacks = {"i2c_write_proto": [0, 0, 0, 0], "i2c_probe_proto": [0, 0]}
    if name in nacks:
        assert answers == nacks[name], answers
    else:
        assert answers.count(REGISTER) == (1 if combined else 2 if name == "i2c_read1_proto" else 3), bytes(answers).hex()
    speed.check(bus, f"{name}, {mode}, {edges} edges",
                [limit for limit in speed.LIMITS if combined or limit != "setup_start"])


@cocotb.test(timeout_time=30, timeout_unit="ms")
@cocotb.parametrize(fall=[40, 100, 300])
async def slow_clock_fall(dut, fall):
    """The same write with a clock wire that falls late by an amount fast mode allows."""
    bus, _, status = await run(dut, "i2c_write_proto", speed.MODES["fast"], fall)
    assert (bus.starts, bus.stops, bus.written) == (2, 2, [0x55, 0xAA]), (
        f"SCL falls {fall} ns late: target saw {bus.starts} STARTs, {bus.stops} STOPs, data {bus.written}, {status}")


@cocotb.test(timeout_time=30, timeout_unit="ms")
@cocotb.parametrize((("release", "mode", "edges"), [
    (0, "fast", "sharp"), (3, "fast", "slow"), (None, "standard", "slow"),
    (9, "standard", "slow"), (9, "standard", "sharp"), (9, "fast", "slow"), (9, "fast", "sharp")]))
async def bus_clear(dut, release, mode, edges):
    """A device holds SDA low until it has seen `release` clocks: 0 not at all, None for ever."""
    limits = speed.choose(mode, edges)

    class Stuck(speed.Bus):
        clocks = 0

        def set(self, pin, level):
            super().set(pin, level)
            if pin == SCL and level:
                self.clocks += 1
            elif pin == SCL and self.clocks == release:
                cocotb.start_soon(self.answer(False))
    bus = Stuck(dut, limits)
    if release != 0:
        bus.level[SDA], bus.device_low[SDA] = 0, True
    client = await boot(dut, bus)

    def answer():
        while not client.queues(1)["rx_count"]:
            pass
        return client.get_byte(1)

    @bridge
    def clear():
        client.control(1)
        chip.load(client, 1, source("i2c_bus_clear_proto"), 1, limits["period"])
        return answer(), client.basic_status(1)
    result, status = await clear()
    await Timer(50, unit="us")
    assert not status["error"] and not status["sequencer_fault"]
    if release is None:
        assert result == 0 and bus.clocks == 9 and bus.level == {SDA: 0, SCL: 0}, (result, bus.clocks, bus.level)
        return
    assert result == 1 and bus.level == {SDA: 1, SCL: 1}, (result, bus.level)
    assert (bus.clocks, bus.stops) == ((10, 1) if release else (0, 0)), (bus.clocks, bus.stops)
    if release:
        speed.check(bus, f"bus clear after {release}, {mode}, {edges} edges",
                    ("low", "high", "hold_data", "setup_data", "setup_stop"))

    @bridge
    def successor():
        chip.load(client, 1, source("i2c_read1_proto"), 2, limits["period"])
        client.put_byte(1, READ)
        return [answer(), answer()]
    assert (await successor())[1] == REGISTER, "the bus does not work afterwards"
