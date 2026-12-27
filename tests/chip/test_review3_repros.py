"""Reproductions from the third review. Each asserts the documented behaviour, so a
failure is the bug and a repair makes it pass. See docs/review-findings-3.md.
"""
import cocotb
from cocotb.clock import Clock
from cocotb.triggers import FallingEdge

from test_random import CLOCK_PS, Host, Op, image_from, reset_chip


async def start(dut):
    cocotb.start_soon(Clock(dut.clk, CLOCK_PS, unit="ps").start())
    await reset_chip(dut)
    bus = Host(dut)
    for ch in (0, 1):
        await bus.send(Op.CONTROL, ch, 1)
    return bus


async def clocks(dut, count):
    for _ in range(count):
        await FallingEdge(dut.clk)


async def count_rises(dut, pin, seen):
    last = 1
    while True:
        await FallingEdge(dut.clk)
        level = int(dut.uio_out.value) >> pin & 1
        seen[0] += level and not last
        last = level


@cocotb.test(timeout_time=20, timeout_unit="ms")
async def transfer_after_stop_is_sent(dut):
    """STOP on the clock of the transfer's last event must not cancel the next transfer."""
    bus = await start(dut)
    # A timer of 40 clocks, ended early by pin 1. Then 0, 1, 0, 1 go out on pin 0.
    await bus.load(image_from("""
        PIN 1 0 1
        MOVI 10
again:  WAITPIN 1 0
        RXFER 10
        WAITPINT 1 1
        STOP
        XFER 4
        WAIT
        PIN 1 0 1
        JMP again
    """), 0)
    lost, seen = [], [0]
    cocotb.start_soon(count_rises(dut, 0, seen))
    for delay in range(20, 60):
        dut.uio_in.value = 0
        seen[0] = 0
        await clocks(dut, delay)
        dut.uio_in.value = 2
        await clocks(dut, 80)
        if seen[0] != 2:
            lost.append((delay, seen[0]))
    assert not lost, f"(clocks from the wait to the pin, pulses seen): {lost}"


@cocotb.test(timeout_time=20, timeout_unit="ms")
async def transfer_after_two_stops_is_sent(dut):
    """The same fault without any coincidence: a second STOP cancels the transfer after it."""
    bus = await start(dut)
    await bus.load(image_from("""
        PIN 1 0 1
        MOVI 10
        WAITPIN 1 1
        RXFER 10
        STOP
        STOP
        XFER 4
        WAIT
done:   JMP done
    """), 0)
    seen = [0]
    cocotb.start_soon(count_rises(dut, 0, seen))
    dut.uio_in.value = 2
    await clocks(dut, 100)
    assert seen[0] == 2, f"{seen[0]} pulses instead of 2"


@cocotb.test(timeout_time=20, timeout_unit="ms")
async def showing_bytes_ends_safe(dut):
    """KEEPRX gives the host bytes, so an earlier SAFE no longer allows a swap."""
    bus = await start(dut)
    await bus.load(image_from("""
        WAITPIN 1 1
        MOVI 0x11
        PUSHT
        SAFE
        KEEPRX                  ; the host sees the first half of a pair
        SETLOOP 255
wait:   LOOP wait
        SETLOOP 255
more:   LOOP more
        SETLOOP 255
last:   LOOP last
        SETLOOP 255
end:    LOOP end
        MOVI 0x22
        PUSH                    ; and now the second
        SAFE
done:   JMP done
    """), 0)
    await bus.load(image_from("SAFE\ndone: JMP done", 2), 0, 0, activate=False)
    dut.uio_in.value = 2                    # the command acts about 520 clocks after this
    await bus.send(Op.COMMIT, 0, 5000)
    await clocks(dut, 2000)
    assert await bus.send(Op.STATUS, 0, 1) & 0xFFFF == 2, "the swap did not happen"
    got = await bus.send(Op.STATUS, 0, 2) & 31
    assert got == 2, f"replaced between two halves: the host has {got} of 2 bytes"


async def cut_frame(dut, op, ch, arg, hold):
    """A whole request, then CS goes high the given number of clocks after its last SCK rise."""
    frame = int.from_bytes(bytes((0xA5, 0, op, ch)) + arg.to_bytes(4, "big"), "big")
    await FallingEdge(dut.clk)
    dut.ui_in.value = 0
    await clocks(dut, 8)
    for bit in range(63, -1, -1):
        mosi = (frame >> bit & 1) << 2
        dut.ui_in.value = mosi
        await clocks(dut, 4)
        dut.ui_in.value = mosi | 2
        await clocks(dut, 4 if bit else hold)
    dut.ui_in.value = 1
    await clocks(dut, 20)


@cocotb.test(timeout_time=20, timeout_unit="ms")
async def cut_command_stays_in_its_channel(dut):
    """A host that lets go during a command for channel 1 must not write to channel 0."""
    bus = await start(dut)
    await bus.load(image_from("""
        MOVI 0x55
        SETLOOP 8
fill:   PUSH
        LOOP fill
done:   JMP done
    """), 1)
    wrong = {}
    for op, arg in ((Op.RX4, 0), (Op.TX4, 0x01020304)):
        for hold in (1, 2, 3, 4, 8):
            before = await bus.send(Op.STATUS, 0, 2)
            await cut_frame(dut, op, 1, arg, hold)
            after = await bus.send(Op.STATUS, 0, 2)
            if after != before:
                wrong[Op(op).name, hold] = f"{(after >> 8 & 31) - (before >> 8 & 31)} bytes"
        await bus.send(Op.CLEAR_TX, 1)
    assert not wrong, f"channel 0's send queue gained, by command and clocks held: {wrong}"
