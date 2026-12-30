"""I2C target program against a controller written from the I2C specification, UM10204.

The controller keeps the shortest times the specification allows. Its shortest low and shortest
high time follow each other, which is a faster clock than 400 or 100 kHz: real buses are easier.
Its data moves either in the same instant as the clock falls ("early") or as late as the set-up
time allows ("late"). Limits are from UM10204 table 10 (t in ns).
"""
import os
import random

os.environ.setdefault("USB_CLOCK_HZ", "60000000")
from surprise import Timer, bridge, boot, chip, cocotb, healthy, mutate, now, program  # noqa: E402
from cocotb.triggers import Event, First  # noqa: E402

from proto_asm import make_images  # noqa: E402
from spi_client import CommandRejected  # noqa: E402
from spi_host import Result  # noqa: E402

SDA, SCL = 4, 5              # channel 1's pins 0 and 1
ADDRESS, OTHER = 0x42, 0x2A
WRITE, READ, DATA, END = 2, 3, 0xFC, 0
HOLD = 300                   # note 3: a device bridges the clock's falling edge by this much itself
MODES = {
    "standard": dict(low=4700, high=4000, hd_sta=4000, su_sta=4700, su_dat=250, su_sto=4000, buf=4700,
                     valid=3450, rise=1000, count=14),
    "fast": dict(low=1300, high=600, hd_sta=600, su_sta=600, su_dat=100, su_sto=600, buf=1300,
                 valid=900, rise=300, count=5),
}


class Controller:
    """Drives both wires open drain. bit() returns what the wire held for the whole high time."""

    def __init__(self, pads, mode, late=False, slow=False):
        self.pads, self.mode, self.late = pads, mode, late
        pads.rise[SDA] = pads.rise[SCL] = mode["rise"] if slow else 10
        self.fell, self.stopped = 0, -1e9
        self.fresh = self.ours = False   # ours: the chip has acknowledged its address
        self.moved, self.unstable = Event(), []
        pads.listeners.append(lambda *_: self.moved.set())

    def sda(self, level):
        self.pads.drive(SDA, None if level else 0)

    async def until(self, time):
        if time > now():
            await Timer(round(time - now()), unit="ns")

    patience = 5_000_000

    async def clock_high(self):
        """Let go of the clock at the end of its low time, and wait for the wire."""
        await self.until(self.fell + self.mode["low"])
        self.pads.drive(SCL, None)
        limit = Timer(self.patience, unit="ns")
        while not self.pads.level[SCL]:
            self.moved.clear()
            done = await First(self.moved.wait(), limit)
            assert done is not limit, "the clock was held low for ever"
        return now()

    def clock_low(self):
        self.pads.drive(SCL, 0)
        self.fell = now()

    async def start(self):
        await self.until(self.stopped + self.mode["buf"])
        assert self.pads.level[SCL] and self.pads.level[SDA], "START on a busy bus"
        self.fresh = True
        self.sda(0)
        await Timer(self.mode["hd_sta"], unit="ns")
        self.clock_low()

    async def restart(self):
        self.fresh, self.ours = True, False
        self.sda(1)
        rose = await self.clock_high()
        await self.until(rose + self.mode["su_sta"])
        assert self.pads.level[SDA], "SDA held low at a repeated START"
        self.sda(0)
        await Timer(self.mode["hd_sta"], unit="ns")
        self.clock_low()

    async def stop(self):
        self.ours = False
        self.sda(0)
        rose = await self.clock_high()
        await self.until(rose + self.mode["su_sto"])
        self.sda(1)
        await Timer(self.pads.rise[SDA] + 2, unit="ns")
        self.stopped = now()
        assert self.pads.level[SDA], "SDA held low at a STOP"

    async def bit(self, value):
        if self.late:
            await self.until(self.fell + self.mode["low"] - self.mode["su_dat"] - (self.pads.rise[SDA] if value else 0) - 2)
        self.sda(value)
        rose = await self.clock_high()
        seen = self.pads.level[SDA]
        await self.until(rose + self.mode["high"])
        if self.pads.level[SDA] != seen:
            self.unstable.append(now())
        self.clock_low()
        return seen

    async def send(self, byte):
        """True if acknowledged."""
        for i in range(7, -1, -1):
            assert await self.bit(byte >> i & 1) == byte >> i & 1, "a bit of ours was pulled low"
        taken = not await self.bit(1)
        self.fresh, self.ours = False, self.ours or (self.fresh and taken)
        return taken

    async def receive(self, more):
        value = 0
        for _ in range(8):
            value = value << 1 | await self.bit(1)
        if not more:
            self.ours = False
        await self.bit(not more)
        return value

    # Whole messages. end: "stop", or "restart" to leave the bus to the next message.
    async def write(self, address, data, first=True, last=True):
        await (self.start() if first else self.restart())
        taken = [await self.send(address << 1)]
        for byte in data:
            if not taken[-1]:
                break
            taken.append(await self.send(byte))
        if last or not taken[-1]:
            await self.stop()
        return taken

    async def read(self, address, count, first=True, last=True):
        await (self.start() if first else self.restart())
        if not await self.send(address << 1 | 1):
            await self.stop()
            return None
        data = [await self.receive(n + 1 < count) for n in range(count)]
        if last:
            await self.stop()
        return data

    async def foreign(self, address, reading, data, last=True):
        """A message with another target, played by this model as well."""
        await self.start()
        for i in range(7, -1, -1):
            await self.bit((address << 1 | reading) >> i & 1)
        await self.bit(0)
        for n, byte in enumerate(data):
            for i in range(7, -1, -1):
                assert await self.bit(byte >> i & 1) == byte >> i & 1, "another target's bit was changed"
            await self.bit(reading and n + 1 == len(data))
        if last:
            await self.stop()


