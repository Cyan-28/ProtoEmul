"""LIN 2.x: the responder and commander programs against a bus model written from the LIN 2.2A specification.

The model shares nothing with tools/host/lin.py: it has its own PID table, checksum rule, timing and receiver.
"""
import json
import os
import random

os.environ.setdefault("USB_CLOCK_HZ", "60000000")
from cocotb.triggers import Event  # noqa: E402

from surprise import Timer, boot, bridge, chip, cocotb, healthy, mutate, now, program  # noqa: E402
import lin  # noqa: E402
from proto_asm import make_images  # noqa: E402

# Ten times the fastest LIN rate unless LIN_RATE says otherwise. A real frame takes 370,000 clocks, over a minute
# to simulate. Every time is in bits, and a fixed cost in clocks weighs ten times more here than at 20 kbit/s.
RATE = int(os.environ.get("LIN_RATE", "200000"))
BIT = 1e9 / RATE
FAULT = json.loads(os.environ.get("LIN_FAULT", "null"))
WIRE, MARK = 0, 3
# Specification 2.2A, section 2.8.2: the protected identifier of each identifier.
PID = bytes.fromhex("80c14203c4850647084 9ca8b4c0d8ecf501192d3145 5d697d8991a5b9cdd5e1f2061e2a36425a6e7a8e96a2becad2e6f"
                    "f0b13273b4f57637783 9bafb3c7dfebf".replace(" ", ""))


def inverted_sum(data):
    """Section 2.3.1.5: subtract 255 every time the sum reaches 256, then invert."""
    total = 0
    for value in data:
        total += value
        if total >= 256:
            total -= 255
    return 255 - total


class Bus:
    """The wire, the model node on it, and a receiver that notes every break and byte."""

    def __init__(self, pads, pin=WIRE):
        self.pads, self.pin, self.changed = pads, pin, Event()
        pads.rise[pin] = round(BIT / 25)                  # a slow recessive edge, as a pull-up gives
        self.seen, self.bit = [], BIT
        pads.listeners.append(lambda time, which, level: which == pin and self.changed.set())
        cocotb.start_soon(self.receive())

    def level(self):
        return self.pads.level[self.pin]

    async def bits(self, count, bit=None):
        if count:
            await Timer(round(count * (bit or self.bit)), unit="ns")

    async def until(self, level):
        while self.level() != level:
            self.changed.clear()
            await self.changed.wait()

    async def receive(self):
        """Entries are ("break", start, bits), ("byte", start, value) or ("bad", start, value).
        Each bit must be steady over the sample window the specification allows, 7/16 to 10/16."""
        while True:
            await self.until(0)
            start, bit = now(), self.bit
            await self.bits(7 / 16, bit)
            taken, steady = [], True
            for n in range(10):
                if n:
                    await self.bits(13 / 16, bit)
                early = self.level()
                await self.bits(3 / 16, bit)
                steady &= early == self.level()
                taken.append(early)
            value = sum(b << i for i, b in enumerate(taken[1:9]))
            if not any(taken):
                await self.until(1)
                length = (now() - start) / bit
                self.seen.append(("break", start, length))
            else:
                self.seen.append(("byte" if steady and not taken[0] and taken[9] else "bad", start, value))
                if not taken[9]:
                    await self.until(1)

    async def byte(self, value, bit=None, keep=10):
        """One byte field, or its first `keep` bits."""
        for level in [0, *((value >> n) & 1 for n in range(8)), 1][:keep]:
            self.pads.drive(self.pin, None if level else 0)
            await self.bits(1, bit)
        self.pads.drive(self.pin, None)

    async def pull(self, count, bit=None):
        self.pads.drive(self.pin, 0)
        await self.bits(count, bit)
        self.pads.drive(self.pin, None)

    async def header(self, pid, bit=None, sync=0x55, delimiter=1, gap=0):
        await self.pull(13, bit)
        await self.bits(delimiter, bit)
        await self.byte(sync, bit)
        await self.bits(gap, bit)
        await self.byte(pid, bit)

    async def body(self, data, bit=None, space=0, gap=0):
        await self.bits(space, bit)
        for value in data:
            await self.byte(value, bit)
            await self.bits(gap, bit)

    def take(self):
        entries, self.seen = self.seen, []
        return entries


