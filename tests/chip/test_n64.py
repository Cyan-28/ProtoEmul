"""Nintendo 64 controller bus, both ends of programs/n64_console.asm and programs/n64_controller.asm.

The peers are written from published descriptions of the bus, not from the programs:
  n64brew.dev/wiki/Joybus_Protocol      4 us bits, 3 us console stop bit, commands and identify bytes,
                                        replies to accessory commands within 62.5 us
  qwertymodo.com/hardware-projects/n64  1 = 1 us low, 0 = 3 us low, console stop 1 low 2 high,
                                        controller stop 2 low 1 high, replies within 7 us
Neither gives a tolerance. The peers allow the chip +-0.25 us on a low time and on a bit,
and themselves run up to 10% fast or slow.
"""
import os

os.environ.setdefault("USB_CLOCK_HZ", "60000000")
from surprise import (Timer, boot, bridge, chip, cocotb, fails, get, healthy, load, mutate, now,  # noqa: E402
                      program, put, resume, words)
from cocotb.triggers import with_timeout  # noqa: E402
import n64  # noqa: E402
from proto_asm import make_images  # noqa: E402

WIRE, US = 0, 1000
TICK = round(chip.CLOCK_HZ * 58 / 60_000_000)          # 58 clocks at 60 MHz
SETTINGS = dict(period=TICK, exact=True, width=8, lsb_first=False)
IDENTITY = bytes([0x05, 0x00, 0x02])
TOLERANCE = 0.25                                       # us


def near(value, wanted):
    return abs(value - wanted) <= TOLERANCE


async def wait_us(us):
    await Timer(round(us * US), unit="ns")


@resume
async def pause(us):
    await wait_us(us)


class Seen:
    """Lowest and highest of every measured time, in us."""

    def __init__(self):
        self.values = {}

    def note(self, name, us):
        low, high = self.values.get(name, (us, us))
        self.values[name] = (min(low, us), max(high, us))

    def report(self, log):
        for name, (low, high) in self.values.items():
            log.info(f"measured {name}: {low:.3f} to {high:.3f} us")


class Peer:
    def __init__(self, dut, pads):
        self.pads, self.bad, self.seen, self.sending = pads, [], Seen(), False
        pads.listeners.append(self.edge)
        cocotb.start_soon(self.watch(dut))

    async def watch(self, dut):
        while True:
            await dut.uio_oe.value_change
            if self.pads.chip_drives(WIRE):
                if (int(dut.uio_out.value) >> WIRE) & 1:
                    self.bad.append("chip drove the open-drain wire high")
                if self.sending:
                    self.bad.append("chip drove while the peer was sending")

    async def bit(self, low, length):
        self.pads.drive(WIRE, 0)
        await wait_us(low)
        self.pads.drive(WIRE, None)
        await wait_us(length - low)


class Controller(Peer):
    """A controller that answers the chip's console. Change its attributes to make it awkward."""

    def __init__(self, dut, pads):
        super().__init__(dut, pads)
        self.delay, self.length, self.replies = 2.0, 4.0, {0x00: IDENTITY, 0xFF: IDENTITY, 0x01: bytes(4)}
        self.present, self.stop, self.commands, self.lows, self.fell = True, True, [], [], None

    def edge(self, time, pin, level):
        if pin != WIRE or self.sending:
            return
        if not level:
            if self.fell is not None and self.lows:
                period = (time - self.fell) / US
                self.seen.note("console bit", period)
                if not near(period, 4):
                    self.bad.append(f"bit of {period:.2f} us")
            self.fell = time
            return
        if self.fell is None:
            return
        low = (time - self.fell) / US - self.pads.rise[WIRE] / US
        one = low < 2
        self.lows.append(int(one))
        name = "console stop low" if len(self.lows) == 9 else f"console {int(one)} low"
        self.seen.note(name, low)
        if not near(low, 1 if one else 3):
            self.bad.append(f"low time {low:.2f} us")
        if len(self.lows) == 9:
            command = int("".join(map(str, self.lows[:8])), 2)
            if not self.lows[8]:
                self.bad.append("no stop bit")
            self.commands.append(command)
            self.lows, self.fell = [], None
            if self.present:
                cocotb.start_soon(self.reply(command))

    async def reply(self, command):
        self.sending = True
        await wait_us(self.delay)
        one, zero = self.length / 4, self.length * 3 / 4
        for byte in self.replies[command]:
            for n in range(7, -1, -1):
                await self.bit(one if byte >> n & 1 else zero, self.length)
        if self.stop:
            await self.bit(self.length / 2, self.length * 3 / 4)
        self.sending = False

    def check(self, commands):
        assert not self.bad, self.bad[0]
        assert self.commands == commands, f"wrong commands: {self.commands}"


