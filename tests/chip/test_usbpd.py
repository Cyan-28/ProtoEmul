"""USB Power Delivery sink against a source written from the published PD specification.

The source shares nothing with tools/host/usbpd.py: its own 4b5b table, CRC, coder, receiver and limits.
The wire is digital. Pin 0 is CC as the chip drives it, pin 1 the output of an outside comparator on CC.
The host is the real helper over SPI at 7.5 MHz, so its delay is in every answer.
"""
import os
import random

os.environ.setdefault("USB_CLOCK_HZ", "60000000")
from cocotb.queue import Queue  # noqa: E402
from cocotb.task import resume  # noqa: E402
from cocotb.triggers import First  # noqa: E402

from surprise import Timer, boot, bridge, chip, cocotb, healthy, mutate, now, program  # noqa: E402
import usbpd  # noqa: E402
from proto_asm import make_images  # noqa: E402

TEXT = program("usbpd_sink")
# Limits, ns. BMC: 270 to 330 kbit/s, unit interval 3.03 to 3.70 us.
UI, UI_MIN, UI_MAX = 3333, 3030, 3700
T_TRANSMIT = 195_000            # end of a good message to the start of our GoodCRC, at most
T_GAP = 25_000                  # tInterFrameGap, at least
T_RECEIVE = 1_100_000           # the source gives up waiting for GoodCRC (0.9 to 1.1 ms)
T_HOLD, T_END = 1_000, 23_000   # hold low after the last fall at least; let go after the last bit at most
T_REQUEST = 15_000_000          # tReceiverResponse

# 4b5b as the specification prints it, most significant bit first. It goes out the other way round.
DATA = ["11110", "01001", "10100", "10101", "01010", "01011", "01110", "01111",
        "10010", "10011", "10110", "10111", "11010", "11011", "11100", "11101"]
SYNC1, SYNC2, EOP = "11000"[::-1], "10001"[::-1], "01101"[::-1]
PREAMBLE, SOP = "01" * 32, SYNC1 * 3 + SYNC2

# 5, 9, 15 V at 3 A and 20 V at 2.25 A, and three more for a long message.
PDOS = [100 << 10 | 300, 180 << 10 | 300, 300 << 10 | 300, 400 << 10 | 225]
SEVEN = [PDOS[0], PDOS[1], 240 << 10 | 300, PDOS[2], 360 << 10 | 250, PDOS[3], 100 << 10 | 100]


def crc32(data):
    crc = 0xFFFFFFFF
    for byte in data:
        for n in range(8):
            crc = (crc >> 1) ^ (0xEDB88320 if (crc ^ byte >> n) & 1 else 0)
    return (crc ^ 0xFFFFFFFF).to_bytes(4, "little")


def encode(head, objects=(), damage=False):
    body = head.to_bytes(2, "little") + b"".join(o.to_bytes(4, "little") for o in objects)
    body += crc32(body)
    if damage:
        body = body[:-1] + bytes([body[-1] ^ 4])
    return PREAMBLE + SOP + "".join(DATA[b & 15][::-1] + DATA[b >> 4][::-1] for b in body) + EOP


