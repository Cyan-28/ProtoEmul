"""Strict pin-level reproductions for the review findings.

These assertions express the required behavior. A failure on the review baseline
is the reproducer, and a repair should make it pass.
"""
import cocotb
from cocotb.clock import Clock
from cocotb.task import bridge
from cocotb.triggers import FallingEdge, First, ReadOnly, Timer
from cocotb.utils import get_sim_time

from test_random import CLOCK_PS, Host, Op, Result, image_from, line_symbols, lsb_bits, reset_chip
import test_usb as usb_chip
from usb_host import UsbHost


async def pins_on(dut, ch, mask):
    while not (int(dut.uio_oe.value) >> (ch * 4)) & mask:
        await First(dut.uio_oe.value_change, Timer(500, unit="us"))
        assert (int(dut.uio_oe.value) >> (ch * 4)) & mask, "transmitter did not drive"


@cocotb.test(timeout_time=30, timeout_unit="ms")
async def swap_waits_for_packet(dut):
    cocotb.start_soon(Clock(dut.clk, CLOCK_PS, unit="ps").start())
    await reset_chip(dut)
    bus = Host(dut)
    await bus.send(Op.CONTROL, 0, 1)
    await bus.line(0x4000, 0, 2, owner=0)  # 1 cell per 1024 clocks
    await bus.load(image_from("""
        SAFE
        WAITPIN 3 1
        LPUT 165
        LEND
        SAFE
done:   JMP done
    """), 0)
    await bus.load(image_from("PIN 4 4 4\ndone: JMP done", 2), 0, 0, activate=False)
    await FallingEdge(dut.clk)
    dut.uio_in.value = 8
    await pins_on(dut, 0, 3)
    await bus.send(Op.COMMIT, 0, 30000)
    status = await bus.send(Op.STATUS, 0, 1)
    queues = await bus.send(Op.STATUS, 0, 2)
    assert queues & (1 << 18), "test did not sample a busy packet"
    assert status & 0xFFFF == 1 and status & (1 << 24), (
        f"tag={status & 0xFFFF} pending={bool(status & (1 << 24))} while line_busy=1")
    await Timer(700, unit="us")
    assert (await bus.send(Op.STATUS, 0, 1)) & 0xFFFF == 2


@cocotb.test(timeout_time=20, timeout_unit="ms")
async def owner_change_drops_old_packet(dut):
    cocotb.start_soon(Clock(dut.clk, CLOCK_PS, unit="ps").start())
    await reset_chip(dut)
    bus = Host(dut)
    for ch in (0, 1):
        await bus.send(Op.CONTROL, ch, 1)
    await bus.line(0x4000, 0, 2, owner=0)
    await bus.load(image_from("""
        WAITPIN 3 1
        LPUT 165
        LEND
done:   JMP done
    """), 0)
    await FallingEdge(dut.clk)
    dut.uio_in.value = 8
    await pins_on(dut, 0, 3)
    await bus.send(Op.LINE, 0, (10 << 16) | 3)
    assert int(dut.uio_oe.value) & 0x30 == 0, (
        f"old packet appeared on the new owner's undriven pins, OE={int(dut.uio_oe.value):02x}")


async def capture(dut, peer, trace, start, stop):
    def pins():
        return tuple((int(port.value) >> (peer * 4)) & 15 for port in (dut.uio_out, dut.uio_oe))

    last = pins()
    while not stop:
        await First(dut.uio_out.value_change, dut.uio_oe.value_change)
        await ReadOnly()
        state = pins()
        if state != last:
            trace.append((get_sim_time("ps") - start, *state))
            last = state


