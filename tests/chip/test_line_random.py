"""Random packets, tentative queues and lifecycle events on the shared line engine.

test_random.py leaves these out. This does not predict clock numbers: it checks what
docs/packet-instructions.md promises whatever the timing.

- Every packet on the wire is one the program sent, whole and with its CRC, or cut at a
  byte boundary because a byte came too late, in which case UNDERRUN reads true. The rest
  of a cut packet never appears, and the next packet does.
- A received packet reaches the host whole or not at all, never if it was damaged, and
  always if there was room.
- Bytes taken with POPT come back after REWIND or a swap, in order.
- The other channel's pins keep exact time through all of it.

PE_RANDOM_SEED and PE_RANDOM_ROUNDS choose the runs.
"""
import os
import random

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import FallingEdge, First, Timer
from cocotb.utils import get_sim_time

from test_random import CLOCK_PS, Host, Op, Result, image_from, line_symbols, lsb_bits, reset_chip, stuffed

NS = CLOCK_PS // 1000
POLY = {8: 0x8C, 16: 0xA001, 32: 0xEDB88320}


def clock_now():
    return round(get_sim_time("ns") / NS)


def crc(data, bits):
    value = (1 << bits) - 1
    for bit in lsb_bits(data):
        value = (value >> 1) ^ (POLY[bits] if (value ^ bit) & 1 else 0)
    return (value ^ ((1 << bits) - 1)).to_bytes(bits // 8, "little")


class Line:
    """Random settings, and the wire form of a packet worked out from the documents."""

    def __init__(self, rng, receive=False):
        self.ticks = rng.choice((4, 8, 16) if receive else (1, 2, 4, 8, 16))
        self.code = rng.choice((0, 1) if receive else (0, 1, 2))
        self.stuff = rng.choice((0, 3, 5, 6))
        self.crc_bits = rng.choice((8, 16, 32))
        self.zero, self.drive = rng.randrange(1, 4), rng.randrange(1, 4)
        self.sync = rng.choice((0x80, 0x96, 0x2B))

    def words(self):
        step = min((1 << 24) // self.ticks, (1 << 24) - 1)
        poly = POLY[self.crc_bits]
        return (step & 0xFFFF, step >> 16 | self.code << 8 | self.stuff << 10,
                self.zero | self.drive << 4, poly & 0xFFFF, poly >> 16, *self.residue(),
                self.crc_bits | 0xC0 | self.sync << 8)

    def residue(self):
        """What the register holds after any good packet with its CRC."""
        value = (1 << self.crc_bits) - 1
        for bit in lsb_bits(b"\x5a" + crc(b"\x5a", self.crc_bits)):
            value = (value >> 1) ^ (POLY[self.crc_bits] if (value ^ bit) & 1 else 0)
        return value & 0xFFFF, value >> 16

    def cells(self, data):
        bits = lsb_bits(data)
        return line_symbols(stuffed(bits, self.stuff) if self.stuff else bits, self.code) + [0] * self.zero + [2] * self.drive


class Watch:
    """Bursts on the owner's pair, and the edges of the other channel's timing witness."""

    def __init__(self, dut):
        self.dut, self.bursts, self.edges = dut, [], {0: [], 1: []}
        cocotb.start_soon(self.run())

    def pins(self):
        return int(self.dut.uio_out.value), int(self.dut.uio_oe.value)

    async def run(self):
        before = self.pins()
        burst, since = None, 0
        while True:
            await First(self.dut.uio_out.value_change, self.dut.uio_oe.value_change)
            await Timer(1, unit="ns")
            now, pins = clock_now(), self.pins()
            for ch in (0, 1):
                shift = ch * 4
                old, new = ((p[0] & p[1]) >> shift & 12 for p in (before, pins))
                if old != new:
                    self.edges[ch].append((now, new))
            pair = {}
            for name, (out, oe) in (("old", before), ("new", pins)):
                driven = [ch for ch in (0, 1) if oe >> (4 * ch) & 3]
                assert len(driven) < 2, "both channels drive a packet pair"
                assert not driven or oe >> (4 * driven[0]) & 3 == 3, "half a pair driven"
                pair[name] = (driven[0], out >> (4 * driven[0]) & 3) if driven else None
            if pair["old"] != pair["new"]:
                if burst is not None:
                    burst["runs"].append((pair["old"][1], now - since))
                    if pair["new"] is None or pair["new"][0] != burst["owner"]:
                        burst["end"] = now
                        self.bursts.append(burst)
                        burst = None
                if burst is None and pair["new"] is not None:
                    burst = dict(owner=pair["new"][0], start=now, runs=[])
                since = now
            before = pins


def match(line, burst, packets):
    """Which packet a burst is and how many bytes got out; None if it is not a legal outcome."""
    cells = [level for level, clocks in burst["runs"] for _ in range(clocks)]
    for index, (whole, plain) in enumerate(packets):
        if cells == [c for c in line.cells(whole) for _ in range(line.ticks)]:
            return index, None
        for kept in range(1, len(plain) + 1):
            if cells == [c for c in line.cells(plain[:kept]) for _ in range(line.ticks)]:
                return index, kept
    return None


def check_witness(edges, period, since):
    """The witness toggles for ever; every cycle must be the same number of clocks."""
    assert not any(level & 8 for _, level in edges), "the other channel saw a line flag"
    times = [t for t, level in edges if t > since and level & 4]
    cycles = {b - a for a, b in zip(times, times[1:])}
    assert len(times) > 20 and len(cycles) == 1 and min(cycles) > 6 * period, (
        f"the other channel's timing moved: {len(times)} cycles of {sorted(cycles)}")


WITNESS = """
again:  PIN 4 4 4
        JIF UNDERRUN seen
        JIF END seen
        JIF GOOD seen
        RXFER 3
        PUSHT
        DROPRX
        WAIT
        PIN 4 0 4
        JIF UNDERRUN seen
        JIF END seen
        JIF GOOD seen
        RXFER 3
        PUSHT
        DROPRX
        WAIT
        JMP again
seen:   PIN 8 8 8
"""


def sender(rng, line):
    """Two packets a pass. The host's delay goes between two bytes, or before the end, of the first."""
    first = [rng.randrange(256) for _ in range(rng.randrange(1, 5))]
    second = [rng.randrange(256) for _ in range(rng.randrange(1, 4))]
    gap = rng.randrange(1, len(first) + 1)
    ends = [rng.choice(("LEND", "LENDCRC")) for _ in range(2)]
    text = ["again: POP", "SETLOOPA", "WAITPIN 3 1"]
    for i, byte in enumerate(first):
        if i == gap:
            text.append("hold: LOOP hold")
        text.append(f"LPUT {byte}")
    if gap == len(first):
        text.append("hold: LOOP hold")
    # No program work between the packets, so a leftover byte would have nowhere to hide.
    text += [ends[0], "LNEXT", "MOVI 1", "JNOT UNDERRUN fine", "MOVI 2", "fine: PUSH"]
    middle = ["SAFE"] if rng.random() < 0.75 else []     # a swap may also fall between the packets
    text += middle + [f"LPUT {byte}" for byte in second] + [ends[1], "SAFE", "JMP again"]
    packets = []
    for data, end in ((first, ends[0]), (second, ends[1])):
        data = bytes(data)
        packets.append((data + (crc(data, line.crc_bits) if end == "LENDCRC" else b""), data))
    # Clocks from the start of the wait to the last useful one, give or take a few.
    critical = 8 * gap * line.ticks * (2 if line.code == 2 else 1)
    return "\n".join(text), packets, critical


async def restart(bus, owner, line, text, tag, first=False):
    """Clean start for the owner: reset, settings, program."""
    await bus.send(Op.CONTROL, owner, 0)
    await bus.send(Op.CONTROL, owner, 1)
    if first:
        await bus.line(*line.words(), owner=owner)
    await bus.load(image_from(text, tag), owner)


async def bank_of(bus, ch):
    return (await bus.send(Op.STATUS, ch, 1)) >> 19 & 1


async def sending_round(dut, rng, watch):
    owner = rng.randrange(2)
    peer, bus, line = 1 - owner, Host(dut), Line(rng)
    await reset_chip(dut)
    dut.uio_in.value = 8 << 4 * owner            # pin 3 lets a pass start
    await bus.send(Op.CONTROL, peer, 1)
    text, packets, critical = sender(rng, line)
    await restart(bus, owner, line, text, 1, first=True)
    period = rng.randrange(5, 40)
    await bus.load(image_from(WITNESS, 9, period), peer)
    # Longest pass: four data bytes, a CRC, both packets and end markers.
    settle = 200 + 16 * 18 * line.ticks * 2
    started = clock_now() + 2 * 3 * period + 100
    dut._log.info(f"sending: owner {owner} ticks {line.ticks} code {line.code} stuff {line.stuff} packets "
                  f"{[p.hex() for p, _ in packets]}")

    async def one_pass(delay, flush_seen=False):
        """Send one pass and check both packets against the program and its own report."""
        watch.bursts.clear()
        await bus.send(Op.TX, owner, delay)
        await Timer(settle * NS, unit="ns")
        got = [match(line, b, packets) for b in watch.bursts]
        assert None not in got, f"not a packet of this program: {watch.bursts}"
        assert [g[0] for g in got] == [0, 1] or packets[0] == packets[1], f"delay {delay}: packets {got}"
        result = await bus.send(Op.RX, owner)
        plain = packets[0][0] == packets[0][1]
        cut = got[0][1] is not None
        if not plain:
            assert (result == 2) == cut, f"delay {delay}: UNDERRUN report {result}, wire {got}"
        elif cut:
            assert result == 2, f"delay {delay}: cut packet not reported"
        assert got[1][1] is None, f"delay {delay}: second packet cut {got}"
        return cut

    outcomes = set()
    if critical < 250:
        for delay in rng.sample(range(max(1, critical - 24), min(255, critical + 8)), 10):
            outcomes.add(await one_pass(delay))
    for _ in range(3):
        outcomes.add(await one_pass(rng.randrange(1, 256)))
    # Lifecycle events at any moment of a pass.
    for event in ("swap", "swap", "swap", "hand over", rng.choice(("reset", "timeout", "pause"))):
        length = sum(len(line.cells(whole)) for whole, _ in packets) * line.ticks
        moment = rng.randrange(-20, length + 20)
        await event_in_pass(dut, rng, bus, watch, line, owner, peer, event, moment, packets, text, settle)
        await one_pass(rng.randrange(1, 256))
    check_witness(watch.edges[peer], period, started)
    return outcomes


async def event_in_pass(dut, rng, bus, watch, line, owner, peer, event, moment, packets, text, settle):
    """One event while packets go out, then recovery. Only the event may cut a packet off mid-byte."""
    watch.bursts.clear()
    dut._log.info(f"  {event} at {moment}")
    start_pin = 8 << 4 * owner
    bank = 1 - await bank_of(bus, owner)
    command = 8 + 8 * 8 * 8                      # the first eight bytes hold it, the rest are the reply

    async def act(*frame):
        """A command that takes effect `moment` clocks after the pass starts."""
        dut.uio_in.value = 0
        await bus.send(Op.TX, owner, 1)
        await Timer(1, unit="us")

        async def begin():
            await Timer(max(1, command - moment) * NS, unit="ns")
            dut.uio_in.value = start_pin
        cocotb.start_soon(begin())
        await Timer(max(1, moment - command) * NS, unit="ns")
        await bus.send(*frame)

    def seen():
        got = [match(line, b, packets) for b in watch.bursts]
        assert None not in got, f"{event}: ragged packet {watch.bursts}"
        return got
    if event == "swap":
        # Same bytes, another tag: whichever program sends, the packets must be whole.
        tag = 100 + moment % 50
        await bus.load(image_from(text, tag), owner, bank, activate=False)
        await act(Op.COMMIT, owner, rng.randrange(4) << 16 | 60000)
        await Timer(2 * settle * NS, unit="ns")
        status = await bus.send(Op.STATUS, owner, 1)
        assert status & 0xFFFF == tag and not status >> 21 & 1, f"swap failed: {status:#x}"
        got = seen()
        assert len(got) in ((1, 2) if text.count("SAFE") == 2 else (2,)) and all(
            kept is None or kept == len(packets[i][1]) for i, kept in got), f"swap broke a packet: {got}"
        await drain(bus, owner)
        return
    if event == "reset":
        await act(Op.CONTROL, owner, 0)
    elif event == "timeout":
        # Too little time to reach SAFE: ERROR, unless the program was already there.
        await bus.load(image_from("end: JMP end", 60), owner, bank, activate=False)
        await act(Op.COMMIT, owner, 1)
    elif event == "hand over":
        await act(Op.LINE, 0, 10 << 16 | 1 | peer << 1)
    elif event == "pause":
        await act(Op.CONTROL, owner, 1)
        await Timer(settle * NS, unit="ns")
        await bus.send(Op.CONTROL, owner, 3)
    await Timer(settle * NS, unit="ns")
    dut.uio_in.value = start_pin
    assert int(dut.uio_oe.value) >> (4 * owner) & 3 == 0, f"{event}: the pair is still driven"
    assert all(b["owner"] == owner for b in watch.bursts), f"{event}: packet on the other channel's pins"
    if event == "timeout":
        seen()
        status = await bus.send(Op.STATUS, owner, 1)
        assert status >> 21 & 1 or status & 0xFFFF == 60, f"neither ERROR nor the new program: {status:#x}"
    if event == "pause":
        got = seen()
        assert [g[0] for g in got] == [0, 1] or packets[0] == packets[1], f"pause: {got}"
        await drain(bus, owner)
        return
    if event == "hand over":
        await bus.send(Op.LINE, 0, 10 << 16 | 1 | owner << 1)
    await restart(bus, owner, line, text, 1)


async def drain(bus, ch):
    data = []
    while True:
        result, value = await bus.spi.exchange(Op.RX, ch)
        if result != Result.OK:
            assert result == Result.WOULD_BLOCK, result
            return data
        data.append(value)


RECEIVER = """
again:  SAFE
        LNEXT
data:   LGET
        JIF END check
        PUSHT
        JMP data
check:  JNOT GOOD bad
        KEEPRX
        JMP again
bad:    DROPRX
        JMP again
"""


async def receiving_round(dut, rng, watch):
    """Packets from a peer whose clock is off, some damaged, into a queue the host empties slowly."""
    owner = rng.randrange(2)
    peer, bus, line = 1 - owner, Host(dut), Line(rng, receive=True)
    await reset_chip(dut)
    shift = 4 * owner

    def drive(pair):
        dut.uio_in.value = pair << shift
    drive(2)
    # SAFE inside the packet lets a swap land on bytes the host has not been shown.
    program = RECEIVER.replace("data:   LGET", "data:   SAFE\n        LGET") if rng.random() < 0.6 else RECEIVER
    await bus.send(Op.CONTROL, peer, 1)
    await restart(bus, owner, line, program, 1, first=True)
    period = rng.randrange(5, 40)
    await bus.load(image_from(WITNESS, 9, period), peer)
    started = clock_now() + 6 * period + 100
    rate = 1 + rng.uniform(-0.01, 0.01)
    dut._log.info(f"receiving: owner {owner} ticks {line.ticks} code {line.code} stuff {line.stuff}")
    unread, heard = [], []     # packets the queue took, and bytes the host has read
    tag = 1

    async def transmit(cells):
        for pair in cells:
            drive(pair)
            await Timer(round(line.ticks * rate * CLOCK_PS), unit="ps")

    def account():
        """What was heard must be those packets in order."""
        while unread and len(heard) >= len(unread[0]):
            packet = unread.pop(0)
            assert heard[:len(packet)] == list(packet), f"expected {packet.hex()}, heard {bytes(heard).hex()}"
            del heard[:len(packet)]

    for _ in range(14):
        size = rng.choice((1, 2, 3, 5, 7, 11, 16, 27, 32, 33))
        body = bytes(rng.randrange(256) for _ in range(size))
        # The whole packet, CRC included, goes to the host.
        packet = body + crc(body, line.crc_bits)
        cells = line.cells(bytes([line.sync]) + packet)
        data_cells = len(cells) - line.zero - line.drive
        kind = rng.choice(("good", "good", "good", "flipped", "short", "swap", "clear"))
        if line.crc_bits == 8 and kind in ("flipped", "short"):
            kind = "good"               # eight bits miss one damaged packet in 256
        if kind == "flipped":
            at = rng.randrange(8, data_cells)
            cells[at] ^= 3
        elif kind == "short":
            del cells[rng.randrange(9, data_cells):data_cells]
        room = 32 - (await bus.send(Op.STATUS, owner, 2) & 63)
        if kind == "swap":
            tag += 1
            bank = 1 - await bank_of(bus, owner)
            await bus.load(image_from(program, tag), owner, bank, activate=False)
        task = cocotb.start_soon(transmit(cells))
        if kind == "swap":
            await Timer(rng.randrange(1, len(cells) * line.ticks) * NS, unit="ns")
            await bus.send(Op.COMMIT, owner, 60000)
        elif kind == "clear":
            await Timer(rng.randrange(1, len(cells) * line.ticks) * NS, unit="ns")
            await bus.send(Op.CLEAR_TX, owner)     # the other queue: must make no difference
        await task
        drive(2)
        await Timer(60 * line.ticks * NS, unit="ns")
        count = await bus.send(Op.STATUS, owner, 2) & 63
        came = count - (32 - room)
        dut._log.info(f"  {kind} {size}+{line.crc_bits // 8}: room {room}, came {came}")
        if kind in ("flipped", "short"):
            assert came == 0, f"{kind} packet accepted"
        elif kind == "swap":
            assert came in (0, len(packet)), f"part of a packet: {came} of {len(packet)}"
        else:
            assert came == (len(packet) if len(packet) <= room else 0), (
                f"{came} bytes of a {len(packet)}-byte packet with room for {room}")
        if came:
            unread.append(packet)
        for _ in range(rng.choice((0, 0, 3, 9, 32))):
            result, value = await bus.spi.exchange(Op.RX, owner)
            if result == Result.OK:
                heard.append(value)
        account()
    heard += await drain(bus, owner)
    account()
    assert not heard and not unread, f"left over: heard {bytes(heard).hex()}, expected {unread}"
    status = await bus.send(Op.STATUS, owner, 1)
    assert status & 0xFFFF == tag and not status >> 21 & 1, hex(status)
    check_witness(watch.edges[peer], period, started)


RETRY = """
        PIN 4 0 4
again:  SAFE
        JNOT PACKET again
        POPT
        SETLOOPA
next:   POPT
        LPUTA
        LOOP next
        LENDCRC
        LNEXT
        PIN 4 4 4               ; asks for the verdict
        SAFE                    ; a swap here must put the message back
        WAITPIN 3 1
        SAMPLE 2
        PIN 4 0 4
        JBIT 0 0 lost
        KEEPTX
lost:   REWIND
        WAITPIN 3 0
        JMP again
"""


async def retry_round(dut, rng, watch):
    """Messages the peer may refuse: each repeats whole and in order until it is taken."""
    owner = rng.randrange(2)
    peer, bus, line = 1 - owner, Host(dut), Line(rng)
    line.ticks = max(8, line.ticks)
    await reset_chip(dut)
    dut.uio_in.value = 0
    await bus.send(Op.CONTROL, peer, 1)
    await restart(bus, owner, line, RETRY, 1, first=True)
    period = rng.randrange(5, 40)
    await bus.load(image_from(WITNESS, 9, period), peer)
    started = clock_now() + 6 * period + 100
    shift, tag = 4 * owner, 1
    dut._log.info(f"retry: owner {owner} ticks {line.ticks} code {line.code} stuff {line.stuff}")
    waiting = []
    settle = 300 + 24 * 18 * line.ticks * 2
    for step in range(16):
        # Keep the queue topped up with whole messages.
        used = sum(len(m) + 1 for m in waiting)
        message = bytes(rng.randrange(256) for _ in range(rng.randrange(1, 7)))
        if step < 12 and used + len(message) + 1 <= 32:
            waiting.append(message)
            for byte in bytes([len(message)]) + message:
                await bus.send(Op.TX, owner, byte)
        if not waiting:
            continue
        for _ in range(settle):
            if int(dut.uio_out.value) >> shift & 4:
                break
            await FallingEdge(dut.clk)
        else:
            raise AssertionError(f"message {waiting[0].hex()} never sent")
        got = match(line, watch.bursts[-1], [(waiting[0] + crc(waiting[0], line.crc_bits), waiting[0])])
        assert got == (0, None), f"expected {waiting[0].hex()}, wire {watch.bursts[-1]}"
        used = (await bus.send(Op.STATUS, owner, 2)) >> 8 & 63
        assert used == sum(len(m) + 1 for m in waiting), "an unconfirmed message lost its space"
        event = rng.choice(("take", "take", "refuse", "swap"))
        if event == "swap":                    # with the message still in doubt
            tag += 1
            bank = 1 - await bank_of(bus, owner)
            await bus.load(image_from(RETRY, tag), owner, bank, activate=False)
            await bus.send(Op.COMMIT, owner, 60000)
            await Timer(2, unit="us")
            assert (await bus.send(Op.STATUS, owner, 1)) & 0xFFFF == tag, "not swapped while waiting"
            continue                           # the next program must send the same message
        verdict = 1 if event == "take" else 0
        await FallingEdge(dut.clk)
        before = len(watch.bursts)
        dut.uio_in.value = (8 | 4 * verdict) << shift
        while int(dut.uio_out.value) >> shift & 4:
            await FallingEdge(dut.clk)
        await Timer(4 * NS, unit="ns")
        dut.uio_in.value = 0
        assert len(watch.bursts) == before
        if verdict:
            waiting.pop(0)
    # Every message checked above was the oldest one not yet taken.
    used = (await bus.send(Op.STATUS, owner, 2)) >> 8 & 63
    assert used == sum(len(m) + 1 for m in waiting), "messages left over do not match the queue"
    check_witness(watch.edges[peer], period, started)


async def rounds(dut, scenario):
    cocotb.start_soon(Clock(dut.clk, CLOCK_PS, unit="ps").start())
    await reset_chip(dut)
    watch = Watch(dut)
    seed = int(os.environ.get("PE_RANDOM_SEED", "1"), 0)
    for current in range(seed, seed + int(os.environ.get("PE_RANDOM_ROUNDS", "1"))):
        dut._log.info(f"seed {current}")
        watch.bursts.clear()
        for edges in watch.edges.values():
            edges.clear()
        try:
            await scenario(dut, random.Random(f"{scenario.__name__} {current}"), watch)
        except AssertionError as problem:
            raise AssertionError(f"seed {current}: {problem}") from problem


@cocotb.test(timeout_time=2, timeout_unit="sec")
async def random_sending(dut):
    await rounds(dut, sending_round)


@cocotb.test(timeout_time=2, timeout_unit="sec")
async def random_receiving(dut):
    await rounds(dut, receiving_round)


@cocotb.test(timeout_time=2, timeout_unit="sec")
async def random_retries(dut):
    await rounds(dut, retry_round)
