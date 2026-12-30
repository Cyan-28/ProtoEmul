"""One chip answers a computer's ping, then is reloaded and joins two Ethernet networks by itself.

python tests/chip/run.py out/network demo_network
draws docs/network-demo.svg from the pins, and writes what crossed computer A's cable to
docs/network-demo.pcap, which Wireshark opens. 60 MHz; takes about two minutes.

First the chip has an address of its own, and tools/host/network.py writes its replies. Then both channels get
ethernet_repeater.asm and the link is turned on. From there the host does nothing, and computer A finds and pings computer B
through the chip. Every frame drawn is decoded from the wires and checked first.
"""
from html import escape
import random
import struct

from cocotb.simtime import get_sim_time

import test_network as net
from test_network import Timer, binascii, bridge, chip, cocotb, frame_bytes, network, record, wire
from test_repeater import PROGRAM as REPEATER, ROOT, line_config

B, B_IP = bytes.fromhex("3c7c3f5504e2"), bytes([192, 168, 1, 20])
INK, SOFT, HOST, CHIP = "#191919", "#666666", "#257de0", "#f47230"
now = lambda: get_sim_time("us")


class Cable:
    """The cable between one Ethernet port of the chip and a computer."""
    levels = [8, 8]

    def __init__(self, dut, port):
        self.dut, self.port, self.bursts, self.times, self.sent = dut, port, [], [], []
        cocotb.start_soon(record(dut, self.bursts, self.times, first=4 * port))

    def drive(self, level):
        self.levels[self.port] = 4 if level else 8
        self.dut.uio_in.value = self.levels[0] | self.levels[1] << 4

    async def send(self, frame):
        """The computer sends."""
        begin = now()
        await wire.transmit(self.dut, frame, ppm=random.choice((-100, 100)), drive=self.drive)
        self.sent.append((begin, now() - 10, frame))      # transmit() ends with 10 us of silence

    def heard(self):
        """What the chip has sent: begin, end, frame. Link pulses are left out."""
        found = []
        for burst, (begin, end) in zip(self.bursts, self.times):
            if len(burst) > 1:
                raw = frame_bytes(burst)
                assert raw[:8] == b"\x55" * 7 + b"\xd5" and binascii.crc32(raw[8:-4]).to_bytes(4, "little") == raw[-4:]
                found.append((begin / 1000, end / 1000, raw[8:-4]))
        return found

    async def next(self, had):
        for _ in range(1000):
            await Timer(10, unit="us")
            if len(self.heard()) > had:
                assert len(self.heard()) == had + 1
                return self.heard()[-1][2]
        raise AssertionError("nothing came")


def name(frame):
    if frame[12:14] == network.ARP:
        return "ARP: who has it?" if frame[21] == 1 else "ARP: I do"
    return "ping" if frame[34] == 8 else "ping reply"