class Watch:
    """What the chip itself does to the two wires, and when."""

    def __init__(self, dut, pads, bus):
        self.dut, self.pads, self.bus = dut, pads, bus
        self.clear()
        self.fell = self.moved = -1e9
        pads.listeners.append(self.wire)
        cocotb.start_soon(self.run())
        cocotb.start_soon(self.safe())

    def clear(self):
        self.bad, self.holds, self.valids, self.setups, self.stretches = [], [], [], [], []
        self.touched = 0

    def wire(self, time, pin, level):
        if pin == SCL and not level:
            self.fell = time
        elif pin == SCL and self.moved > self.fell:
            self.setups.append(time - self.moved)
        elif pin == SDA and self.ours:
            self.moved = time
            self.valids.append(time - self.fell)

    ours = False

    async def run(self):
        before = int(self.dut.uio_oe.value) >> SDA & 3
        while True:
            await First(self.dut.uio_oe.value_change, self.dut.uio_out.value_change)
            enable, out = int(self.dut.uio_oe.value) >> SDA & 3, int(self.dut.uio_out.value) >> SDA & 3
            time, changed, before = now(), enable ^ before, enable
            await Timer(1, unit="ps")
            if enable & out & int(self.dut.uio_out.value) >> SDA & int(self.dut.uio_oe.value) >> SDA & 3:
                self.bad.append("drove a wire high")
            self.touched += bool(changed)
            if changed & 1:
                self.ours = True
                if self.pads.level[SCL]:
                    self.bad.append(f"moved SDA at {time:.0f} with the clock high")
                else:
                    self.holds.append(time - self.fell)
            if changed & 2 and enable & 2 and self.pads.level[SCL]:
                self.bad.append("pulled the clock low while it was high")
            if changed & 2 and not enable & 2:
                self.stretches.append(time - self.fell)
            if changed & 1:
                # The wire follows at once, or after its rise time.
                cocotb.start_soon(self.settle())

    async def settle(self):
        await Timer(round(self.pads.rise[SDA]) + 5, unit="ns")
        self.ours = False

    async def safe(self):
        """SAFE must not be declared during a message with us."""
        flag = self.dut.user_project.core.core["channels[1]"].channel.control.guard.safe_q
        while True:
            await flag.value_change
            await Timer(1, unit="ps")
            if self.bus.ours and int(flag.value):
                self.bad.append("declared SAFE inside a transaction")

    def check(self, mode, ready=True):
        """ready: the host kept up, so the data-valid limit counts from the clock's fall."""
        assert not self.bad, self.bad[0]
        assert not self.pads.fights, "two drivers fought"
        assert min(self.holds) >= HOLD, f"hold time {min(self.holds):.0f} ns"
        assert min(self.setups) >= mode["su_dat"], f"set-up time {min(self.setups):.0f} ns"
        if ready:
            assert max(self.valids) <= mode["valid"], f"data valid after {max(self.valids):.0f} ns"
        return (f"hold {min(self.holds):.0f}-{max(self.holds):.0f} ns, valid within {max(self.valids):.0f} ns, "
                f"set-up {min(self.setups):.0f} ns, clock let go within {max(self.stretches):.0f} ns")


