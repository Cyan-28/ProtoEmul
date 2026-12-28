"""Each channel's packet engine obeys its own channel only, and lets go of the pins at once."""
from pathlib import Path
import sys

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import FallingEdge, Timer
from cocotb.utils import get_sim_time

ROOT = Path(__file__).resolve().parents[2]
sys.path[:0] = [str(ROOT / "tools/host"), str(ROOT / "tests/chip")]
from spi_host import Op  # noqa: E402
from test_random import CLOCK_PS, Host, image_from, reset_chip  # noqa: E402

CELL = (1024, 512)              # clocks for each bit, so settings that cross over show up
PROGRAM = "WAITPIN 3 1\nLPUT 0xa5\nLEND\ndone: JMP done"
OFF, ON = 10 << 16, 10 << 16 | 1


async def edges(dut, channel, trace):
    """Every change of one channel's driven pair, as (clock, pair or None)."""
    last = None
    while True:
        await FallingEdge(dut.clk)
        driven = int(dut.uio_oe.value) >> 4 * channel & 3
        pair = int(dut.uio_out.value) >> 4 * channel & 3 if driven else None
        if pair != last:
            trace.append((round(get_sim_time("ps") / CLOCK_PS), pair))
            last = pair


@cocotb.test(timeout_time=20, timeout_unit="ms")
@cocotb.parametrize(victim=[0, 1], how=["switch off", "reset"])
async def one_stops_the_other_goes_on(dut, victim, how):
    cocotb.start_soon(Clock(dut.clk, CLOCK_PS, unit="ps").start())
    await reset_chip(dut)
    bus, traces = Host(dut), ([], [])
    dut.uio_in.value = 0
    for ch in (0, 1):
        await bus.send(Op.CONTROL, ch, 1)
        await bus.line(2**24 // CELL[ch], 0, 2, owner=ch)       # plain levels, two low cells to end
        await bus.load(image_from(PROGRAM), ch)
        cocotb.start_soon(edges(dut, ch, traces[ch]))
    await FallingEdge(dut.clk)
    dut.uio_in.value = 0x88                 # both start together
    await Timer(100 * CLOCK_PS, unit="ps")
    assert int(dut.uio_oe.value) & 0x33 == 0x33, "both packets must be on the wires"
    if how == "reset":
        await bus.send(Op.CONTROL, victim, 0)
    else:
        await bus.send(Op.LINE, victim, OFF)
    await Timer(4 * CLOCK_PS, unit="ps")
    driven = [int(dut.uio_oe.value) >> 4 * ch & 3 for ch in (0, 1)]
    assert driven[victim] == 0, f"{how}: the pair is still driven"
    assert driven[1 - victim] == 3, f"{how}: the other channel's packet was cut"
    await Timer(12 * max(CELL) * CLOCK_PS, unit="ps")
    other, cell = traces[1 - victim], CELL[1 - victim]
    # 0xa5, lowest bit first, is 1010 0101; then both wires low for two cells.
    start = other[0][0]
    got = [(round((at - start) / cell, 2), pair) for at, pair in other]
    want = [(0, 1), (1, 2), (2, 1), (3, 2), (5, 1), (6, 2), (7, 1), (8, 0), (10, None)]
    assert got == want, f"the other channel sent {got}"
    assert traces[victim][-1][1] is None and len(traces[victim]) < len(want), "the stopped packet came back"
