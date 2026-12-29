"""One channel becomes three different interfaces while the other sends without a pause.

USB_CLOCK_HZ=60000000 python tests/chip/run.py out/demo demo_live_swap
writes docs/live-swap.svg from the pins. The clock must be 40 or 60 MHz.

Channel 0 sends 16 bytes as UART. Channel 1 sends "Hi" as UART, writes to an I2C device, then
lights an LED. Everything drawn is decoded from the pins first, and checked.
"""
from html import escape

from surprise import ROOT, SCALE, Timer, chip, boot, bridge, cocotb, get, healthy, load, now, program
from test_i2c_speed import period

SLOW, TEXT = 1736, b"still going fine"           # settings for 20 MHz, which load() scales
SLOW_BIT, FAST_BIT = (round(p * SCALE) * chip.CLOCK_PS / 1000 for p in (SLOW, 174))     # ns
LED, ADDRESS, VALUE = [0x20, 0x90, 0xF0], 0x50, 0x3C


def uart(edges, start, bit_ns, count):
    """Bytes on an idle-high line and the start time of each."""
    def level(time):
        return next((v for t, v in reversed(edges) if t <= time), 1)
    data, begins, time = [], [], start
    while len(data) < count:
        begin = next(t for t, v in edges if t >= time and not v)
        assert level(begin + bit_ns / 2) == 0 and level(begin + 9.5 * bit_ns) == 1, "bad UART frame"
        data.append(sum(level(begin + (i + 1.5) * bit_ns) << i for i in range(8)))
        begins.append(begin)
        time = begin + 9.5 * bit_ns
    return bytes(data), begins


class Device:
    """Takes I2C bytes on pins 4 and 5, and acknowledges its own address and what follows."""
    def __init__(self, pads):
        self.pads, self.bits, self.data, self.active, self.taken = pads, [], [], False, []
        pads.listeners.append(self.edge)

    def edge(self, _, pin, level):
        sda, scl = self.pads.level[4:6]
        if pin == 4 and scl:
            if level and self.data:
                self.taken.append(self.data)              # STOP
            self.active, self.bits, self.data = not level, [], []
        elif pin == 5 and self.active and level and len(self.bits) < 8:
            self.bits.append(sda)
        elif pin == 5 and self.active and not level and len(self.bits) == 8:
            if self.pads.peer[4] == 0:                    # end of the acknowledge clock
                self.pads.drive(4, None)
                self.bits = []
            else:
                self.data.append(int("".join(map(str, self.bits)), 2))
                self.pads.drive(4, 0)


def trace(log, pin, begin, end, x, y, width, height):
    """SVG path of one pin between two times."""
    level = next((v for t, p, v in reversed(log) if p == pin and t <= begin), 1)
    row = lambda v: y + (0 if v else height)
    out = [f"M{x:.1f} {row(level)}"]
    for t, p, v in log:
        if p == pin and begin < t <= end:
            out.append(f"H{x + width * (t - begin) / (end - begin):.2f}V{row(v)}")
    return "".join(out) + f"H{x + width}"


def picture(log, begin, end, loads, views, sent):
    ink, soft, first, second = "#191919", "#666666", "#257de0", "#f47230"
    left, wide = 150, 780
    at = lambda t: left + wide * (t - begin) / (end - begin)
    svg = ['<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 960 470" font-family="system-ui,sans-serif" font-size="13" role="img">',
           "<title>Pins of both channels while channel 1 changes from UART to I2C to an LED driver</title>",
           '<rect width="960" height="470" fill="#ffffff"/>']

    def text(x, y, words, color=ink, **more):
        extra = "".join(f' {k.replace("_", "-")}="{v}"' for k, v in more.items())
        svg.append(f'<text x="{x:.1f}" y="{y}" fill="{color}"{extra}>{escape(words)}</text>')

    def wire(pin, t0, t1, x, y, width, color, height=24):
        svg.append(f'<path d="{trace(log, pin, t0, t1, x, y, width, height)}" fill="none" stroke="{color}" stroke-width="1.5"/>')
    text(20, 28, "Channel 1 changes protocol twice while channel 0 keeps sending", font_size=17, font_weight=600)
    text(20, 47, f"Channel 0 sends \"{sent}\" and every edge is on time. Pins recorded in simulation at {chip.CLOCK_HZ // 1_000_000} MHz; its start is shown.", soft)
    text(20, 88, "Channel 0", font_weight=600)
    text(20, 105, "UART sender", soft)
    wire(0, begin, end, left, 78, wide, first)
    text(20, 166, "Channel 1", font_weight=600)
    text(20, 183, "pins 0 and 1", soft)
    for load_begin, swap, _ in loads:
        svg.append(f'<rect x="{at(load_begin):.1f}" y="146" width="{at(swap) - at(load_begin):.1f}" height="80" fill="#efefef"/>')
        text((at(load_begin) + at(swap)) / 2, 244, "next program loading", soft, text_anchor="middle")
        svg.append(f'<path d="M{at(swap):.1f} 72V232" stroke="{ink}" stroke-dasharray="3 3"/>')
        text(at(swap), 66, "swap", text_anchor="middle")
    for pin in (4, 5):
        wire(pin, begin, end, left, 154 + 34 * (pin - 4), wide, second)
    text(left, 262, "0")
    text(left + wide, 262, f"{(end - begin) / 1e6:.1f} ms", text_anchor="end")
    for n, (name, words, pins, t0, t1) in enumerate(views):
        x, width = 20 + 312 * n, 290
        svg.append(f'<rect x="{x}" y="284" width="{width}" height="168" fill="none" stroke="#d5d5d5" rx="6"/>')
        text(x + 14, 308, name, font_weight=600)
        text(x + 14, 326, words, soft)
        for k, (pin, label) in enumerate(pins):
            text(x + 14, 362 + 40 * k, label, soft)
            wire(pin, t0, t1, x + 58, 346 + 40 * k, width - 72, second)
        text(x + width - 14, 442, f"{(t1 - t0) / 1000:.0f} \u00b5s", soft, text_anchor="end")
    return "\n".join(svg + ["</svg>", ""])