def at(address, text=None):
    text = text or program("i2c_target")
    return text.replace("0x84", hex(address << 1)).replace("0x85", hex(address << 1 | 1))


def install(client, mode, text=None, tag=1, **how):
    """Reset the channel and start a program of two halves."""
    client.control(1, released=False)
    client.control(1)
    client.start(images(client, mode, text or program("i2c_target"), tag), **how)


def images(client, mode, text, tag):
    return make_images(text, 64, 1, int(not client.status(1)["bank"]), tag, 6, count=mode["count"], width=32)


def events(client):
    waiting = client.queues(1)["rx_count"]
    data = client.get_bytes(1, waiting & ~1)
    return [(data[i + 1], data[i]) for i in range(0, len(data), 2)]


def written(*data, address=ADDRESS):
    return [(WRITE, address << 1)] + [(DATA, b) for b in data]


ASKED, OVER = (READ, ADDRESS << 1 | 1), (END, 0)


async def bench(dut, name, text=None, **style):
    pads, client = await boot(dut)
    mode = MODES[name]
    await bridge(install)(client, mode, text)
    bus = Controller(pads, mode, **style)
    return pads, client, mode, bus, Watch(dut, pads, bus)


@cocotb.test(timeout_time=60, timeout_unit="ms")
@cocotb.parametrize(name=list(MODES), late=[False, True])
async def transfers(dut, name, late):
    """Writes, reads, a register read and refused addresses, late data with slow edges."""
    pads, client, mode, bus, watch = await bench(dut, name, late=late, slow=late)
    host = bridge(events)
    send = bridge(client.send)
    for data in ([0x00, 0xFF, 0xA5], [0x84, 0x85], [0x55], []):
        assert await bus.write(ADDRESS, data) == [True] * (len(data) + 1)
        assert await host(client) == written(*data) + [OVER]
    await send(1, [0x00, 0xFF, 0x5A, 0x81, 0x7E, 0x33])
    assert await bus.read(ADDRESS, 4) == [0x00, 0xFF, 0x5A, 0x81]
    assert await host(client) == [ASKED, OVER]
    assert (await bridge(client.queues)(1))["tx_used"] == 2, "the unsent bytes must stay in the queue"
    # A register read: the repeated START turns the write into a read. Then the other way round.
    assert await bus.write(ADDRESS, [0xC3], last=False) == [True, True]
    assert await bus.read(ADDRESS, 1, first=False, last=False) == [0x7E]
    assert await bus.write(ADDRESS, [0x3C], first=False) == [True, True]
    assert await host(client) == written(0xC3) + [ASKED, OVER] + written(0x3C) + [OVER]
    # Nobody at these addresses: one bit away from ours, the general call, and the last.
    clean = watch.touched
    for address in [ADDRESS ^ 1 << i for i in range(7)] + [0, 0x7F]:
        assert await bus.write(address, [1]) == [False]
        assert await bus.read(address, 1) is None
    assert watch.touched == clean and await host(client) == []
    # A write to us, then without a STOP a message to somebody else: ours is reported as over.
    assert await bus.write(ADDRESS, [9], last=False) == [True, True]
    assert await bus.write(OTHER, [9], first=False) == [False]
    assert await host(client) == written(9) + [OVER]
    assert await bus.read(ADDRESS, 1) == [0x33]
    await Timer(5, unit="us")
    await bridge(healthy)(client, 1)
    assert not bus.unstable, "SDA moved while the clock was high"
    cocotb.log.info(f"RESULT {name}, {'late data, slow edges' if late else 'early data, sharp edges'}: {watch.check(mode)}")