class Frame:
    """One thing the chip sent: from the moment it drove CC to the moment it let go."""

    def __init__(self, start, first_level):
        self.start, self.first_level, self.edges, self.released = start, first_level, [], None

    def decode(self):
        """Checks every published limit; returns (header, objects) and fills in the measurements."""
        assert self.first_level == 0, "did not start by driving low"
        times = [t for t, _ in self.edges]
        at, i, line = self.start, 0, ""
        self.full, self.half = [], []
        while True:
            if len(line) == 64:                     # said as soon as it is known
                assert line == PREAMBLE, f"bad preamble {line}"
            if len(line) == 84:
                assert line[64:] == SOP, f"bad SOP {line[64:]}"
            done = line[64 + 20:]
            if len(done) >= 5 and len(done) % 5 == 0 and done[-5:] == EOP:
                break
            assert i < len(times), "no closing edge after the last bit"
            first = times[i] - at
            if first > 0.75 * UI:
                self.full.append(first)
                line, at, i = line + "0", times[i], i + 1
            else:
                assert i + 1 < len(times), "no closing edge after the last bit"
                self.half += [first, times[i + 1] - times[i]]
                self.full.append(times[i + 1] - at)
                line, at, i = line + "1", times[i + 1], i + 2
        self.end = at
        assert UI_MIN <= min(self.full) and max(self.full) <= UI_MAX, f"unit interval {min(self.full):.0f} to {max(self.full):.0f} ns"
        assert UI_MIN / 2 <= min(self.half) and max(self.half) <= UI_MAX / 2, f"half bit {min(self.half):.0f} to {max(self.half):.0f} ns"
        rest = self.edges[i:]
        level = self.edges[i - 1][1]
        if level:
            assert len(rest) == 1 and rest[0][1] == 0, f"left the line high: {rest}"
        else:
            assert not rest, f"edges after the message: {rest}"
        fall = (rest[0] if level else self.edges[i - 1])[0]
        assert self.released - fall >= T_HOLD, f"held low only {self.released - fall:.0f} ns"
        assert self.released - self.end <= T_END, f"let go {self.released - self.end:.0f} ns after the end"
        symbols = [line[n:n + 5][::-1] for n in range(84, len(line) - 5, 5)]
        assert all(s in DATA for s in symbols), f"bad symbol in {symbols}"
        nibbles = [DATA.index(s) for s in symbols]
        body = bytes(a | b << 4 for a, b in zip(nibbles[::2], nibbles[1::2]))
        assert len(nibbles) % 2 == 0 and crc32(body[:-4]) == body[-4:], f"bad CRC in {body.hex()}"
        head = int.from_bytes(body[:2], "little")
        assert len(body) == 6 + 4 * (head >> 12 & 7), "length does not match the header"
        return head, [int.from_bytes(body[n:n + 4], "little") for n in range(2, len(body) - 4, 4)]


class Wire:
    """CC and the comparator. idle is what the comparator shows with nobody driving."""

    def __init__(self, dut, pads, idle=1, rate=300_000, jitter=60):
        self.dut, self.pads, self.ui, self.jitter = dut, pads, 1e9 / rate, jitter
        self.frames, self.current, self.last_end, self.gaps = Queue(), None, None, []
        self.random = random.Random(1)
        pads.pull[0] = idle
        pads.listeners.append(self.edge)
        pads.poke.set()
        pads.drive(1, idle)
        cocotb.start_soon(self.watch())

    def edge(self, time, pin, level):
        if pin == 0:
            self.pads.drive(1, level)
            if self.current:
                self.current.edges.append((time, level))

    async def watch(self):
        while True:
            await self.dut.uio_oe.value_change
            driving = int(self.dut.uio_oe.value) & 1
            if driving and not self.current:
                self.current = Frame(now(), int(self.dut.uio_out.value) & 1)
                if self.last_end is not None:
                    self.gaps.append(now() - self.last_end)
            elif not driving and self.current:
                await Timer(2, unit="ns")
                frame, self.current = self.current, None
                frame.released = now()
                frame.edges = [e for e in frame.edges if frame.start + 2 < e[0] < frame.released - 3]
                self.last_end = frame.released
                self.frames.put_nowait(frame)

    async def send(self, line, stop_after=None):
        """Put the bits on CC. Returns when the last bit ended (the closing edge)."""
        level = 0
        at = now()
        edges = []
        for n, bit in enumerate(line):
            if n:
                level ^= 1
                edges.append((at, level))
            if bit == "1":
                level ^= 1
                edges.append((at + self.ui / 2, level))
            at += self.ui
        level ^= 1
        edges.append((at, level))                   # closing edge
        end = at
        if level:
            edges.append((at + self.ui, 0))
        self.pads.drive(0, 0)
        for when, value in edges[:stop_after]:
            when += self.random.uniform(-self.jitter, self.jitter)
            await Timer(round((when - now()) * 1000), unit="ps")
            self.pads.drive(0, value)
        await Timer(3, unit="us")
        self.pads.drive(0, None)
        self.last_end = end
        return end