def values(entries):
    assert all(kind == "byte" for kind, *_ in entries), entries
    return [value for _, _, value in entries]


def images(name, tag, bank, mark=False, length=8):
    text = program(name)
    if FAULT and FAULT[0] == name:                # lin_mutations.py plants mistakes, to see the tests fail
        text = mutate(text, *FAULT[1:])
    if name == "lin_responder":
        text = lin.responder_program(text, length)
    if mark:                                      # a pin that tells when this program started
        text = mutate(text, "PIN 15, 0, 0", f"PIN 15, 0, {1 << MARK}")
    return make_images(text, 64, 0, bank, tag, **lin.settings(chip.CLOCK_HZ, RATE))


@bridge
def start(client, name="lin_responder", tag=1, answer=None, receive=None, **options):
    client.control(0, released=False)
    client.control(0)
    lin.set_identifiers(client, 0, answer, receive)
    client.start(images(name, tag, 1, **options))


@bridge
def queue(client, data):
    client.send(0, data)


@bridge
def reply(client):
    """Everything waiting for the host."""
    healthy(client, 0)
    return list(client.get_bytes(0, client.queues(0)["rx_count"]))


def response_ok(entries, expected):
    assert values(entries) == expected, f"answer {entries}, expected {expected}"


def edge_error(pads, start):
    """How far the falling edges of a byte the chip sent are from where they belong, in bits."""
    edges = [(time - start) / BIT for time, level in pads.edges(WIRE) if not level and 0 <= time - start < 9.5 * BIT]
    return max((edge - round(edge) for edge in edges), key=abs)


async def ask(bus, pid, expected, bit=None, **options):
    """A header from the model, then what must follow it on the wire."""
    bus.take()
    await bus.header(pid, bit, **options)
    end = now()
    await bus.bits(10 * len(expected) + 12)
    entries = bus.take()
    assert [entry[0] for entry in entries[:3]] == ["break", "byte", "byte"], entries
    response_ok(entries[3:], expected)
    if expected:
        space = (entries[3][1] - end) / BIT
        assert 0 <= space < 0.4 * 10 * len(expected), f"response space {space:.2f} bits"
        return space, max((edge_error(bus.pads, start) for _, start, _ in entries[3:]), key=abs)


@cocotb.test()
async def model_and_host_rules(dut):
    """The specification's own example, and the host software against the model."""
    assert len(PID) == 64 and inverted_sum([0x4A, 0x55, 0x93, 0xE5]) == 0xE6
    assert [lin.protect(n) for n in range(64)] == list(PID)
    for _ in range(3000):
        data = random.randbytes(random.randint(1, 8))
        pid = random.choice(PID)
        assert lin.checksum(data) == inverted_sum(data)
        assert lin.checksum(data, pid) == inverted_sum(data if pid & 63 in (60, 61) else [*data, pid])


@cocotb.test(timeout_time=200, timeout_unit="ms")
@cocotb.parametrize(lengths=["short", "long"])
async def answers(dut, lengths):
    pads, client = await boot(dut)
    bus, spaces = Bus(pads), []
    mine = PID[0x21]
    await start(client, answer=mine, receive=PID[0x05])
    await bus.bits(45)
    for length in range(1, 5) if lengths == "short" else range(5, 9):
        for classic in (False, True):
            # 0 and 255 have the fewest edges; 1 and 128 test the bit counting.
            data = random.choice([[0] * length, [255] * length]) if classic else random.choices([0, 1, 128, 85, 170, 254, 60], k=length)
            expected = [*data, inverted_sum(data if classic else [*data, mine])]
            await queue(client, lin.answer(mine, data, classic))
            spaces.append(await ask(bus, mine, expected))
            assert await reply(client) == [lin.SENT]
    await ask(bus, mine, [])                       # nothing queued: silence
    assert await reply(client) == []
    assert not pads.fights
    space, error = max(space for space, _ in spaces), max((error for _, error in spaces), key=abs)
    cocotb.log.info(f"response space {space:.2f} bits; worst edge {error:+.4f} bits from its place")
    assert abs(error) < 0.05


