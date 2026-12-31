"""DShot600 sender against a speed controller written from the published timing (brushlesswhoop.com,
"DShot and Bidirectional DShot"): bit 1.67 us, high 1.25 us for a 1 and 0.625 us for a 0, 16 bits MSB first,
11 bits of throttle, one telemetry request bit, 4 bits of XOR checksum. No tolerance is published there;
this peer allows 5%.
"""
import os

os.environ.setdefault("USB_CLOCK_HZ", "60000000")
from surprise import Timer, boot, bridge, cocotb, fails, healthy, load, mutate, now, program, put  # noqa: E402
import dshot  # noqa: E402

WIRE, ARMED = 0, 1
BIT, ONE, ZERO, ROOM = 1667, 1250, 625, 0.05


class Controller:
    """Frames from edges alone: 16 pulses, ended by two bit times of low."""

    def __init__(self, pads):
        self.frames, self.bad, self.highs, self.periods = [], [], {0: [], 1: []}, []
        self.pulses, self.rise, self.last = [], None, 0
        pads.listeners.append(self.edge)
        self.pads = pads

    def edge(self, time, pin, level):
        if pin != WIRE:
            return
        if level:
            if self.pulses:
                period = time - self.rise
                if period > 2 * BIT:
                    self.bad.append(f"frame of {len(self.pulses)} bits")
                    self.pulses = []
                else:
                    self.periods.append(period)
                    if abs(period - BIT) > ROOM * BIT:
                        self.bad.append(f"bit period {period:.0f} ns")
            self.rise = time
            return
        if self.rise is None:
            return
        high = time - self.rise
        bit = int(high > (ONE + ZERO) / 2)
        self.highs[bit].append(high)
        if abs(high - (ONE if bit else ZERO)) > ROOM * (ONE if bit else ZERO):
            self.bad.append(f"high {high:.0f} ns")
        self.pulses.append(bit)
        self.last = time
        if len(self.pulses) == 16:
            word = int("".join(map(str, self.pulses)), 2)
            self.pulses = []
            value = word >> 4
            if (value ^ (value >> 4) ^ (value >> 8)) & 15 != word & 15:
                self.bad.append(f"checksum of {word:04x}")
            self.frames.append((self.rise, value >> 1, value & 1))

    def check(self):
        assert not self.bad, self.bad[0]
        assert not self.pulses or now() - self.last < 2 * BIT, f"frame of {len(self.pulses)} bits"
        gaps = [b[0] - a[0] for a, b in zip(self.frames, self.frames[1:])]
        assert all(gap > 16 * BIT + 2 * BIT for gap in gaps), "no gap between frames"

    def shortest(self):
        """The shortest gap, from the end of one frame's last bit to the start of the next."""
        return min(b[0] - a[0] for a, b in zip(self.frames, self.frames[1:])) - 16 * BIT

    def throttles(self, since=0):
        return [throttle for time, throttle, _ in self.frames if time >= since]

    def runs(self):
        """[(throttle, how many frames in a row)]"""
        out = []
        for throttle in self.throttles():
            if out and out[-1][0] == throttle:
                out[-1][1] += 1
            else:
                out.append([throttle, 1])
        return out


async def start(dut, text=None):
    pads, client = await boot(dut)
    pads.pull[WIRE] = pads.pull[ARMED] = 0       # a controller's input and a lamp pull down
    for pin in (WIRE, ARMED):
        pads.set(pin, 0)
    esc = Controller(pads)

    @bridge
    def host():
        dshot.setup(client, 0)
        load(client, 0, text or program("dshot600"), 1, first=True, exact=True, **dshot.SETTINGS)
    await host()
    return pads, client, esc


async def send(client, *throttles, telemetry=False):
    await bridge(put)(client, 0, [b for t in throttles for b in dshot.message(t, telemetry)])


async def wait(us):
    await Timer(us, unit="us")


@cocotb.test()
async def sends_and_repeats(dut):
    """Starts disarmed, arms on a stop, repeats throttle values with every bit pattern of the ends."""
    pads, client, esc = await start(dut)
    await wait(300)
    esc.check()
    assert set(esc.throttles()) == {0} and not pads.level[ARMED], "not disarmed at start"
    await send(client, 1000)                      # refused while disarmed
    await wait(300)
    assert set(esc.throttles()) == {0} and not pads.level[ARMED], "armed without a stop"
    await send(client, 0)
    await wait(300)
    assert pads.level[ARMED], "did not arm"
    wanted = [48, 2047, 1046, 1365, 682]
    for throttle in wanted:
        await send(client, throttle)
        await wait(400)
    esc.check()
    assert [t for t, _ in esc.runs()] == [0, *wanted], f"wrong values: {esc.runs()}"
    assert min(n for _, n in esc.runs()) >= 3, "not repeated"
    await send(client, 5, telemetry=True)
    await wait(300)
    assert esc.frames[-1][1:] == (5, 1), "telemetry bit lost"
    await bridge(healthy)(client, 0)
    starts = [f[0] for f in esc.frames]
    dut._log.info(f"T0H {min(esc.highs[0]):.0f}-{max(esc.highs[0]):.0f} ns, T1H {min(esc.highs[1]):.0f}-"
                  f"{max(esc.highs[1]):.0f} ns, bit {min(esc.periods):.0f}-{max(esc.periods):.0f} ns, "
                  f"frame to frame {min(b - a for a, b in zip(starts, starts[1:])):.0f}-"
                  f"{max(b - a for a, b in zip(starts, starts[1:])):.0f} ns")