class Source:
    def __init__(self, wire, revision=2):
        self.wire, self.revision, self.id, self.theirs = wire, revision, 0, None
        self.latency, self.retries, self.bad = [], 0, []

    def header(self, kind, count=0, message_id=None):
        return (kind | 1 << 5 | self.revision << 6 | 1 << 8
                | (self.id if message_id is None else message_id) << 9 | count << 12)

    async def frame(self, within):
        """The chip's next frame, checked, or None if it has not begun to arrive in time."""
        start = now()
        while self.wire.frames.empty() and now() - start < within + (800_000 if self.wire.current else 0):
            await Timer(2, unit="us")
        if self.wire.frames.empty():
            return None
        frame = self.wire.frames.get_nowait()
        head, objects = frame.decode()
        assert not head >> 8 & 1 and not head >> 5 & 1, "a sink is UFP and power sink"
        assert head >> 6 & 3 == self.revision, f"revision {head >> 6 & 3}"
        return frame, head, objects

    async def deliver(self, kind, objects=(), damage=0, tries=None):
        """Send until a GoodCRC comes: once, then nRetryCount more times. damage: how many first copies are bad."""
        line = lambda bad: encode(self.header(kind, len(objects)), objects, bad)
        tries = tries or (3 if self.revision == 2 else 4)
        for attempt in range(tries):
            cocotb.log.info(f"source sends type {kind}/{len(objects)} attempt {attempt}")
            end = await self.wire.send(line(attempt < damage))
            cocotb.log.info(f"sent; chip has sent {self.wire.frames.qsize()} frames")
            got = await self.frame(T_RECEIVE)
            if got:
                frame, head, _ = got
                assert attempt >= damage, "GoodCRC for a damaged message"
                assert head & 31 == 1 and not head >> 12, f"expected GoodCRC, got {head:04x}"
                assert head >> 9 & 7 == self.id, f"GoodCRC for message {head >> 9 & 7}, sent {self.id}"
                self.latency.append(frame.start - end)
                assert frame.start - end <= T_TRANSMIT, f"GoodCRC after {(frame.start - end) / 1000:.0f} us"
                self.id = (self.id + 1) & 7
                return attempt
            self.retries += 1
        raise AssertionError("no GoodCRC after every retry")

    async def collect(self, kind, count=0, within=T_REQUEST, acknowledge=True):
        got = await self.frame(within)
        assert got, f"the sink sent nothing: expected type {kind}"
        frame, head, objects = got
        assert head & 31 == kind and head >> 12 & 7 == count, f"expected type {kind}/{count}, got {head:04x}"
        if acknowledge:
            await Timer(40, unit="us")
            await self.wire.send(encode(self.header(1, 0, head >> 9 & 7)))
        return head, objects

    async def negotiate(self, pdos=PDOS, **how):
        await self.deliver(1, pdos, **how)                      # Source_Capabilities
        head, (request,) = await self.collect(2, 1)             # Request
        position, operating, maximum = request >> 28, (request >> 10 & 1023) * 10, (request & 1023) * 10
        assert 1 <= position <= len(pdos), f"asked for object {position}"
        offered = pdos[position - 1]
        assert (offered >> 10 & 1023) * 50 == 9000, "not the 9 V the sink was set to take"
        assert operating <= maximum <= (offered & 1023) * 10 and operating == 1500, f"current {operating}, {maximum} mA"
        await Timer(300, unit="us")
        await self.deliver(3)                                   # Accept
        await Timer(500, unit="us")
        await self.deliver(6)                                   # PS_RDY
        await Timer(100, unit="us")


class Host:
    """The helper's own loop, in a thread, with the status wire and an added delay before each answer."""

    def __init__(self, dut, client, delay_us=0):
        self.dut, self.client, self.delay, self.stop = dut, client, delay_us, False
        self.sink, self.heard = usbpd.Sink(max_mv=9000, max_ma=1500), []
        self.truncate, self.stalled = 0, False

    def get_byte(self, channel):
        byte = self.client.get_byte(channel)
        self.heard.append(byte)
        return byte

    def put_bytes(self, channel, data):
        if self.delay:
            wait_us(self.delay)
        if self.stalled:
            return
        if self.truncate:                           # the host queues this much and then hangs
            data, self.stalled = data[:self.truncate], True
        self.client.put_bytes(channel, data)

    def serve(self):
        @resume
        async def ready():
            if not int(self.dut.uo_out.value) & 4:
                await First(self.dut.uo_out.value_change, Timer(2, unit="us"))
            return bool(int(self.dut.uo_out.value) & 4)
        usbpd.serve(self, 0, self.sink, ready, lambda: not self.stop)


@resume
async def wait_us(us):
    await Timer(us, unit="us")