@cocotb.test(timeout_time=60, timeout_unit="ms")
async def demo(dut):
    pads, client = await boot(dut)
    device, marks, loads, bursts = Device(pads), {}, [], []

    @bridge
    def software():
        load(client, 0, program("uart_tx_8n1_proto"), 1, SLOW, first=True, count=10)
        load(client, 1, program("uart_tx_8n1_proto"), 1, 174, first=True, count=10)
        marks["begin"] = now()
        client.send(0, TEXT)
        marks["uart"] = now()
        client.send(1, b"Hi")
        begin = now()
        load(client, 1, program("i2c_write_proto"), 2, period(400), exact=True, width=8, lsb_first=False, count=1)
        loads.append((begin, now()))
        marks["i2c"] = now()
        client.send(1, [ADDRESS << 1])
        assert get(client, 1, 1)[0] & 1 == 0, "no acknowledge"
        client.send(1, [1, VALUE])
        assert get(client, 1, 1)[0] & 1 == 0, "no acknowledge"
        client.send(1, [0])
        begin = now()
        load(client, 1, program("ws2812_24bit"), 3, exact=True, width=8, lsb_first=False,
             **{2: dict(period=6, first_delay=11), 3: dict(period=10, first_delay=18)}[SCALE])
        loads.append((begin, now()))
        marks["led"] = now()
        client.send(1, [3] + LED)
        while client.queues(0)["tx_used"]:
            pass
        healthy(client, 0)
        healthy(client, 1)
    swaps = []

    async def watch():
        core = dut.user_project.core.core
        while True:
            await core.bank_o.value_change
            swaps.append(now())
    cocotb.start_soon(watch())
    await software()
    await Timer(1, unit="ms")

    # Channel 0: right bytes, and every byte exactly the same time after the last.
    sent, begins = uart(pads.edges(0), marks["begin"], SLOW_BIT, len(TEXT))
    assert sent == TEXT, sent
    gaps = {round(b - a) for a, b in zip(begins, begins[1:])}
    assert len(gaps) == 1, f"channel 0 was disturbed: {gaps}"
    for n, begin in enumerate(begins):       # every edge inside a byte is a whole number of bits from its start
        late = [(t - begin + 50) % SLOW_BIT - 50 for t, _ in pads.edges(0) if begin <= t < begin + 9.5 * SLOW_BIT]
        assert max(map(abs, late)) < 1, f"byte {n} has an edge off by {late} ns"
    assert begins[0] < min(swaps[-2:]) and loads[1][1] < begins[-1], f"channel 0 must be busy at both swaps: {begins[0]} {begins[-1]} {loads}"
    # Channel 1: all three protocols.
    said, starts = uart(pads.edges(4), marks["uart"], FAST_BIT, 2)
    assert said == b"Hi", said
    assert device.taken == [[ADDRESS << 1, VALUE]], device.taken
    pulses = [(t, v) for t, v in pads.edges(4) if t > marks["led"]]
    rises = [i for i, (_, v) in enumerate(pulses[:-1]) if v]
    bits = [int(pulses[i + 1][0] - pulses[i][0] > 550) for i in rises]
    assert [int("".join(map(str, bits[i:i + 8])), 2) for i in range(0, 24, 8)] == LED and len(bits) == 24, bits
    i2c = [t for t, p, _ in pads.log if p in (4, 5) and marks["i2c"] <= t]
    changes = [min((s for s in swaps if a < s <= b)) for a, b in loads]
    views = [("As a UART", 'Sends "Hi" at 115,200 baud', [(4, "TX")], starts[0] - 9000, starts[1] + 96000),
             ("As an I2C controller", f"Address byte of a write to device 0x{ADDRESS:02X}", [(4, "SDA"), (5, "SCL")], i2c[0] - 1500, i2c[0] + 30000),
             ("As an LED driver", "Sets one WS2812 LED to a colour", [(4, "DATA")], pulses[rises[0]][0] - 1500, pulses[-1][0] + 1500)]
    end = marks["begin"] + 1.6 * (changes[-1] - marks["begin"])      # the rest is only channel 0 finishing
    art = picture(pads.log, marks["begin"], end, [(a, s, b) for (a, b), s in zip(loads, changes)], views, TEXT.decode())
    (ROOT / "docs/live-swap.svg").write_text(art, encoding="utf-8", newline="\n")
    cocotb.log.info(f"channel 0 byte spacing {gaps} ns; swaps {[round((s - marks['begin']) / 1e6, 2) for s in changes]} ms")