@cocotb.test(timeout_time=60, timeout_unit="ms")
@cocotb.parametrize(name=list(MODES))
async def stretching(dut, name):
    """The clock is held while the send queue is empty or the receive queue full, and nothing is lost."""
    pads, client, mode, bus, watch = await bench(dut, name, slow=True)

    @bridge
    def answer():
        """A host that computes its answer from the register number."""
        seen = []
        while ASKED not in seen:
            seen += events(client)
        client.put_byte(1, seen[1][1] ^ 0xFF)
        while client.queues(1)["tx_used"]:
            pass
        client.put_byte(1, 0x80)
        return seen
    host = cocotb.start_soon(answer())
    assert await bus.write(ADDRESS, [0x1B], last=False) == [True, True]
    assert await bus.read(ADDRESS, 2, first=False) == [0xE4, 0x80]
    assert await host == written(0x1B) + [ASKED]
    assert await bridge(events)(client) == [OVER]
    waits = [s for s in watch.stretches if s > mode["low"] + 1000]
    assert waits, "the clock was never held"
    # Thirty bytes, with nobody reading until long after the queue is full.
    data = [random.randrange(256) for _ in range(30)]
    sending = cocotb.start_soon(bus.write(ADDRESS, data))
    await Timer(30 * 9 * (mode["low"] + mode["high"]) + 100_000, unit="ns")
    assert not sending.done() and not pads.level[SCL] and (await bridge(client.queues)(1))["rx_count"] == 32

    @bridge
    def drain():
        seen = []
        while OVER not in seen:
            seen += events(client)
        return seen
    seen = await drain()
    assert await sending == [True] * 31 and seen == written(*data) + [OVER]
    measured = watch.check(mode, ready=False)
    # A host with nothing to say can free the bus by resetting the channel.
    reading = cocotb.start_soon(bus.read(ADDRESS, 1))
    await Timer(500, unit="us")
    assert not reading.done() and not pads.level[SCL]
    await bridge(client.control)(1, released=False)
    assert await reading == [0xFF] and pads.level[SCL] and pads.level[SDA]
    cocotb.log.info(f"RESULT {name}, stretching: {measured}")


@cocotb.test(timeout_time=60, timeout_unit="ms")
@cocotb.parametrize(name=list(MODES))
async def cut_short(dut, name):
    """STOP and repeated START after every number of bits, and a full transfer after each.

    After the eighth written bit the target holds SDA low, so neither is possible there.
    """
    pads, client, mode, bus, watch = await bench(dut, name)
    host = bridge(events)
    for again in (False, True):
        for bits in range(9):
            for reading in (False, True):
                if bits == 8 and not reading:
                    continue
                if reading:
                    await bridge(client.send)(1, [0xFF])
                await bus.start()
                assert await bus.send(ADDRESS << 1 | reading)
                for i in range(bits):
                    await bus.bit(1 if reading else i & 1)
                if again:
                    assert await bus.write(ADDRESS, [bits], first=False) == [True, True]
                else:
                    await bus.stop()
                    assert await bus.write(ADDRESS, [bits]) == [True, True]
                begun = [ASKED] if reading else written()      # and no part of a byte
                tail = [] if again else [OVER]
                seen = await host(client)
                assert seen == begun + tail + written(bits) + [OVER], (again, bits, reading, seen)
    # Inside the address, and with no address at all.
    for bits in range(8):
        await bus.start()
        for i in range(bits):
            await bus.bit(ADDRESS << 1 >> (7 - i) & 1)
        if bits & 1:
            await bus.stop()
        assert await bus.write(ADDRESS, [bits], first=bool(bits & 1)) == [True, True]
        assert await host(client) == written(bits) + [OVER], bits
    await bridge(healthy)(client, 1)
    assert not bus.unstable
    watch.check(mode)