def capture(cable):
    """A pcap file of both directions of one cable."""
    out = struct.pack("<IHHiIII", 0xA1B2C3D4, 2, 4, 0, 0, 65535, 1)
    for begin, _, frame in sorted(cable.sent + cable.heard()):
        out += struct.pack("<IIII", int(begin) // 1_000_000, int(begin) % 1_000_000, len(frame), len(frame)) + frame
    return out


def picture(scenes, zoom):
    svg = ['<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 960 545" font-family="system-ui,sans-serif" font-size="13" role="img">',
           "<title>One chip answers a ping, then joins two Ethernet networks</title>", '<rect width="960" height="545" fill="#ffffff"/>']

    def text(x, y, words, color=INK, **more):
        extra = "".join(f' {k.replace("_", "-")}="{v}"' for k, v in more.items())
        svg.append(f'<text x="{x:.1f}" y="{y}" fill="{color}"{extra}>{escape(words)}</text>')
    text(20, 28, "One chip answers a ping, then joins two networks", font_size=17, font_weight=600)
    text(20, 47, "10BASE-T Ethernet frames, decoded from the chip's pins in simulation at 60 MHz. Bars show when each frame is on the wire.", SOFT)
    left, wide, y = 190, 740, 84
    for title, note, lanes, begin, end in scenes:
        text(20, y, title, font_weight=600)
        text(20, y + 18, note, SOFT)
        y += 34
        at = lambda t: left + wide * (t - begin) / (end - begin)
        for label, color, frames in lanes:
            text(20, y + 26, label)
            svg.append(f'<path d="M{left} {y + 34}H{left + wide}" stroke="#d5d5d5"/>')
            for t0, t1, frame in frames:
                svg.append(f'<rect x="{at(t0):.1f}" y="{y + 18}" width="{max(3, at(t1) - at(t0)):.1f}" height="16" rx="2" fill="{color}"/>')
                text(at(t0), y + 13, name(frame), SOFT, font_size=12)
            y += 38
        text(left, y + 14, "0")
        text(left + wide, y + 14, f"{(end - begin) / 1000:.2f} ms", text_anchor="end")
        y += 46
    burst, shown = zoom
    text(20, y, "The start of the ping to computer B, as the chip sends it", font_weight=600)
    path, x, t, high = f"M{left} ", left, 0, None
    for level, length in burst:
        if t >= shown:
            break
        length = min(length, shown - t)
        path += f"{'' if high is None else 'V'}{y + (14 if level else 38)}H{left + wide * (t + length) / shown:.1f}"
        t, high = t + length, level
    text(20, y + 31, "pin 4", SOFT)
    svg.append(f'<path d="{path}" fill="none" stroke="{CHIP}" stroke-width="1.5"/>')
    text(left + wide, y + 56, f"{shown / 1000:.0f} \u00b5s", text_anchor="end")
    return "\n".join(svg + ["</svg>", ""])


@cocotb.test(timeout_time=60, timeout_unit="ms")
async def demo(dut):
    chip.CLOCK_PS, chip.loopback = wire.CLOCK_PS, wire.no_loopback
    random.seed(1)
    _, client = await chip.boot(dut)
    dut.uio_in.value = 0x88
    a, b = Cable(dut, 0), Cable(dut, 1)
    port, run = network.EthernetPort(client, 0, net.CHIP), [True]

    def well(channels):
        for c in channels:
            status, queues = client.basic_status(c), client.queues(c)
            assert not status["sequencer_fault"] and not status["error"] and not queues["line_underrun"], (status, queues)

    @bridge
    def prepare():
        client.control(0)
        port.setup()
        chip.load(client, 0, wire.quick(network.program(), 8), 1, network.PERIOD)

    @bridge
    def answer():
        network.serve(port, network.Station(net.CHIP, net.CHIP_IP), lambda: run[0])
        well([0])

    @bridge
    def join():
        for c in (0, 1):
            client.control(c)
            client.line_setup(line_config.ethernet_10base_t(60_000_000), c, counted=True, link=True)
            chip.load(client, c, wire.quick(REPEATER), 2 + c, wire.PERIOD)

    # 1. The chip and its host are a computer with an address.
    await prepare()
    software = cocotb.start_soon(answer())
    data = random.randbytes(56)
    await a.send(net.arp_request(net.CHIP_IP))
    assert (await a.next(0))[20:32] == b"\0\2" + net.CHIP + net.CHIP_IP
    await a.send(net.ping(1, data))
    net.read_reply(await a.next(1), 1, data)
    run[0] = False
    await software
    first = len(a.sent), len(a.heard())

    # 2. The same chip as a repeater. Its host only loads the programs. Computer B answers by itself.
    await join()
    net.CHIP, net.CHIP_IP = B, B_IP                 # whom arp_request, ping and read_reply mean
    other = network.Station(B, B_IP)
    for number, question in enumerate((net.arp_request(B_IP), net.ping(2, data, to=B_IP))):
        await a.send(question)
        arrived = await b.next(number)
        assert arrived == question
        await b.send(other.answer(arrived).ljust(60, b"\0"))
        back = await a.next(first[1] + number)
        assert back == b.sent[-1][2]
    net.read_reply(back, 2, data)
    await bridge(well)([0, 1])

    out, heard = a.sent, a.heard()
    scenes = [("1. The chip has an address of its own", "Its host writes the replies.",
               [("Computer A sends", HOST, out[:first[0]]), ("The chip answers", CHIP, heard[:first[1]])]),
              ("2. Reloaded, the same chip joins computers A and B", "Its host does nothing. Each frame is checked, then passed on.",
               [("Computer A sends", HOST, out[first[0]:]), ("The chip, to B", CHIP, b.heard()),
                ("Computer B sends", HOST, b.sent), ("The chip, to A", CHIP, heard[first[1]:])])]
    spans = [(min(f[0] for lane in lanes for f in lane[2]), max(f[1] for lane in lanes for f in lane[2])) for _, _, lanes in scenes]
    ping = [burst for burst in b.bursts if len(burst) > 1][1]
    (ROOT / "docs/network-demo.svg").write_text(picture([s + span for s, span in zip(scenes, spans)], (ping, 8000)),
                                                encoding="utf-8", newline="\n")
    (ROOT / "docs/network-demo.pcap").write_bytes(capture(a))
    for scene, span in zip(scenes, spans):
        for label, _, frames in scene[2]:
            cocotb.log.info(f"{label}: {[(name(f), round(t0 - span[0]), round(t1 - span[0])) for t0, t1, f in frames]}")
