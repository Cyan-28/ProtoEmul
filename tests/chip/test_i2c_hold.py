"""I2C data hold time of every controller program, at the chip's pins.

UM10204 table 10, note 3: a device must hold SDA for at least 300 ns after SCL starts to
fall, "to bridge the undefined region of the falling edge of SCL". A clock wire that falls
slowly can otherwise still read high when SDA moves, and the target sees a START or STOP.

`holds_data` fails on the programs as they are. See docs/review-findings.md.
"""
from pathlib import Path
import sys

import cocotb
from cocotb.clock import Clock
from cocotb.task import bridge, resume
from cocotb.triggers import Timer
from cocotb.utils import get_sim_time

ROOT = Path(__file__).resolve().parents[2]
sys.path[:0] = [str(ROOT / "tools/host"), str(ROOT / "tests/chip")]
import test_i2c_speed as speed  # noqa: E402
from test_i2c_speed import ADDRESS, SCL, SDA, chip  # noqa: E402
from spi_client import SpiClient  # noqa: E402

HOLD_NS = 300
# Bytes to queue one at a time, each with the number of answers to wait for.
PROGRAMS = {
    "i2c_write_proto": [(ADDRESS << 1, 1), (1, 0), (0x55, 1), (1, 0), (0xAA, 1), (0, 0)],
    "i2c_read1_proto": [((ADDRESS << 1) | 1, 2)],
    "i2c_read_proto": [((ADDRESS << 1) | 1, 1), (0, 1), (1, 1)],
    "i2c_probe_proto": [(ADDRESS << 1, 1)],
    "i2c_combined1_proto": [(3, 0), (0, 0), (ADDRESS << 1, 2), (0, 0), (0x55, 2), (3, 0),
                            (0, 0), ((ADDRESS << 1) | 1, 2), (0, 0), (0xFF, 2), (2, 0)],
}


async def run(dut, name, fall):
    """Play the program against test_i2c_speed's device, whose clock wire falls `fall` ns late."""
    mode = speed.MODES["fast"]
    dut.ena.value, dut.rst_n.value, dut.uio_in.value = 1, 0, 0xFF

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

    pins, bus = chip.Pins(dut), Bus(dut, mode)
    holds, moves = [], {"scl": None, "sda": None}

    async def watch():
        before = 0
        while True:
            await dut.uio_oe.value_change
            now, drive = get_sim_time("ns"), int(dut.uio_oe.value)
            changed, before = drive ^ before, drive
            if changed >> SCL & 1 and drive >> SCL & 1:
                moves["scl"] = now
            if changed >> SDA & 1 and drive >> SCL & 1:
                holds.append(now - moves["scl"])
    cocotb.start_soon(Clock(dut.clk, chip.CLOCK_PS, unit="ps").start())
    await Timer(10 * chip.CLOCK_PS, unit="ps")
    dut.rst_n.value = 1
    await Timer(10 * chip.CLOCK_PS, unit="ps")
    cocotb.start_soon(bus.wires())
    cocotb.start_soon(watch())

    @resume
    async def exchange(frame):
        return await chip.spi(dut, pins, frame)
    client = SpiClient(exchange, depth=48)

    @bridge
    def software():
        client.control(1)
        chip.load(client, 1, (ROOT / f"programs/{name}.asm").read_text(encoding="utf-8"), 1, mode["period"])
        answers = []
        for value, count in PROGRAMS[name]:
            client.put_byte(1, value)
            for _ in range(count):
                for _ in range(200):
                    if client.queues(1)["rx_count"]:
                        break
                else:
                    return answers, "no answer"
                answers.append(client.get_byte(1))
        return answers, client.basic_status(1)
    answers, status = await software()
    await Timer(30, unit="us")
    return bus, holds, answers, status


@cocotb.test(timeout_time=30, timeout_unit="ms")
@cocotb.parametrize(name=list(PROGRAMS))
async def holds_data(dut, name):
    bus, holds, answers, status = await run(dut, name, 0)
    assert status != "no answer" and not status["error"], (answers, status)
    starts = 2 if "combined" in name else 1
    assert (bus.starts, bus.stops) == (starts, 1), (bus.starts, bus.stops, answers)
    cocotb.log.info(f"{name}: SDA moves {min(holds):.0f} to {max(holds):.0f} ns after SCL, answers {bytes(answers).hex()}")
    assert min(holds) >= HOLD_NS, f"{name}: SDA moves {min(holds):.0f} ns after SCL is pulled low, needs {HOLD_NS}"


@cocotb.test(timeout_time=30, timeout_unit="ms")
@cocotb.parametrize(fall=[40, 100, 300])
async def slow_clock_fall(dut, fall):
    """The same write with a clock wire that falls late by an amount fast mode allows."""
    bus, _, answers, status = await run(dut, "i2c_write_proto", fall)
    assert (bus.starts, bus.stops, bus.written) == (1, 1, [0x55, 0xAA]), (
        f"SCL falls {fall} ns late: target saw {bus.starts} STARTs, {bus.stops} STOPs, data {bus.written}, {status}")