@cocotb.test(timeout_time=200, timeout_unit="ms")
async def one_of_each(dut):
    """The shortest useful test, for the real rate: LIN_RATE=20000."""
    pads, client = await boot(dut)
    bus = Bus(pads)
    await start(client, answer=PID[0x21], receive=PID[0x05], length=1)
    await queue(client, lin.answer(PID[0x21], [0x55, 0x01]))
    await bus.bits(20)
    space, error = await ask(bus, PID[0x21], [0x55, 0x01, inverted_sum([0x55, 0x01, PID[0x21]])])
    assert await reply(client) == [lin.SENT]
    await bus.header(PID[0x05])
    await bus.body([0, inverted_sum([PID[0x05]])])
    await bus.bits(1)
    assert await reply(client) == [PID[0x05], 0, inverted_sum([PID[0x05]])]
    cocotb.log.info(f"response space {space:.2f} bits; worst edge {error:+.4f} bits from its place")


@cocotb.test(timeout_time=200, timeout_unit="ms")
@cocotb.parametrize(length=range(1, 9))
async def receives(dut, length):
    pads, client = await boot(dut)
    bus = Bus(pads)
    await start(client, receive=PID[0x05], answer=PID[0x21], length=length)
    await bus.bits(45)
    for classic in (False, True):
        data = random.choices(range(256), k=length)
        check = inverted_sum(data if classic else [*data, PID[0x05]])
        await bus.header(PID[0x05])
        await bus.body([*data, check], space=length * classic, gap=0.3 * classic)
        await bus.bits(2)
        record = await reply(client)
        assert record == [PID[0x05], *data, check], record
        assert lin.good(record[0], record[1:], classic) and not lin.good(record[0], record[1:], not classic)
    # A wrong checksum: the bytes arrive and the host refuses them.
    await bus.header(PID[0x05])
    await bus.body([*data, check ^ 4])
    await bus.bits(2)
    record = await reply(client)
    assert record == [PID[0x05], *data, check ^ 4] and not lin.good(record[0], record[1:], classic)
    assert not any(pads.chip_drives(pin) for pin in range(4)) and not pads.fights


@cocotb.test(timeout_time=200, timeout_unit="ms")
async def ignores(dut):
    """Frames for others, parity errors and a bad sync byte: no answer, no report, and no harm to the next frame."""
    pads, client = await boot(dut)
    bus = Bus(pads)
    mine, theirs = PID[0x21], PID[0x05]
    await start(client, answer=mine, receive=theirs, length=2)
    data = [0x12, 0x34]
    expected = [*data, inverted_sum([*data, mine])]
    await queue(client, lin.answer(mine, data))
    await bus.bits(45)
    for wrong in (mine ^ 0x40, mine ^ 0x80, theirs ^ 0x40, theirs ^ 0xC0):
        await ask(bus, wrong, [])
    await ask(bus, mine, [], sync=0x54)
    # Another node's response that looks like the end of our header, and one of zeros.
    for body in ([0, 0x55, mine], [0x55, mine, 0x55, theirs], [0] * 3):
        await bus.header(PID[0x10])
        await bus.body(body)
    # Straight after it, without a pause, a header for us.
    await ask(bus, mine, expected)
    assert await reply(client) == [lin.SENT]
    # The host can change the identifiers while the program runs.
    await bridge(lin.set_identifiers)(client, 0, PID[0x3D], PID[0x3C])
    await queue(client, lin.answer(PID[0x3D], data))
    await ask(bus, mine, [])
    await ask(bus, PID[0x3D], [*data, inverted_sum(data)])
    assert await reply(client) == [lin.SENT]
    await bus.header(PID[0x3C])
    await bus.body([1, 2, inverted_sum([1, 2])])
    await bus.bits(2)
    assert await reply(client) == [PID[0x3C], 1, 2, inverted_sum([1, 2])]