class Console(Peer):
    """A console that asks the chip's controller."""

    def __init__(self, dut, pads):
        super().__init__(dut, pads)
        self.falls, self.rises = [], []

    def edge(self, time, pin, level):
        if pin == WIRE and not self.sending:
            (self.rises if level else self.falls).append(time)

    async def ask(self, data, length=4.0, stop=True, quiet=30.0):
        """Send the bytes and the stop bit, then return the reply's bytes, or None for silence."""
        self.sending = True
        for byte in data:
            for n in range(7, -1, -1):
                await self.bit(length / 4 if byte >> n & 1 else length * 3 / 4, length)
        if stop:
            self.pads.drive(WIRE, 0)
            await wait_us(length / 4)
        self.falls, self.rises = [], []
        self.sending, released = False, now()
        self.pads.drive(WIRE, None)
        await wait_us(quiet)
        while self.falls and (len(self.rises) < len(self.falls) or now() - self.rises[-1] < 8 * US):
            await wait_us(4)
        rises = [t for t in self.rises if not self.falls or t > self.falls[0]]
        if not self.falls:
            return None
        rise = self.pads.rise[WIRE] / US
        lows = [(up - down) / US - rise for down, up in zip(self.falls, rises)]
        delay = (self.falls[0] - released) / US
        self.seen.note("reply delay", delay)
        if not 1 <= delay <= 7:
            self.bad.append(f"reply after {delay:.2f} us")
        for low in lows[:-1]:
            one = low < 2
            self.seen.note(f"controller {int(one)} low", low)
            if not near(low, 1 if one else 3):
                self.bad.append(f"low time {low:.2f} us")
        for early, late in zip(self.falls, self.falls[1:]):
            period = (late - early) / US
            self.seen.note("controller bit", period)
            if not near(period, 4):
                self.bad.append(f"bit of {period:.2f} us")
        self.seen.note("controller stop low", lows[-1])
        if not near(lows[-1], 2):
            self.bad.append(f"stop bit of {lows[-1]:.2f} us")
        if (len(lows) - 1) % 8:
            self.bad.append(f"{len(lows)} pulses")
            return b""
        ones = "".join("1" if low < 2 else "0" for low in lows[:-1])
        return bytes(int(ones[at:at + 8], 2) for at in range(0, len(ones), 8))

    def check(self, got, expected):
        assert not self.bad, self.bad[0]
        assert got == expected, f"wrong reply: {got!r}"


# ---- The chip as the console ----

def exchange(client, code):
    put(client, 0, n64.command(code))
    return n64.reply(code, bytes(get(client, 0, n64.REPLY[code] + 1)))


async def console_bench(dut, text=None, rise=0):
    pads, client = await boot(dut)
    pads.rise[WIRE] = rise
    peer = Controller(dut, pads)
    await bridge(lambda: load(client, 0, text or program("n64_console"), 1, first=True, **SETTINGS))()
    return peer, client


@cocotb.test()
async def console_reads_a_controller(dut):
    """Identify, reset and poll, a controller 10% fast or slow that answers at once or late, a slow wire."""
    peer, client = await console_bench(dut, rise=200)

    @bridge
    def host():
        asked = []
        polls = [bytes([0x80, 0x00, 0x7F, 0x81]), bytes([0xFF, 0x3F, 0x00, 0xFF]), bytes([0x00, 0x01, 0x55, 0xAA])]
        for length, delay, buttons in ((4.0, 2.0, polls[0]), (3.6, 0.5, polls[1]), (4.4, 7.0, polls[2]),
                                       (4.0, 55.0, polls[0])):
            peer.length, peer.delay, peer.replies[0x01] = length, delay, buttons
            for code in (n64.IDENTIFY, n64.POLL, n64.RESET):
                got = exchange(client, code)
                assert got == peer.replies[code], f"{length} us, {delay} us: {code} gave {got}"
                asked.append(code)
        healthy(client, 0)
        return asked

    asked = await host()
    peer.check(asked)
    peer.seen.report(dut._log)
    dut._log.info(f"console program: {words('n64_console')} words")


