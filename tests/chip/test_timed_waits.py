"""JPIN, WAITPINT, STOP and POPS at the chip's pins, on both channels."""
from surprise import CLOCK_NS, Timer, boot, bridge, cocotb, get, get_sim_time, healthy, load, put

PERIOD = 40     # 2 us


@cocotb.test(timeout_time=20, timeout_unit="ms")
@cocotb.parametrize(channel=[0, 1])
async def timed_wait(dut, channel):
    """Reports 1 if pin 1 fell in time and 0 if not, and how long it waited."""
    pads, client = await boot(dut)
    text = """
            PIN 15, 0, 0
    next:   SAFE
            POP
            PIN 1, 1, 1
            RXFER 10                ; 20 us
            WAITPINT 1, 0
            PIN 1, 0, 1
            STOP
            JPIN 1, 0, yes
            MOVI 0
            PUSH
            JMP next
    yes:    MOVI 1
            PUSH
            JMP next
    """
    out, inp = 4 * channel, 4 * channel + 1
    pads.pull[out] = 0
    pads.drive(out, None)
    await bridge(load)(client, channel, text, 1, PERIOD, first=True)

    async def ask(fall_after):
        pads.log.clear()
        asked = cocotb.start_soon(bridge(put)(client, channel, [0]))
        while not any(level for _, level in pads.edges(out)):
            await Timer(100, unit="ns")
        if fall_after is not None:
            await Timer(fall_after, unit="us")
            pads.drive(inp, 0)
        await asked
        answer = await bridge(get)(client, channel, 1)
        pads.drive(inp, 1)
        up = next(t for t, level in pads.edges(out) if level)
        down = next(t for t, level in pads.edges(out) if not level and t > up)
        return answer[0], (down - up) / 1000
    for fall_after, answer, low, high in ((None, 0, 19.9, 20.6), (5, 1, 5, 5.6), (15, 1, 15, 15.6), (None, 0, 19.9, 20.6)):
        got, waited = await ask(fall_after)
        assert got == answer and low <= waited <= high, (fall_after, got, waited)
    await bridge(healthy)(client, channel)


@cocotb.test(timeout_time=20, timeout_unit="ms")
async def stop_and_shift(dut):
    pads, client = await boot(dut)
    # Four bytes become one 32-bit word. The transfer of it is stopped after pin 1 rises,
    # and a new one starts at once.
    text = """
            PIN 3, 0, 1
            SAFE
            POPS
            POPS
            POPS
            POPS
            XFER 32
            WAITPIN 1, 1
            STOP
            MOVI 5
            XFER 3
            WAIT
    done:   JMP done
    """

    @bridge
    def start():
        load(client, 0, text, 1, PERIOD, first=True, width=32)
        put(client, 0, [0xAA, 0xAA, 0xAA, 0xAA])
    pads.drive(1, 0)
    await start()
    seen = max(8, len(pads.edges(0)))        # the word may be well under way already
    while len(pads.edges(0)) <= seen:
        await Timer(100, unit="ns")
    await Timer(500, unit="ns")
    pads.drive(1, 1)
    before = len(pads.edges(0))
    await Timer(40, unit="us")
    edges = pads.edges(0)
    # The word alternates, one edge each 2 us, until the stop; then 1, 0, 1.
    gaps = [round((b[0] - a[0]) / 1000, 2) for a, b in zip(edges[:before], edges[1:before])]
    assert set(gaps[1:]) == {2.0}, gaps
    assert 2 <= len(edges) - before <= 3 and edges[-1][1] == 1, edges[before - 1:]

    @bridge
    def word():
        load(client, 1, """
            SAFE
            MOVI 0xfff
            POPS
            POPS
            PUSH
            SHR 8
            PUSH
            SHR 8
            PUSH
    done:   JMP done
        """, 1, PERIOD, first=True)
        put(client, 1, [0x12, 0x34])
        return get(client, 1, 3)
    got = await word()
    assert got == [0x34, 0x12, 0xFF], got


@cocotb.test(timeout_time=20, timeout_unit="ms")
@cocotb.parametrize(channel=[0, 1])
async def a_new_program_counts_from_zero(dut, channel):
    """Swap out a program in the middle of a QUALIFY for one that starts with QUALIFY."""
    pads, client = await boot(dut)
    out, inp, period, wait = 4 * channel, 4 * channel + 1, 100, 20
    pads.pull[out] = 0
    pads.drive(out, None)
    pads.drive(inp, 1)
    old = """
            PIN 1, 0, 1
            SAFE
            QUALIFY 1, 1, 127       ; never gets there: the swap comes first
            PIN 1, 1, 1
    done:   JMP done
    """
    new = f"""
            QUALIFY 1, 1, {wait}
            PIN 1, 1, 1
    done:   SAFE
            JMP done
    """
    swapped = []

    async def watch():
        await dut.user_project.core.core.bank_o.value_change
        swapped.append(get_sim_time("ns"))
    await bridge(load)(client, channel, old, 1, period * 30, first=True)
    cocotb.start_soon(watch())
    await bridge(load)(client, channel, new, 2, period)
    assert not any(level for _, level in pads.edges(out)), "the new program did not wait"
    await Timer(3 * wait * period * CLOCK_NS, unit="ns")
    rise = next(t for t, level in pads.edges(out) if level)
    waited = (rise - swapped[0]) / (period * CLOCK_NS)
    assert wait <= waited < wait + 1, f"waited {waited:.2f} periods of {wait}"
    await bridge(healthy)(client, channel)