@cocotb.test(timeout_time=200, timeout_unit="ms")
@cocotb.parametrize(error=[-0.02, 0.02])
async def clock_error(dut, error):
    """Table 6.1 and 6.3: a commander is within 0.5% and a responder within 1.5% of nominal, so 2% apart at most."""
    pads, client = await boot(dut)
    bus, bit = Bus(pads), BIT * (1 + error)
    bus.bit = bit
    await start(client, answer=PID[0x21], receive=PID[0x05])
    await bus.bits(45)
    for data in ([0] * 8, [0x55, 0xFF, 0x80, 0x7F, 1, 0xFE, 0xAA, 0]):
        expected = [*data, inverted_sum([*data, PID[0x21]])]
        await queue(client, lin.answer(PID[0x21], data))
        await ask(bus, PID[0x21], expected)
        assert await reply(client) == [lin.SENT]
        await bus.header(PID[0x05])
        await bus.body([*data, inverted_sum([*data, PID[0x05]])])
        await bus.bits(2)
        assert await reply(client) == [PID[0x05], *data, inverted_sum([*data, PID[0x05]])]


@cocotb.test(timeout_time=200, timeout_unit="ms")
@cocotb.parametrize(sign=[-1, 1])
async def tolerance(dut, sign):
    """How far off the commander can be before the chip mishears it: a measurement, with a floor of 2%."""
    pads, client = await boot(dut)
    bus = Bus(pads)
    await start(client, receive=PID[0x05], length=1)
    await bus.bits(45)
    worked = 0
    for percent in range(2, 9):
        bus.bit = BIT * (1 + sign * percent / 100)
        await bus.header(PID[0x05])
        await bus.body([0x80, inverted_sum([0x80, PID[0x05]])])
        await bus.bits(3)
        if await reply(client) != [PID[0x05], 0x80, inverted_sum([0x80, PID[0x05]])]:
            break
        worked = percent
        await bus.bits(45)
    cocotb.log.info(f"commander {sign * worked:+d}% in bit length still understood")
    assert worked >= 2


@cocotb.test(timeout_time=200, timeout_unit="ms")
@cocotb.parametrize(pause=[0, 70])
async def cut_off(dut, pause):
    """Frames that stop at any point, then a good one: at once, or after a pause longer than the program's patience."""
    pads, client = await boot(dut)
    bus = Bus(pads)
    await start(client, answer=PID[0x21], receive=PID[0x05], length=2)
    good = [0xA5, 0, inverted_sum([0xA5, PID[0x05]])]
    await bus.bits(45)
    seen, stopping = [], []

    @bridge
    def poll():
        """The host reads all the time, as it must: a frame is taken only into an empty queue."""
        while not stopping:
            seen.extend(client.get_bytes(0, client.queues(0)["rx_count"]))
    host = cocotb.start_soon(poll())

    async def after_break():
        await bus.pull(13)
        await bus.bits(1)

    async def after_sync():
        await after_break()
        await bus.byte(0x55)

    async def inside_identifier():
        await after_sync()
        await bus.byte(PID[0x05], keep=4)
        await bus.bits(6)                 # the line is high for the rest, so a byte is read

    async def after_header():
        await bus.header(PID[0x05])

    async def after_data():
        await bus.header(PID[0x05])
        await bus.body(good[:1])

    async def without_checksum():
        await bus.header(PID[0x05])
        await bus.body([0, 0])
    for stop, reports in ((after_break, 0), (after_sync, 0), (inside_identifier, 0),
                          (after_header, 1), (after_data, 1), (without_checksum, 1)):
        await stop()
        await bus.bits(pause)
        await bus.header(PID[0x05])
        await bus.body(good)
        await bus.bits(25)                # time for the host to read it
        record, seen[:] = seen[:], []
        assert record == [lin.FAILED] * reports + [PID[0x05], *good], f"{stop.__name__}: {record}"
    stopping.append(True)
    await host
    await reply(client)


@cocotb.test(timeout_time=200, timeout_unit="ms")
async def host_late(dut):
    """The host does not read: later frames are lost whole, and it is told."""
    pads, client = await boot(dut)
    bus = Bus(pads)
    await start(client, receive=PID[0x05], length=2)
    good = [PID[0x05], 0xA5, 0, inverted_sum([0xA5, PID[0x05]])]
    await bus.bits(45)
    for _ in range(3):
        await bus.header(PID[0x05])
        await bus.body(good[1:])
    await bus.bits(2)
    record = await reply(client)
    assert record == good + [lin.FAILED] * 2, str(record)
    await bus.header(PID[0x05])
    await bus.body(good[1:])
    await bus.bits(2)
    record = await reply(client)
    assert record == good, str(record)