def images(text, bank, tag):
    return make_images(text, 64, 0, bank, tag, **usbpd.settings(chip.CLOCK_HZ))


async def start(dut, text=TEXT, idle=1, rate=300_000, delay_us=0, revision=2):
    pads, client = await boot(dut)
    wire = Wire(dut, pads, idle, rate)

    @bridge
    def load():
        client.control(0)
        client.start(images(text, 1, 1))
    await load()
    cocotb.log.info("loaded")
    await Timer(60, unit="us")
    host = Host(dut, client, delay_us)
    task = cocotb.start_soon(bridge(host.serve)())
    return pads, client, wire, Source(wire, revision), host, task


async def finish(host, task, pads):
    host.stop = True
    await task
    assert not pads.fights, f"two drivers at once: {pads.fights[:3]}"

    @bridge
    def check():
        healthy(host.client, 0)
    await check()


def report(dut, wire, source, frames):
    full = [t for f in frames for t in f.full]
    dut._log.info(f"GoodCRC after {min(source.latency) / 1000:.1f} to {max(source.latency) / 1000:.1f} us; "
                  f"retries {source.retries}; unit interval {min(full):.0f} to {max(full):.0f} ns, mean {sum(full) / len(full):.0f}; "
                  f"half bit {min(t for f in frames for t in f.half):.0f} to {max(t for f in frames for t in f.half):.0f} ns; "
                  f"hold {min(f.released - f.edges[-1][0] for f in frames) / 1000:.1f} us, "
                  f"let go at most {max(f.released - f.end for f in frames) / 1000:.1f} us after the end; "
                  f"gap before the chip at least {min(wire.gaps) / 1000:.1f} us")


def record(source):
    frames, decode = [], Frame.decode

    def keep(frame):
        result = decode(frame)
        frames.append(frame)
        return result
    Frame.decode = keep
    return frames


async def agreement(dut, expect_ready=True, pdos=PDOS, damage=0, **how):
    pads, client, wire, source, host, task = await start(dut, **how)
    frames = record(source)
    await source.negotiate(pdos, damage=damage)
    await finish(host, task, pads)
    assert host.sink.ready == expect_ready and host.sink.offers[1] == (2, 9000, 3000), host.sink.offers
    assert min(wire.gaps) >= T_GAP, f"gap only {min(wire.gaps) / 1000:.1f} us"
    report(dut, wire, source, frames)
    return source, host


@cocotb.test()
async def agrees_a_contract(dut):
    """Source_Capabilities with seven objects, Request, Accept, PS_RDY, at the nominal rate."""
    source, _ = await agreement(dut, pdos=SEVEN)
    assert not source.retries, "a message had to be repeated"


@cocotb.test()
@cocotb.parametrize(rate=[270_000, 330_000])
async def the_slowest_and_fastest_source(dut, rate):
    """The limits of the bit rate, one with CC resting low and a PD 2.0 source."""
    source, _ = await agreement(dut, rate=rate, idle=int(rate > 300_000), revision=2 if rate > 300_000 else 1)
    assert not source.retries


@cocotb.test()
async def a_damaged_message_is_not_acknowledged(dut):
    source, _ = await agreement(dut, damage=1)
    assert source.retries == 1


@cocotb.test()
async def a_slower_host_is_still_in_time(dut):
    """The host takes another 100 us before each thing it sends."""
    source, _ = await agreement(dut, delay_us=100)
    assert not source.retries


@cocotb.test()
async def a_host_too_slow_is_noticed(dut):
    pads, client, wire, source, host, task = await start(dut, delay_us=200)
    try:
        await source.deliver(1, PDOS)
    except AssertionError as problem:
        assert "GoodCRC after" in str(problem), problem
        dut._log.info(f"noticed as intended: {problem}")
    else:
        raise AssertionError("a 200 us slower host went unnoticed")
    host.stop = True
    await task