@cocotb.test()
async def newest_value_wins(dut):
    """A host faster than the frames: old values are dropped, not queued up."""
    pads, client, esc = await start(dut)
    await send(client, 0)
    await wait(300)
    await send(client, *range(100, 110))          # ten values in one go
    await wait(500)
    esc.check()
    seen = [t for t, _ in esc.runs()]
    assert seen[-1] == 109 and len(seen) <= 5, f"old values were sent in turn: {seen}"


async def host_stops(dut, text=None):
    pads, client, esc = await start(dut, text)
    await send(client, 0)
    await wait(300)
    await send(client, 700)
    await wait(255 * 115 + 1500)                  # the host says nothing
    esc.check()
    return pads, client, esc


def disarmed_after(esc, pads, most):
    runs = esc.runs()
    assert runs[-1][0] == 0, "motor still driven with the host gone"
    assert [t for t, _ in runs] == [0, 700, 0] and runs[1][1] == most, f"wrong repeats: {runs}"
    assert not pads.level[ARMED], "still says armed"


@cocotb.test()
async def host_gone_stops_the_motor(dut):
    pads, client, esc = await host_stops(dut)
    disarmed_after(esc, pads, 255)
    run = [f[0] for f in esc.frames if f[1] == 700]
    dut._log.info(f"host gone: throttle held for {(run[-1] - run[0]) / 1e6:.2f} ms")
    stopped = now()
    await send(client, 700)                       # the host comes back, still asking for throttle
    await wait(400)
    assert set(esc.throttles(stopped)) == {0}, "a late host restarted the motor"
    await send(client, 0)
    await wait(200)
    await send(client, 800)
    await wait(400)
    assert esc.throttles()[-1] == 800, "could not arm again"
    esc.check()
    await bridge(healthy)(client, 0)


@cocotb.test()
@cocotb.parametrize(late=[10, 30, 50, 70, 90])     # us: a frame and its gap take 101
async def swaps_live(dut, late):
    """A replacement keeps the whole gap whenever it arrives, and the new program starts disarmed."""
    pads, client, esc = await start(dut)
    await wait(late)
    await send(client, 0)
    await wait(300)
    await send(client, 900)
    await wait(500)
    before = len(esc.frames)
    await bridge(load)(client, 0, program("dshot600"), 2, exact=True, **dshot.SETTINGS)
    swapped = now()
    await wait(600)
    esc.check()
    assert esc.shortest() > 70000, f"gap of {esc.shortest():.0f} ns at the swap"
    assert len(esc.frames) > before + 4, "frames stopped"
    assert set(esc.throttles(swapped)) == {0} and not pads.level[ARMED], "new program not disarmed"
    await send(client, 0)
    await wait(200)
    await send(client, 901)
    await wait(400)
    assert esc.throttles()[-1] == 901
    esc.check()
    await bridge(healthy)(client, 0)


@cocotb.test()
@cocotb.parametrize(fault=["short_one", "late_zero", "slow_bit", "bits", "latch"])
async def mistakes_are_noticed(dut, fault):
    old, new, reason = {
        "short_one": ("        RXFER 1                 ;", "        NOP                     ;", "bit period"),
        "late_zero": ("        XFER 1  ", "        NOP\n        NOP\n        NOP\n        NOP\n        XFER 1  ", "high"),
        "slow_bit": ("QUALIFY 0, 0, 1\n", "QUALIFY 0, 0, 2\n", "bit period"),
        "bits": ("JNOT CHECKED, bit", "NOP", "frame of"),
        "latch": ("JPIN 1, 1, take", "JMP take", "armed without")}[fault]
    text = mutate(program("dshot600"), old, new)
    pads, client, esc = await start(dut, text)

    def armed_only_by_stop():
        assert set(esc.throttles()) == {0}, "armed without a stop"

    await send(client, 1000)
    await wait(400)
    fails(armed_only_by_stop if fault == "latch" else esc.check, reason)


@cocotb.test()
async def repeating_for_ever_is_noticed(dut):
    pads, client, esc = await host_stops(dut, mutate(program("dshot600"), "LOOP send", "JMP send"))
    fails(disarmed_after, "still driven", esc, pads, 255)


@cocotb.test()
async def safe_before_the_gap_is_noticed(dut):
    """SAFE used to stand before the gap. A swap then cut the gap to as little as 1.6 us."""
    text = program("dshot600")
    safe = next(line for line in text.splitlines(True) if line.split()[:1] == ["SAFE"])
    text = mutate(text.replace(safe, ""), "        QUALIFY 0, 0, 127       ;", "        SAFE\n        QUALIFY 0, 0, 127       ;")
    pads, client, esc = await start(dut, text)
    await send(client, 0)
    await wait(300)
    for tag in (2, 3, 1):
        await bridge(load)(client, 0, text, tag, exact=True, **dshot.SETTINGS)
        await wait(235)

    def keeps_the_gap():
        assert esc.shortest() > 70000, "gap too short"
    fails(keeps_the_gap, "gap too short")
