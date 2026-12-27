"""Host commands that move up to four bytes: random use, and program changes during them."""
import os
import random

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import FallingEdge, Timer

from test_random import CLOCK_PS, Host, image_from, reset_chip, upload
from spi_host import Op, Result

FIRST, TRIALS = 509, 12           # clocks into the exchange; the command acts at about 520
SEED = int(os.environ.get("PE_BURST_SEED", "77"), 0)


def number(data):
    return int.from_bytes(bytes(data), "big")


@cocotb.test(timeout_time=100, timeout_unit="ms")
async def random_bursts(dut):
    """Both queues against lists, with the program stopped and running, single bytes mixed in."""
    cocotb.start_soon(Clock(dut.clk, CLOCK_PS, unit="ps").start())
    await reset_chip(dut)
    bus, rng, seen = Host(dut), random.Random(SEED), set()
    for ch in (0, 1):
        await bus.send(Op.TX2, ch, 0x1234, result=Result.CHANNEL_RESET)
        await bus.send(Op.CONTROL, ch, 1)
        await bus.load(image_from("again: POP\nPUSH\nJMP again"), ch)
        await bus.send(Op.CONTROL, ch, 1)
    waiting = {0: [[], []], 1: [[], []]}      # to the program, from the program
    for step in range(260):
        ch = rng.randrange(2)
        sending, ready = waiting[ch]
        kind = rng.random()
        if kind < 0.12:
            # Let the echo program run. One byte can be held between its queues.
            await bus.send(Op.CONTROL, ch, 3)
            await Timer(200 * CLOCK_PS, unit="ps")
            if len(ready) + len(sending) <= 16:
                await bus.send(Op.CONTROL, ch, 1)
                ready += sending
                sending.clear()
            else:                             # full: take some and let it finish
                while len(ready) + len(sending) > 16:
                    got = await bus.send(Op.RX4, ch)
                    ready += sending
                    assert got == number(ready[:4]), (step, hex(got), ready)
                    sending[:], ready[:] = ready[20:], ready[4:20]
                await Timer(200 * CLOCK_PS, unit="ps")
                await bus.send(Op.CONTROL, ch, 1)
                ready += sending
                sending.clear()
        elif kind < 0.62:
            data = [rng.randrange(256) for _ in range(rng.randint(1, 4))]
            fits = len(sending) + len(data) <= 16
            op = Op.TX if len(data) == 1 and rng.random() < 0.3 else Op.TX1 + len(data) - 1
            await bus.send(op, ch, number(data), result=Result.OK if fits else Result.WOULD_BLOCK)
            sending += data if fits else []
            seen.add((op, fits))
        else:
            count = rng.randint(1, 4)
            op = Op.RX if count == 1 and rng.random() < 0.3 else Op.RX1 + count - 1
            enough = len(ready) >= count
            got = await bus.send(op, ch, result=Result.OK if enough else Result.WOULD_BLOCK)
            if enough:
                assert got == number(ready[:count]), (step, op, hex(got), ready)
                del ready[:count]
            seen.add((op, enough))
        levels = await bus.send(Op.STATUS, ch, 2)
        assert (levels & 31, levels >> 8 & 31) == (len(ready), len(sending)), (step, hex(levels))
    for op in (*range(Op.TX2, Op.TX4 + 1), *range(Op.RX2, Op.RX4 + 1)):
        assert {(op, True), (op, False)} <= seen, f"{Op(op).name} not covered: {seen}"
    for op, arg in ((Op.TX1, 0x100), (Op.TX2, 0x10000), (Op.TX3, 1 << 24), (Op.RX4, 1), (0x3C, 0), (0x33, 0)):
        await bus.send(op, 0, arg, result=Result.BAD_COMMAND)
    levels = await bus.send(Op.STATUS, 0, 2)
    assert (levels & 31, levels >> 8 & 31) == tuple(map(len, reversed(waiting[0])))


def program(first):
    """Give the host eight bytes, then allow a replacement when pin 0 rises."""
    pushes = "\n".join(f"MOVI {first + i}\nPUSH" for i in range(8))
    return f"{pushes}\nWAITPIN 0 1\nSAFE\nhere: JMP here"


async def change_during(dut, op, arg):
    """Move the program change across the command one clock at a time; list what happens."""
    cocotb.start_soon(Clock(dut.clk, CLOCK_PS, unit="ps").start())
    await reset_chip(dut)
    bus, outcomes = Host(dut), []
    await bus.send(Op.CONTROL, 0, 1)
    await bus.load(image_from(program(0x10), 1), 0)
    ready = list(range(0x10, 0x18))
    for trial in range(TRIALS):
        new = list(range(0x10 * (2 + trial % 8), 0x10 * (2 + trial % 8) + 8))
        await upload(bus.send, image_from(program(new[0]), 2 + trial), 0, trial % 2)
        await bus.send(Op.COMMIT, 0, 3 << 16 | 60000)       # pending until the pin rises
        levels = await bus.send(Op.STATUS, 0, 2)
        assert levels & 0x1F1F == len(ready), (trial, hex(levels))

        async def pulse():
            await FallingEdge(dut.clk)
            await Timer((FIRST + trial) * CLOCK_PS, unit="ps")
            dut.uio_in.value = 1                 # too short for the next program to see
            await Timer(4 * CLOCK_PS, unit="ps")
            dut.uio_in.value = 0
        moving = cocotb.start_soon(pulse())
        result, payload = await bus.spi.exchange(op, 0, arg)
        await moving
        status = await bus.send(Op.STATUS, 0, 1)
        assert status & 0xFFFF == 2 + trial and not status >> 24 & 1, hex(status)
        levels = await bus.send(Op.STATUS, 0, 2)
        left, sent = levels & 31, levels >> 8 & 31
        outcomes.append((Result(result).name, payload, sent, left, number(ready[:4]), number(new[:4])))
        await bus.send(Op.CLEAR_TX, 0)
        ready = new[-left:]
    dut._log.info("\n".join(map(str, outcomes)))
    return outcomes


@cocotb.test(timeout_time=200, timeout_unit="ms")
async def change_during_write(dut):
    """All four bytes are there afterwards, or none."""
    order = []
    for result, _, sent, _, _, _ in await change_during(dut, Op.TX4, 0xA1B2C3D4):
        assert (result, sent) in (("OK", 4), ("RETRY_FLUSH", 0), ("OK", 0)), (result, sent)
        order.append((result, sent))
    assert order == sorted(order, key=[("OK", 4), ("RETRY_FLUSH", 0), ("OK", 0)].index), order
    assert order.count(("RETRY_FLUSH", 0)) == 1 and order.count(("OK", 0)) >= 4 and order[0][1], order


@cocotb.test(timeout_time=200, timeout_unit="ms")
async def change_during_read(dut):
    """Four bytes of one program, never a mixture, and the rest still in the queue."""
    names = []
    for result, payload, _, left, old, new in await change_during(dut, Op.RX4, 0):
        if result == "OK":
            assert (payload, left) in ((old, 8), (new, 4)), (hex(payload), left)
            names.append("new" if left == 4 else "old")
        else:
            assert payload == 0 and left == 8 and result in ("RETRY_FLUSH", "WOULD_BLOCK")
            names.append(result)
    order = ["new", "WOULD_BLOCK", "RETRY_FLUSH", "old"]
    assert names == sorted(names, key=order.index), names
    assert names.count("RETRY_FLUSH") == 4 and "old" in names, names