@cocotb.test(timeout_time=200, timeout_unit="ms")
async def collision(dut):
    """Another node holds the bus during our answer: let go, report it, and answer the next header."""
    pads, client = await boot(dut)
    bus = Bus(pads)
    mine, data = PID[0x21], [0xF0, 0xFF]
    await start(client, answer=mine)
    await queue(client, lin.answer(mine, data))
    await bus.bits(45)
    await bus.header(mine)
    await bus.bits(1 + 10 + 3)            # response space, first byte, part of the second
    await bus.pull(3)
    freed = now()
    await bus.bits(3)
    assert not pads.chip_drives(WIRE)
    await bus.bits(20)
    assert not [e for e in pads.edges(WIRE) if e[0] > freed + BIT / 10], "the chip went on after a collision"
    assert await reply(client) == [lin.FAILED]
    await ask(bus, mine, [*data, inverted_sum([*data, mine])])
    assert await reply(client) == [lin.SENT]


def started(pads):
    """When the marked replacement began to run."""
    marks = [time for time, level in pads.edges(MARK) if not level]
    assert len(marks) <= 1, marks
    return marks[0] if marks else None


@cocotb.test(timeout_time=200, timeout_unit="ms")
@cocotb.parametrize(kind=["foreign", "receive", "answer"])
async def swap(dut, kind):
    """A swap asked for in the middle of a frame waits for its end, and does the frame no harm."""
    pads, client = await boot(dut)
    bus = Bus(pads)
    mine, theirs, data = PID[0x21], PID[0x05], [0x42, 0]
    await start(client, answer=mine, receive=theirs, length=2)
    await queue(client, lin.answer(mine, data))
    await bus.bits(45)
    cancelled = []

    @bridge
    def swap_in():
        cancelled.append(lin.replace(client, images("lin_responder", 9, 0, mark=True, length=2)))
    if kind == "foreign":
        # Frames without a pause for longer than the longest deadline: every request must be cancelled.
        task = cocotb.start_soon(swap_in())
        for _ in range(8):
            await bus.header(PID[0x10])
            await bus.body([1, 2, 3, inverted_sum([PID[0x10], 1, 2, 3])])
        end = now()
        assert started(pads) is None, "swapped while frames were running"
    else:
        await bus.header(theirs if kind == "receive" else mine)
        await bus.bits(3)                 # the program is in its second half: the upload has to wait
        task = cocotb.start_soon(swap_in())
        if kind == "receive":
            await bus.body([*data, inverted_sum([*data, theirs])])
        else:
            await bus.bits(28.2)
            assert values(bus.seen[1:]) == [0x55, mine, *data, inverted_sum([*data, mine])], bus.seen
        end = now()
        assert started(pads) is None
    await task
    assert started(pads) > end - BIT / 2
    cocotb.log.info(f"{kind}: new program {(started(pads) - end) / BIT:.1f} bits after the frame, "
                    f"{cancelled[0]} requests cancelled")
    await bus.bits(45)
    record = await reply(client)
    assert record == {"foreign": [], "receive": [theirs, *data, inverted_sum([*data, theirs])],
                      "answer": [lin.SENT]}[kind], record
    # The new program works, and still has what the host had queued.
    if kind == "answer":
        await queue(client, lin.answer(mine, data))
    await ask(bus, mine, [*data, inverted_sum([*data, mine])])
    assert not pads.fights