async def isolation_trajectory(dut, active, time_limit=None):
    await reset_chip(dut)
    bus = Host(dut)
    peer, aggressor = 1, 0
    await bus.send(Op.CONTROL, peer, 1)
    if active:
        await bus.send(Op.CONTROL, aggressor, 1)
        await bus.line(0, 32, 2, owner=aggressor)
        await bus.load(image_from("""
            SAFE
again:      WAITPIN 3 1
            LPUT 165
            WAITPIN 3 0
            LEND
            SAFE
            JMP again
        """), aggressor)
    # Pin 2 is a periodic timing witness. Pin 3 observes a documented JIF
    # predicate the non-owner should never observe from its peer's packets.
    await bus.load(image_from("""
again:  PIN 4 4 4
        RXFER 4
        WAIT
        PIN 4 0 4
        RXFER 4
        WAIT
        JNOT UNDERRUN again
        PIN 8 8 8
        JMP again
    """, period=19), peer, activate=False)
    start = get_sim_time("ps")
    trace = []
    stop = []
    cocotb.start_soon(capture(dut, peer, trace, start, stop))
    await bus.send(Op.COMMIT_ENABLE, peer, 200)
    if active:
        await FallingEdge(dut.clk)
        dut.uio_in.value = 8
        await Timer(15, unit="us")
        status = await bus.send(Op.STATUS, aggressor, 2)
        assert status & (1 << 19), "aggressor did not underrun"
        await FallingEdge(dut.clk)
        dut.uio_in.value = 0
        await bus.load(image_from("PIN 8 8 8\nTRAP", 2), aggressor, 0)
        assert await bus.send(Op.STATUS, aggressor) & (1 << 6), "aggressor did not fault"
        await bus.load(image_from("SAFE\nend: JMP end", 3), aggressor, 1, activate=False)
        await bus.send(Op.COMMIT, aggressor, 50)
        lifecycle = await bus.send(Op.STATUS, aggressor, 1)
        assert lifecycle & (1 << 21) and lifecycle & (1 << 25), hex(lifecycle)
        await bus.send(Op.CONTROL, aggressor, 0)
        await bus.send(Op.STATUS, aggressor, 1)
    else:
        await Timer(time_limit - (get_sim_time("ps") - start), unit="ps")
    duration = get_sim_time("ps") - start
    stop.append(True)
    return list(trace), duration


@cocotb.test(timeout_time=60, timeout_unit="ms")
async def channel_isolation(dut):
    cocotb.start_soon(Clock(dut.clk, CLOCK_PS, unit="ps").start())
    active, duration = await isolation_trajectory(dut, True)
    idle, _ = await isolation_trajectory(dut, False, duration)
    assert len(active) > 20 and len(idle) > 20
    for index, (a, b) in enumerate(zip(active, idle)):
        assert a == b, f"peer transition {index}: busy peer {a}, idle peer {b} (ps, data, OE)"
    assert len(active) == len(idle), (len(active), len(idle))


@cocotb.test(timeout_time=20, timeout_unit="ms")
async def rx_requires_trailing_stuff(dut):
    cocotb.start_soon(Clock(dut.clk, CLOCK_PS, unit="ps").start())
    await reset_chip(dut)
    bus = Host(dut)
    await bus.send(Op.CONTROL, 0, 1)
    cell_ps = 8 * CLOCK_PS
    await bus.line(0, 32 | (6 << 10), 0, 0, 0, 0, 0, 0x9600, owner=0)
    await bus.load(image_from("""
again:  LNEXT
data:   LGET
        JIF END check
        PUSHT
        JMP data
check:  JNOT GOOD reject
        KEEPRX
        JMP again
reject: DROPRX
        JMP again
    """), 0)

    async def packet(proper):
        raw = lsb_bits((0x96, 0xFC))
        cells = line_symbols(raw + ([0] if proper else []), 0) + [0, 0, 2]
        for value in cells:
            dut.uio_in.value = value
            await Timer(cell_ps, unit="ps")

    await FallingEdge(dut.clk)
    await packet(True)
    assert await bus.send(Op.RX, 0) == 0xFC, "test peer cannot send a valid packet"
    await packet(False)
    result, data = await bus.spi.exchange(Op.RX, 0)
    assert (result, data) == (Result.WOULD_BLOCK, 0), (
        f"missing trailing stuffed bit accepted: result={result}, byte={data:#x}")


@cocotb.test(timeout_time=20, timeout_unit="ms")
async def usb_reset_discards_old_setup(dut):
    pins, client = await usb_chip.boot(dut)

    @bridge
    def configure():
        client.control(0)
        client.line_setup(usb_chip.line_config.usb_low_speed(usb_chip.CLOCK_HZ), owner=0)
        usb_chip.load(client, 0, usb_chip.PROGRAM, 1, 16)
        return usb_chip.UsbFirmware(client, 0, {0x0100: usb_chip.DEVICE}, clock=usb_chip.seconds)

    firmware = await configure()
    usb = UsbHost(pins)
    await usb.give(0x2D, 0xC3, bytes.fromhex("0005150000000000"))
    assert (await bridge(client.queues)(0))["rx_count"] == 12
    await usb.reset()
    assert (await bridge(client.queues)(0))["line_long_low"]
    # The PC's first request after the reset must get its own answer.
    running = [True]

    @bridge
    def software():
        while running:
            firmware.poll()
    task = cocotb.start_soon(software())
    await Timer(2, unit="ms")  # USB gives a device 10 ms to recover from a reset
    assert await usb.control_read(bytes.fromhex("8006000100001200")) == usb_chip.DEVICE
    running.clear()
    await task
    assert firmware.address == 0 and firmware.new_address is None and not firmware.reply, (
        f"before-reset SET_ADDRESS replayed after reset: pending={firmware.new_address} reply={firmware.reply}")