@cocotb.test()
async def half_messages_and_a_stalled_host(dut):
    """Nothing for a while; a source cut off in the preamble and in the data; a host that queues only part of
    an answer. The chip stays quiet or lets go, and the next exchange works."""
    pads, client, wire, source, host, task = await start(dut)
    await Timer(1, unit="ms")
    assert wire.frames.empty() and wire.current is None, "drove CC with nothing to say"
    for edges in (40, 180):
        await wire.send(encode(source.header(1, 4), PDOS), stop_after=edges)
        await Timer(200, unit="us")
    assert wire.frames.empty(), "answered half a message"
    host.truncate = 4                               # the first command of the GoodCRC, and then nothing
    await wire.send(encode(source.header(1, 4), PDOS))
    await Timer(600, unit="us")
    frame = wire.frames.get_nowait()
    levels = [level for _, level in frame.edges]
    dut._log.info(f"stalled host: let go after {(frame.released - frame.start) / 1000:.0f} us, {len(levels)} edges")
    assert frame.released - frame.start < 280_000 and len(levels) < 130, "did not let go after the preamble"
    assert wire.current is None and wire.frames.empty(), "started again with half a message queued"

    @bridge
    def clear():
        client.clear_tx(0)
    await clear()
    host.sink.reset()
    host.truncate, host.stalled = 0, False
    source.id = 3                                   # a new message, not a repeat
    await source.negotiate()
    await finish(host, task, pads)
    assert host.sink.ready


@cocotb.test()
async def the_program_is_replaced_while_a_message_arrives(dut):
    """The swap is asked for in the middle of a Source_Capabilities. The old program receives all of it
    first; the new one then negotiates."""
    pads, client, wire, source, host, task = await start(dut)
    host.stop = True
    await task
    second_half = images(TEXT, 0, 2)                # filled in below with the banks then free

    @bridge
    def prepare():
        bank = int(not client.status(0)["bank"])
        first, second = images(TEXT, bank, 2)
        client.upload(first)
        return first, second
    first, second_half = await prepare()
    message = cocotb.start_soon(wire.send(encode(source.header(1, 4), PDOS)))
    await Timer(300, unit="us")

    @bridge
    def swap():
        asked = now()
        client.commit(0, 65535, enable=True)
        client.wait_active(0, first["bank"], 2, max_polls=1000)
        return asked, now()
    asked, taken = await swap()
    end = await message
    assert asked < end < taken, f"asked {asked:.0f}, message ended {end:.0f}, swapped {taken:.0f}"
    dut._log.info(f"asked {(end - asked) / 1000:.0f} us before the message ended, taken {(taken - end) / 1000:.0f} us after")

    @bridge
    def reload():
        client.upload(second_half)
        data = []
        while client.queues(0)["rx_count"]:
            data.append(client.get_byte(0))
        return data
    heard = usbpd.Decoder().feed(await reload())
    assert len(heard) == 1 and heard[0].good and heard[0].objects == PDOS, f"the message was lost: {heard}"
    assert wire.frames.empty()
    host = Host(dut, client)
    task = cocotb.start_soon(bridge(host.serve)())
    source.id = 1
    await source.negotiate()
    assert not source.retries and host.sink.ready
    await finish(host, task, pads)


# Planted faults: (old, new, what the source must say)
FAULTS = {
    "no_closing_edge": ("        LOOP hb\nend_h:  PIN 1, 0, 1", "        LOOP hb\nend_h:  PIN 1, 1, 1", "line high"),
    "short_preamble": ("SETLOOP 8", "SETLOOP 6", "preamble"),
    "short_half_bit": ("        RXFER 2\n        SKNE 0x80               ; only", "        RXFER 1\n        SKNE 0x80               ; only", "unit interval"),
    "no_hold": ("        RXFER 2                 ; hold low 1.6 us\n        WAIT\n", "", "held low"),
    "sample_early": ("bit:    RXFER 3", "bit:    RXFER 1", "no GoodCRC"),
    "line_left_high": ("        WAIT\n        JMP end_h\n", "        WAIT\n        JMP abort\n", "line high"),
}


@cocotb.test()
@cocotb.parametrize(fault=list(FAULTS))
async def mistakes_are_noticed(dut, fault):
    old, new, reason = FAULTS[fault]
    pads, client, wire, source, host, task = await start(dut, mutate(TEXT, old, new))
    try:
        # Two messages: their GoodCRCs end at different levels.
        await source.deliver(1, PDOS)
        await source.collect(2, 1)
        await Timer(300, unit="us")
        await source.deliver(3)
    except AssertionError as problem:
        assert reason in str(problem), f"failed for another reason: {problem}"
        dut._log.info(f"noticed as intended: {str(problem).splitlines()[0][:90]}")
    else:
        raise AssertionError(f"not noticed: {fault}")
    host.stop = True
    await task
