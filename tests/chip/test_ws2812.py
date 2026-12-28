"""WS2812 data at the pin against the windows common to the WS2812 and WS2812B datasheets.

The strip shifts, passes on and latches as the datasheet's cascade figure shows. It
latches after 50 us of low, the shortest of the common parts.
"""
from surprise import SCALE, bridge, boot, cocotb, fails, healthy, load, mutate, program, Timer
from spi_client import CommandRejected

DATA = 4
SETTINGS = dict(exact=True, width=8, lsb_first=False,
                **{2: dict(period=6, first_delay=11), 3: dict(period=10, first_delay=18)}[SCALE])
# Nanoseconds. WS2812 0.35/0.8, 0.7/0.6 us and WS2812B 0.4/0.85, 0.8/0.45 us, all +-150 ns.
HIGH = {0: (250, 500), 1: (650, 850)}
LOW = {0: (700, 950), 1: (450, 600)}
LATCH = 50_000


class Strip:
    def __init__(self, pads, length):
        self.pads, self.length = pads, length
        pads.pull[DATA] = 0
        pads.listeners.append(self.edge)
        self.clear()

    def clear(self):
        self.rose = self.fell = self.bit = None
        self.bits, self.frames, self.bad, self.gaps, self.widths = [], [], [], [], {}

    def width(self, name, value, window):
        low, high = self.widths.get(name, (1e9, 0))
        self.widths[name] = (min(low, value), max(high, value))
        if not window[0] <= value <= window[1]:
            self.bad.append(f"{name} {value:.0f} ns outside {window}")

    def edge(self, time, pin, level):
        if pin != DATA:
            return
        if level:
            if self.fell is not None:
                low = time - self.fell
                if low >= LATCH:
                    self.latch()
                elif low > 2000:
                    self.gaps.append(low)
                else:
                    self.width(f"T{self.bit}L", low, LOW[self.bit])
            self.rose = time
        elif self.rose is not None:
            high = time - self.rose
            self.bit = int(high > 575)
            self.width(f"T{self.bit}H", high, HIGH[self.bit])
            self.bits.append(self.bit)
            self.fell = time

    def latch(self):
        bytes_ = [int("".join(map(str, self.bits[i:i + 8])), 2) for i in range(0, len(self.bits), 8)]
        self.frames.append(bytes_[:3 * self.length])
        self.bits, self.fell = [], None

    def check(self, expected):
        assert not self.bad, self.bad[0]
        if self.bits:
            self.latch()
        assert self.frames == expected, f"strip shows {self.frames}"

    def report(self):
        return ", ".join(f"{k} {a:.0f}..{b:.0f}" for k, (a, b) in sorted(self.widths.items()))


def stream(client, data, begin=15):
    """The queue is filled once and then fed as fast as this link allows."""
    begin = min(begin, len(data))
    client.send(1, [begin] + data)


def drained(client):
    while client.queues(1)["tx_used"]:
        pass


@cocotb.test(timeout_time=60, timeout_unit="ms")
async def twelve_bit_colour(dut):
    """Ten LEDs of 24 bits with no gap at all, twice, then fourteen and thirty."""
    pads, client = await boot(dut)
    strip = Strip(pads, 30)

    @bridge
    def show(packed, tag=0, text=None):
        if tag:
            load(client, 1, text, tag, first=tag == 1, **SETTINGS)
        stream(client, packed)
        drained(client)
        healthy(client, 1)

    def colours(packed):
        return [d * 17 for byte in packed for d in (byte >> 4, byte & 15)]
    first = [0x0F, 0xA5, 0x3C, 0x91, 0x7E, 0x00, 0xFF, 0x12, 0x48, 0xDB, 0xE6, 0x80, 0x01, 0x5A, 0xC7]
    second = first[::-1]
    good = program("ws2812_12bit")
    await show(first, 1, good)
    await Timer(500, unit="us")
    await show(second)
    await Timer(500, unit="us")
    strip.check([colours(first), colours(second)])
    assert not strip.gaps, strip.gaps
    longer = [(37 * i + 11) & 255 for i in range(21)]
    await show(longer)
    await Timer(500, unit="us")
    strip.check([colours(first), colours(second), colours(longer)])
    assert not strip.gaps, strip.gaps
    longest = [(91 * i + 5) & 255 for i in range(45)]
    await show(longest)
    await Timer(500, unit="us")
    strip.check([colours(first), colours(second), colours(longer), colours(longest)])
    assert not strip.gaps, strip.gaps        # commands of four bytes keep up at any length
    cocotb.log.info(f"measured ns: {strip.report()}")
    # A wrong program must be noticed.
    strip.clear()
    await show(first, 2, mutate(good, "SHR 4 ", "NOP "))
    await Timer(500, unit="us")
    fails(strip.check, "strip shows", [colours(first)])


@cocotb.test(timeout_time=60, timeout_unit="ms")
async def full_colour(dut):
    pads, client = await boot(dut)
    strip = Strip(pads, 24)
    good = program("ws2812_24bit")

    @bridge
    def show(data, tag=0, text=None, **settings):
        if tag:
            load(client, 1, text, tag, first=tag == 1, **{**SETTINGS, **settings})
        if tag == 3:                 # this program gives up, so in the end the queue stays full
            try:
                client.send(1, [15] + data[:15])
                drained(client)      # a host that is late, at any link speed
                client.send(1, data[15:], max_tries=20)
            except CommandRejected:
                pass
        else:
            stream(client, data)
            drained(client)
        healthy(client, 1)
    five = [0x00, 0xFF, 0x81, 0x7E, 0x55, 0xAA, 0x01, 0x80, 0xC3, 0x3C, 0x0F, 0xF0, 0x12, 0x34, 0x56]
    await show(five, 1, good)
    await Timer(500, unit="us")
    strip.check([five])
    assert not strip.gaps, strip.gaps
    expected = [five]
    # More than the queue holds: the bits stay right, and pauses stay well under the 50 us
    # after which some strips take the frame as finished.
    for leds in (6, 8, 24):
        data = [(73 * i + leds) & 255 for i in range(3 * leds)]
        strip.gaps = []
        await show(data)
        await Timer(500, unit="us")
        expected.append(data)
        strip.check(expected)
        assert max(strip.gaps, default=0) < 25000 and (leds > 8 or not strip.gaps), strip.gaps
        cocotb.log.info(f"{leds} LEDs: {len(strip.gaps)} pauses, longest {max(strip.gaps, default=0) / 1000:.1f} us")
    cocotb.log.info(f"measured ns: {strip.report()}")
    # A slow bit edge, and a program that gives up instead of waiting for the host.
    strip.clear()
    await show(five, 2, good, first_delay=SETTINGS["first_delay"] * 2)
    await Timer(500, unit="us")
    fails(strip.check, "outside", [five])
    strip.clear()
    await show(data, 3, mutate(good, "dry:    JIF TXDATA byte", "dry:    NOP"))
    await Timer(500, unit="us")
    fails(strip.check, "strip shows", [data])