@cocotb.test()
async def console_survives_a_bad_controller(dut):
    """Absent, too late, too short, too long, no stop bit, wire held low: a status, then normal service."""
    peer, client = await console_bench(dut)
    pads = peer.pads

    @bridge
    def host():
        def bad(name, code, **change):
            saved = {key: getattr(peer, key) for key in change}
            for key, value in change.items():
                setattr(peer, key, value)
            got = exchange(client, code)
            assert got is None, f"{name} was taken as good: {got}"
            for key, value in saved.items():
                setattr(peer, key, value)
            pause(300)
            assert exchange(client, n64.IDENTIFY) == IDENTITY, f"no recovery after {name}"
            assert client.queues(0)["rx_count"] == 0, f"bytes left over after {name}"

        bad("absent", n64.POLL, present=False)
        bad("late", n64.POLL, delay=90.0)
        bad("short", n64.POLL, replies={**peer.replies, 0x01: bytes(3)})
        bad("long", n64.IDENTIFY, replies={**peer.replies, 0x00: bytes([5, 0, 2, 0])})
        bad("no stop bit", n64.POLL, stop=False)
        pads.drive(WIRE, 0)
        assert exchange(client, n64.POLL) is None, "a stuck wire was taken as good"
        pads.drive(WIRE, None)
        peer.lows, peer.fell = [], None
        pause(100)
        peer.bad.clear()                       # the model could not read a command on a stuck wire
        assert exchange(client, n64.POLL) == bytes(4), "no recovery after a stuck wire"
        healthy(client, 0)

    await host()
    assert not peer.bad, peer.bad[0]


@cocotb.test()
async def console_swapped_during_a_poll(dut):
    """A new image is committed while a reply is arriving. The poll completes and the new one takes over."""
    peer, client = await console_bench(dut)
    peer.replies[0x01] = bytes([0x12, 0x34, 0x56, 0x78])

    @bridge
    def host():
        bank = int(not client.status(0)["bank"])
        client.upload(make_images(program("n64_console"), 64, 0, bank, 2, TICK, width=8, lsb_first=False)[0])
        put(client, 0, n64.command(n64.POLL))
        client.commit(0, 60000, enable=True)
        asked_during = peer.sending or len(peer.commands) == 0
        client.wait_active(0, bank, 2, max_polls=400)
        assert asked_during, "the poll was over before the swap was asked for"
        assert n64.reply(n64.POLL, bytes(get(client, 0, 5))) == peer.replies[0x01], "the poll was cut"
        assert exchange(client, n64.IDENTIFY) == IDENTITY
        healthy(client, 0)

    await host()
    peer.check([0x01, 0x00])


CONSOLE_FAULTS = {
    "zero": ("        RXFER 2\n        WAIT\n        PIN 1, 0, 0             ; high",
             "        RXFER 3\n        WAIT\n        PIN 1, 0, 0             ; high", "low time 3.98"),
    "one": ("QUALIFY 0, 0, 1\n        ODBIT 0, 7", "QUALIFY 0, 0, 2\n        ODBIT 0, 7", "low time 2.0"),
    "stop": ("; console stop bit: 1 us low\n        QUALIFY 0, 0, 1",
             "; console stop bit: 1 us low\n        QUALIFY 0, 0, 3", "no stop bit"),
    "sample": ("        RXFER 2                 ; sample", "        RXFER 4                 ; sample", "wrong reply"),
}


@cocotb.test()
@cocotb.parametrize(fault=list(CONSOLE_FAULTS))
async def console_mistakes_are_noticed(dut, fault):
    old, new, reason = CONSOLE_FAULTS[fault]
    peer, client = await console_bench(dut, mutate(program("n64_console"), old, new))
    peer.replies[0x01] = peer.replies[0xFF] = bytes([0x55, 0x55, 0x55, 0x55])

    @bridge
    def host():
        put(client, 0, n64.command(n64.RESET if fault == "one" else n64.POLL))   # 0xff starts with a 1
        pause(350)
        return bytes(client.get_bytes(0, client.queues(0)["rx_count"]))

    data = await host()

    def check():
        assert not peer.bad, peer.bad[0]
        assert data[:4] == peer.replies[0x01] and data[4:] in (b"\x3f", b"\x7f"), f"wrong reply: {data.hex()}"
    fails(check, reason)


# ---- The chip as the controller ----

def start(client, text, tag, first=False):
    if first:
        client.control(0)
    bank = int(not client.status(0)["bank"])
    client.start(make_images(text, 64, 0, bank, tag, TICK, width=8, lsb_first=False))


async def controller_bench(dut, text=None, rise=0):
    pads, client = await boot(dut)
    pads.rise[WIRE] = rise
    peer = Console(dut, pads)
    await bridge(lambda: start(client, text or program("n64_controller"), 1, first=True))()
    await wait_us(20)
    return peer, client