@cocotb.test(timeout_time=60, timeout_unit="ms")
@cocotb.parametrize(name=list(MODES))
async def swapped_beside_others(dut, name):
    """Replace the program, over and over, while another target's messages fill the bus."""
    pads, client, mode, bus, watch = await bench(dut, name)
    running, count = True, 0

    async def traffic():
        nonlocal count
        while running:
            data = [ADDRESS << 1, 0x55 << 1] + [random.randrange(256) for _ in range(random.randrange(6))]
            await bus.foreign(OTHER, random.randrange(2), data)
            count += 1

    @bridge
    def replace(tag, address):
        first, second = images(client, mode, at(address), tag)
        client.upload(first)
        client.commit(1, 60000, enable=True, keep=True)
        client.wait_active(1, first["bank"], tag, max_polls=1000)
        client.upload(second)
    before = watch.touched
    others = cocotb.start_soon(traffic())
    for tag, address in ((2, 0x55), (3, ADDRESS), (4, 0x55)):
        await replace(tag, address)
    running = False
    await others
    assert watch.touched == before, "the chip touched another target's message"
    assert await bus.write(ADDRESS, [1]) == [False]
    assert await bus.write(0x55, [1, 2]) == [True] * 3
    assert await bridge(events)(client) == written(1, 2, address=0x55) + [OVER]

    # In a message with us the chip refuses to have half its program replaced.
    @bridge
    def refused():
        try:
            client.upload(images(client, mode, at(ADDRESS), 5)[0])
        except CommandRejected as refusal:
            return refusal.response.result == Result.RETRY_LOAD
    await bus.start()
    assert await bus.send(0x55 << 1)
    assert await refused(), "a new program was accepted in the middle of a transaction"
    assert await bus.send(0x77)
    await bus.stop()
    assert await bridge(events)(client) == written(0x77, address=0x55) + [OVER]
    await replace(5, ADDRESS)
    # Once loading has begun our address is refused, and the old program can still be replaced.
    first, _ = await bridge(images)(client, mode, at(0x55), 6)
    await bridge(client.upload)(first)
    assert await bus.write(ADDRESS, [1]) == [False]
    await bridge(healthy)(client, 1)
    assert not watch.bad, watch.bad[0]
    cocotb.log.info(f"RESULT {name}: three swaps beside {count} messages of another target")