async def commanded(bus, client, command, pid, response=None, before=None):
    """Queue a command. Check the header as section 2.3 describes it. Return what followed it."""
    bus.take()
    await queue(client, command)
    while len(bus.seen) < 3:
        await bus.bits(0.5)
    (kind, start, length), sync, identifier = bus.seen[:3]
    assert kind == "break" and length >= 13, f"break of {length:.2f} bits"
    delimiter = (sync[1] - start) / BIT - length
    assert delimiter >= 1, f"delimiter of {delimiter:.2f} bits"
    assert values([sync, identifier]) == [0x55, pid], bus.seen
    header = (identifier[1] - start) / BIT + 10
    assert header <= 1.4 * 34, f"header of {header:.1f} bits"
    if response is not None:
        await bus.bits(1.5)               # the note comes at the stop bit
        await bus.body(response)
        await bus.bits(2)
    return start, header


@cocotb.test(timeout_time=200, timeout_unit="ms")
async def commander_sends(dut):
    pads, client = await boot(dut)
    bus = Bus(pads)
    await start(client, "lin_commander")
    for length, classic in ((1, False), (2, True), (5, False), (8, False)):
        pid = PID[random.randrange(60)]
        data = [1, *random.choices([0, 1, 127, 128, 255], k=length - 1)]
        await commanded(bus, client, lin.command_send(pid, data, classic), pid)
        await bus.bits(10 * length + 13)
        response_ok(bus.seen[3:], [*data, inverted_sum(data if classic else [*data, pid])])
        assert await reply(client) == [lin.SENT]
    assert not pads.fights


@cocotb.test(timeout_time=200, timeout_unit="ms")
async def commander_receives(dut):
    pads, client = await boot(dut)
    bus, pid = Bus(pads), PID[0x2A]
    await start(client, "lin_commander")
    for length in (1, 3, 8):
        data = random.choices(range(256), k=length)
        body = [*data, inverted_sum([*data, pid])]
        await commanded(bus, client, lin.command_receive(pid, length), pid, body)
        record = await reply(client)
        assert record == [lin.SENT, *body] and lin.good(pid, record[1:]), record
    # A wrong checksum reaches the host, which refuses it.
    body[-1] ^= 1
    await commanded(bus, client, lin.command_receive(pid, 8), pid, body)
    record = await reply(client)
    assert record == [lin.SENT, *body] and not lin.good(pid, record[1:]), record
    # Nobody answers; an answer cut short; then a good one.
    for part in ([], body[:4]):
        await commanded(bus, client, lin.command_receive(pid, 8), pid, part)
        await bus.bits(110)               # 63 bits of patience, then 40 of quiet
        assert await reply(client) == [lin.FAILED]
    await commanded(bus, client, lin.command_receive(pid, 1), pid, [7, inverted_sum([7, pid])])
    assert await reply(client) == [lin.SENT, 7, inverted_sum([7, pid])]
    assert not pads.fights


@cocotb.test(timeout_time=200, timeout_unit="ms")
async def commander_swap(dut):
    """Collisions, and a swap to the responder asked for in the middle of a frame the commander sends."""
    pads, client = await boot(dut)
    bus, pid, data = Bus(pads), PID[0x2A], [0xFF, 0x0F]
    await start(client, "lin_commander")
    await commanded(bus, client, lin.command_send(pid, data), pid)
    await bus.bits(4)                     # inside the first data byte
    await bus.pull(3)
    await bus.bits(50)
    assert not pads.chip_drives(WIRE) and await reply(client) == [lin.FAILED]

    @bridge
    def prepare():
        new = images("lin_responder", 9, 0, mark=True, length=2)
        client.upload(new[0])
        return new

    @bridge
    def swap_in():
        client.commit(0, 65535, enable=True, keep=True)
        client.wait_active(0, 0, 9, max_polls=1000)
        client.upload(new[1])
    new = await prepare()
    begin, header = await commanded(bus, client, lin.command_send(pid, data), pid)
    task = cocotb.start_soon(swap_in())
    end = begin + (header + 30) * BIT
    await task
    assert started(pads) > end - BIT / 4, f"swapped {(end - started(pads)) / BIT:.1f} bits early"
    response_ok(bus.seen[3:], [*data, inverted_sum([*data, pid])])
    assert await reply(client) == [lin.SENT]
    await bridge(lin.set_identifiers)(client, 0, PID[0x21])
    await queue(client, lin.answer(PID[0x21], data))
    await bus.bits(45)
    await ask(bus, PID[0x21], [*data, inverted_sum([*data, PID[0x21]])])