@cocotb.test()
async def controller_answers_a_console(dut):
    """Silent until a state arrives, holds it, takes the newest; 10% fast and slow; strange messages."""
    peer, client = await controller_bench(dut, rise=200)
    ask = resume(peer.ask)

    @bridge
    def host():
        def told():
            count = client.queues(0)["rx_count"]
            return len(client.get_bytes(0, count))

        for code in (n64.IDENTIFY, n64.RESET):
            peer.check(ask([code]), IDENTITY)
        peer.check(ask([n64.POLL]), None)
        first = n64.state("A", "START", "C_LEFT", x=100, y=-100)
        put(client, 0, first)
        for length in (4.0, 3.6, 4.4):
            peer.check(ask([n64.POLL], length=length), first)
            peer.check(ask([n64.IDENTIFY], length=length), IDENTITY)
        assert told() == 3, "one byte to the host for each poll"
        older, newest = n64.state("B", x=1, y=2), n64.state("Z", "R", x=-128, y=127)
        put(client, 0, older)
        put(client, 0, newest)
        peer.check(ask([n64.POLL]), newest)
        peer.check(ask([n64.POLL]), newest)
        for message, extra in (([0x02, 0x80, 0x01], {}), ([0x03, 0xFF, 0x00, 0xAA], {}), ([0x55], {}),
                               ([], {"stop": False})):
            assert ask(message, **extra) is None, f"answered {message}"
            peer.check(ask([n64.POLL]), newest)
        peer.pads.drive(WIRE, 0)
        pause(200)
        peer.pads.drive(WIRE, None)
        pause(200)
        peer.check(ask([n64.POLL]), newest)
        healthy(client, 0)

    await host()
    peer.seen.report(dut._log)
    dut._log.info("controller program: 46 + 30 words")


@cocotb.test()
async def controller_swapped_between_polls_and_during_one(dut):
    """A live swap of the two-half program: the poll in flight completes and the queued state survives."""
    peer, client = await controller_bench(dut)
    ask = resume(peer.ask)
    held = n64.state("A", "B", x=5, y=-5)

    @cocotb.task.resume
    async def begin():
        return cocotb.start_soon(peer.ask([n64.POLL]))

    @resume
    async def finish(task):
        return await with_timeout(task, 1, "ms")

    @bridge
    def host():
        put(client, 0, held)
        peer.check(ask([n64.POLL]), held)
        bank = int(not client.status(0)["bank"])
        halves = make_images(program("n64_controller"), 64, 0, bank, 2, TICK, width=8, lsb_first=False)
        client.upload(halves[0])
        # The old second half has been overwritten, so polls are silent until the new one is loaded.
        peer.check(ask([n64.POLL]), None)
        peer.check(ask([n64.IDENTIFY]), IDENTITY)
        task = begin()
        client.commit(0, 60000, enable=True)
        peer.check(finish(task), None)
        client.wait_active(0, bank, 2, max_polls=400)
        client.upload(halves[1], begin_tries=100)
        peer.check(ask([n64.POLL]), held)

        # Again with the commit landing inside an answered identify.
        bank = int(not bank)
        halves = make_images(program("n64_controller"), 64, 0, bank, 3, TICK, width=8, lsb_first=False)
        client.upload(halves[0])

        @resume
        async def identify():
            return cocotb.start_soon(peer.ask([n64.IDENTIFY]))
        task = identify()
        pause(45)
        client.commit(0, 60000, enable=True)
        assert not task.done(), "the reply was over before the swap was asked for"
        peer.check(finish(task), IDENTITY)
        client.wait_active(0, bank, 3, max_polls=400)
        client.upload(halves[1], begin_tries=100)
        peer.check(ask([n64.POLL]), held)
        healthy(client, 0)

    await host()


CONTROLLER_FAULTS = {
    "stop": ("REWIND                  ; keep the state for the next poll\n        PIN 1, 0, 1\n        QUALIFY 0, 0, 2",
             "REWIND                  ; keep the state for the next poll\n        PIN 1, 0, 1\n        QUALIFY 0, 0, 1",
             "stop bit of 1"),
    "one": ("QUALIFY 0, 0, 1\n        ODBIT 0, 7", "QUALIFY 0, 0, 2\n        ODBIT 0, 7", "low time 2"),
    "forgets": ("        REWIND                  ; keep", "        KEEPTX                  ; keep", "wrong reply: None"),
    "early": ("        RXFER 1                 ; answer", "        RXFER 9                 ; answer", "reply after"),
}


@cocotb.test()
@cocotb.parametrize(fault=list(CONTROLLER_FAULTS))
async def controller_mistakes_are_noticed(dut, fault):
    old, new, reason = CONTROLLER_FAULTS[fault]
    peer, client = await controller_bench(dut, mutate(program("n64_controller"), old, new))
    ask = resume(peer.ask)
    held = n64.state("A", "Z", "RIGHT", x=0x55, y=0x55)

    @bridge
    def host():
        put(client, 0, held)
        ask([n64.POLL])
        return ask([n64.POLL])

    got = await host()
    fails(peer.check, reason, got, held)