@cocotb.test(timeout_time=60, timeout_unit="ms")
@cocotb.parametrize(pin=[SDA, SCL], third=[0, 1, 2])
async def spikes(dut, pin, third):
    """A 50 ns spike at one place in every clock, for each place in turn. Fast mode devices must
    ignore these. Two weak places are known: the program looks at each data bit once, and at the
    clock once straight after a START's edge. Either costs that message, never a later one."""
    pads, client, mode, bus, watch = await bench(dut, "fast", late=True)
    offset, base = None, SCL      # base SCL: from each rise of the clock; SDA: from a START

    async def spike():
        await Timer(offset, unit="ns")
        # Beside a real edge there is no spike, only a different edge.
        if all(now() - t > 5 for t, _, _ in pads.log[-2:]):
            await flick(pads, pin, pads.level[pin] ^ 1)
            await Timer(50, unit="ns")
            await flick(pads, pin, pads.level[pin])

    def edge(_, which, level):
        if offset is not None and which == base and (level if base == SCL else pads.level[SCL] and not level):
            cocotb.start_soon(spike())
    pads.listeners.append(edge)

    async def harmless():
        await bridge(client.send)(1, [0x96])
        try:
            assert await bus.write(ADDRESS, [0x35, 0xC1], last=False) == [True] * 3
            assert await bus.read(ADDRESS, 1, first=False) == [0x96]
            return await bridge(events)(client) == written(0x35, 0xC1) + [ASKED, OVER]
        except AssertionError as problem:
            cocotb.log.info(f"at {offset} after {'SCL' if base == SCL else 'START'}: {str(problem).splitlines()[0]}")
            return False
    bus.patience, weak, tried = 100_000, {SCL: [], SDA: []}, 0
    places = [(SCL, n) for n in range(10, mode["low"] + mode["high"], 25)] + [(SDA, n) for n in range(10, mode["hd_sta"], 25)]
    for base, offset in places[third::3]:
        tried += 1
        if not await harmless():
            weak[base].append(offset)
            # The controller's usual way out: nine clocks or more, and a STOP.
            offset = None
            bus.sda(1)
            bus.clock_low()
            for _ in range(10):
                await bus.bit(1)
            await bus.stop()
            await bridge(client.clear_tx)(1)
            await bridge(events)(client)
            assert await bus.write(ADDRESS, [0x35]) == [True, True]
            assert await bridge(events)(client) == written(0x35) + [OVER]
    where = f"{len(weak[SCL])} places after a clock rise {weak[SCL]}, {len(weak[SDA])} after a START {weak[SDA]}"
    cocotb.log.info(f"RESULT spikes on {'SDA' if pin == SDA else 'SCL'}: {tried} places tried, harm at {where}")
    if pin == SCL:
        assert not weak[SCL] and all(w < 60 for w in weak[SDA]), where
    else:
        assert not weak[SDA] and len(weak[SCL]) <= 2 and all(60 < w < 160 for w in weak[SCL]), where


async def flick(pads, pin, level):
    """Show the chip a level for a moment without the model's own devices noticing."""
    levels = list(pads.level)
    levels[pin] = level
    pads.dut.uio_in.value = sum(v << i for i, v in enumerate(levels))


# Deliberate faults: what is changed in the program, what is then tried, and the complaint expected.
async def register_read(client, mode, bus, watch):
    """A write, a repeated START, a read that leaves a byte behind, and another write."""
    await bridge(client.send)(1, [0xA5, 0x00])
    assert await bus.write(ADDRESS, [0x1B], last=False) == [True, True], "write refused"
    assert await bus.read(ADDRESS, 1, first=False) == [0xA5], "wrong data read"
    assert await bus.write(ADDRESS, [0x77]) == [True, True], "write refused after a STOP"
    assert await bridge(events)(client) == written(0x1B) + [ASKED, OVER] + written(0x77) + [OVER], "wrong events"
    watch.check(mode)


async def two_writes(client, mode, bus, watch):
    for value in (1, 2):
        assert await bus.write(ADDRESS, [value]) == [True, True], "write refused after a STOP"


async def slow_host(client, mode, bus, watch):
    reading = cocotb.start_soon(bus.read(ADDRESS, 1))
    await Timer(100, unit="us")
    await bridge(client.send)(1, [0xFF])
    assert await reading == [0xFF], "wrong data read"
    watch.check(mode, ready=False)


async def absent_host(client, mode, bus, watch):
    data = list(range(20))
    sending = cocotb.start_soon(bus.write(ADDRESS, data))
    await Timer(900, unit="us")
    seen = []
    for _ in range(20):
        seen += await bridge(events)(client)
    assert sending.done() and seen == written(*data) + [OVER], "bytes were lost"


