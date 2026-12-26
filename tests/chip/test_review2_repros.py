"""Reproductions from the second review. Each asserts the documented behaviour, so a
failure is the bug and a repair makes it pass. See docs/review-findings.md.

Delays between instructions are swept one clock at a time, because each of these
needs two events on the same clock.
"""
import cocotb
from cocotb.clock import Clock
from cocotb.triggers import FallingEdge, Timer

from test_random import CLOCK_PS, Host, Op, image_from, line_symbols, lsb_bits, reset_chip

TICKS = 4                                  # clocks per bit in these settings
SETTINGS = (0, (256 // TICKS), 0x002)      # NRZ, two cells both low as the end marker


async def start(dut, channels=(0, 1)):
    cocotb.start_soon(Clock(dut.clk, CLOCK_PS, unit="ps").start())
    await reset_chip(dut)
    bus = Host(dut)
    for ch in channels:
        await bus.send(Op.CONTROL, ch, 1)
    return bus


async def listen(dut, owner, packets, ticks=TICKS):
    """Append the bytes of every packet on the owner's pins, whole or cut off."""
    shift = 4 * owner

    async def pair():
        await FallingEdge(dut.clk)
        driven = (int(dut.uio_oe.value) >> shift) & 3
        return (int(dut.uio_out.value) >> shift) & 3 if driven else None
    while True:
        while await pair() is None:
            pass
        bits = []
        for _ in range(ticks // 2 - 1):
            await pair()
        while True:
            level = await pair()
            if not level:
                break
            bits.append(int(level == 1))
            for _ in range(ticks - 1):
                await pair()
        assert len(bits) % 8 == 0, bits
        packets.append(bytes(sum(b << i for i, b in enumerate(bits[n:n + 8])) for n in range(0, len(bits), 8)))
        while await pair() is not None:
            pass


async def sweep(dut, source, delays, allowed):
    """Run the program's loop once for each delay; it takes the delay from the queue."""
    bus = await start(dut, (0,))
    await bus.line(*SETTINGS, owner=0)
    await bus.load(image_from(source), 0)
    packets, wrong, seen = [], {}, set()
    cocotb.start_soon(listen(dut, 0, packets))
    for delay in delays:
        packets.clear()
        await bus.send(Op.TX, 0, delay)
        await Timer(12, unit="us")
        got = tuple(p.hex() for p in packets)
        seen.add(got)
        if got not in allowed:
            wrong[delay] = got
    dut._log.info(f"outcomes {sorted(seen)}; wrong {wrong}")
    assert seen & set(allowed) == set(allowed), f"the sweep never reached one side: {seen}"
    assert not wrong, f"delay in clocks and packets seen: {wrong}"


@cocotb.test(timeout_time=20, timeout_unit="ms")
async def late_byte_starts_no_packet(dut):
    """The second byte misses its slot by one clock: it must be dropped, not sent alone."""
    await sweep(dut, """
again:  POP
        SETLOOPA
        LPUT 0xa5
wait:   LOOP wait
        LPUT 0xc3
        LEND
        LNEXT
        LPUT 0x3c
        LEND
        SAFE
        JMP again
    """, range(20, 45), [("a5c3", "3c"), ("a5", "3c")])


@cocotb.test(timeout_time=20, timeout_unit="ms")
async def late_end_spares_next_packet(dut):
    """LEND misses its slot by one clock: this packet may be cut, the next must be sent."""
    await sweep(dut, """
again:  POP
        SETLOOPA
        LPUT 0xa5
wait:   LOOP wait
        LEND
        LNEXT
        LPUT 0x3c
        LEND
        SAFE
        JMP again
    """, range(20, 45), [("a5", "3c")])


@cocotb.test(timeout_time=20, timeout_unit="ms")
async def new_program_sends_first_packet(dut):
    """The old program was cut short and never said LEND; its successor must not suffer."""
    bus = await start(dut, (0,))
    await bus.line(*SETTINGS, owner=0)
    packets = []
    cocotb.start_soon(listen(dut, 0, packets))
    await bus.load(image_from("LPUT 0xa5\nagain: JNOT UNDERRUN again\nSAFE\ndone: JMP done"), 0)
    await bus.load(image_from("LNEXT\nLPUT 0x3c\nLEND\nLNEXT\nLPUT 0x5a\nLEND\ndone: JMP done", 2), 0, 0)
    await Timer(20, unit="us")
    assert packets == [b"\xa5", b"\x3c", b"\x5a"], packets


async def hand_over(dut, bus, packet, waiting):
    """Channel 0 is in the middle of a slow packet when the engine goes to channel 1."""
    await bus.line(0x4000, 0, 2, owner=0)          # 1024 clocks per bit
    await bus.load(image_from(packet), 0)
    await bus.load(image_from(waiting, 7), 1)
    await FallingEdge(dut.clk)
    dut.uio_in.value = 8                           # start it only now
    await Timer(10, unit="us")
    assert int(dut.uio_oe.value) & 3 == 3, "no packet on the wire"
    await bus.send(Op.LINE, 0, (10 << 16) | 3)


@cocotb.test(timeout_time=20, timeout_unit="ms")
async def hand_over_keeps_safe(dut):
    """A channel waiting for work after SAFE can still be swapped when it is given the engine."""
    bus = await start(dut)
    await hand_over(dut, bus, "WAITPIN 3 1\nLPUT 0xa5\nLEND\ndone: JMP done", "SAFE\nPOP\ndone: JMP done")
    await bus.load(image_from("SAFE\ndone: JMP done", 8), 1, 0, activate=False)
    await bus.send(Op.COMMIT, 1, 2000)
    await Timer(200, unit="us")
    status = await bus.send(Op.STATUS, 1, 1)
    assert status & 0xFFFF == 8 and not status & (1 << 21), f"swap failed, status {status:#x}"


@cocotb.test(timeout_time=20, timeout_unit="ms")
async def hand_over_hides_old_flags(dut):
    """The new owner has sent and received nothing, so UNDERRUN must read false on every clock."""
    bus = await start(dut)
    await bus.line(*SETTINGS, owner=0)
    await bus.load(image_from("LPUT 0xa5\ndone: JMP done"), 0)
    # Reads the flag on 46 of every 47 clocks.
    await bus.load(image_from("again:" + "JIF UNDERRUN seen\n" * 46 + "JMP again\nseen: PIN 4 4 4", 7), 1)
    assert await bus.send(Op.STATUS, 0, 2) & (1 << 19), "no underrun to leak"
    for _ in range(4):
        await bus.send(Op.LINE, 0, (10 << 16) | 3)
        assert not int(dut.uio_oe.value) & 0x40, "channel 1 saw channel 0's underrun"
        await bus.send(Op.LINE, 0, (10 << 16) | 1)
        # Make a fresh underrun: restart channel 0's program.
        await bus.send(Op.CONTROL, 0, 0)
        await bus.send(Op.CONTROL, 0, 1)
        await bus.load(image_from("LPUT 0xa5\ndone: JMP done"), 0)


@cocotb.test(timeout_time=20, timeout_unit="ms")
async def push_ends_a_lost_group(dut):
    """PUSH confirms the group, so a byte lost before it must not spoil a later group."""
    bus = await start(dut, (0,))
    await bus.line(0, 32, 0, 0, 0, 0, 0, 0x9600, owner=0)
    dut.uio_in.value = 2
    await bus.load(image_from("""
        MOVI 0x55
        SETLOOP 16
fill:   PUSH
        LOOP fill
        PUSHT                   ; no space
        POP                     ; the host has made room
        PUSH
        LNEXT
data:   LGET
        JIF END check
        PUSHT
        JMP data
check:  JNOT GOOD bad
        KEEPRX
done:   JMP done
bad:    MOVI 0xee
        DROPRX
        PUSH
        JMP done
    """), 0)
    for _ in range(16):
        assert await bus.send(Op.RX, 0) == 0x55
    await bus.send(Op.TX, 0, 0x77)
    assert await bus.send(Op.RX, 0) == 0x77
    await FallingEdge(dut.clk)
    for value in line_symbols(lsb_bits((0x96, 0x42)), 0) + [0, 0, 2]:
        dut.uio_in.value = value
        await Timer(8 * CLOCK_PS, unit="ps")
    got = await bus.send(Op.RX, 0)
    assert got == 0x42, f"a good packet that fitted was rejected: {got:#x}"