async def misleading_data(client, mode, bus, watch):
    """Another target's bytes hold a falling SDA followed by our address, out of step."""
    before = watch.touched
    await bus.foreign(OTHER, 0, [0x01, 0x15 << 1, 0x01, 0x15 << 1])
    for shift in range(1, 8):
        word = (0x15 << 1) << shift | 1 << (shift + 8)
        await bus.foreign(OTHER, 0, [word >> 8, word & 255, 0xFF])
    await Timer(5, unit="us")
    assert watch.touched == before, "touched another target's message"


async def spiky_clock(client, mode, bus, watch):
    """One 50 ns low spike in the high time of every clock of a write."""
    async def spikes():
        while True:
            await bus.moved.wait()
            if bus.pads.level[SCL] and bus.pads.peer[SCL] is None:
                await Timer(mode["high"] // 2, unit="ns")
                await flick(bus.pads, SCL, 0)
                await Timer(50, unit="ns")
                await flick(bus.pads, SCL, 1)
                await Timer(mode["high"] // 2, unit="ns")
            await Timer(20, unit="ns")
    noisy = cocotb.start_soon(spikes())
    try:
        assert await bus.write(ADDRESS, [0x5A, 0xC3]) == [True] * 3, "write refused"
        assert await bridge(events)(client) == written(0x5A, 0xC3) + [OVER], "wrong events"
    finally:
        noisy.cancel()


FAULTS = {     # names of at most ten letters appear in the test's name
    "hold": (register_read, "hold time", [("        RXFER 3 ", "        NOP ")]),
    "address": (register_read, "write refused", [("SKNE 0x84", "SKNE 0x86")]),
    "no_stop": (two_writes, "write refused after a STOP", [("JPIN 0, 0, high2\n        RXFER", "JMP high2\n        RXFER")]),
    "no_restart": (register_read, "", [("one2:   JPIN 0, 1, high2", "one2:   JMP high2")]),
    "no_nack": (register_read, "SDA held low at a STOP", [("JBIT 0, 1, end", "NOP")]),
    "no_ack": (register_read, "write refused", [("MOVI 0x1fe", "MOVI 0x3fe")]),
    "setup": (slow_host, "set-up time", [("RXFER 0\n        WAIT", "NOP\n        NOP")]),
    "overflow": (absent_host, "bytes were lost", [("PUSH\n        SHR 8\n        PUSH", "TRYPUSH\n        SHR 8\n        TRYPUSH")]),
    "early_safe": (register_read, "declared SAFE inside", [("low2:   STOP", "low2:   SAFE")]),
    "falsestart": (misleading_data, "another target's", [("JPIN 1, 0, quiet\n        RXFER", "NOP\n        RXFER"),
                                                          ("JPIN 1, 0, look ", "NOP ")]),
    "unfiltered": (spiky_clock, "", [("low:    STOP\n        RXFER 1\n        WAITPINT 1, 1\n        JPIN 1, 1, high", "low: " + "NOP\n" * 4)]),
}


@cocotb.test(timeout_time=60, timeout_unit="ms")
@cocotb.parametrize(fault=list(FAULTS))
async def mistakes_are_noticed(dut, fault):
    """The right program passes each trial, and the wrong one fails it for the expected reason."""
    trial, reason, edits = FAULTS[fault]
    text = at(0x15) if trial is misleading_data else program("i2c_target")
    pads, client, mode, bus, watch = await bench(dut, "fast", text)
    await trial(client, mode, bus, watch)
    for old, new in edits:
        text = mutate(text, old, new)
    await bridge(install)(client, mode, text, 2)
    watch.clear()
    bus.patience = 1_000_000
    try:
        await trial(client, mode, bus, watch)
    except AssertionError as problem:
        assert reason in str(problem), f"failed for another reason: {problem}"
        cocotb.log.info(f"RESULT {fault} noticed: {str(problem).splitlines()[0]}")
        return
    raise AssertionError(f"{fault} was not noticed")
