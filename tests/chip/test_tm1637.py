"""TM1637 controller against a device written from Titan Micro's datasheet V2.4 (protocol, key table, timing table).

The device acts on the edges of the two wires alone. Its pull-ups are slow: 1.2 us to 0.7 VDD, which is the
datasheet circuit's 100 pF with 10 kOhm.
"""
import os

os.environ.setdefault("USB_CLOCK_HZ", "60000000")
from surprise import Timer, boot, bridge, chip, cocotb, fails, healthy, mutate, now, program, resume  # noqa: E402
from proto_asm import make_images  # noqa: E402
import tm1637  # noqa: E402

DIO, CLK = 0, 1
PERIOD = round(chip.CLOCK_HZ / 1_000_000)       # 1 us
RISE = 1200                                     # ns
LIMITS = {"low": 400, "high": 1000,             # PWCLK; tWAIT, CLK up to CLK down
          "period": 2000, "read period": 4000,  # 500 kHz; 250 kHz while keys are read
          "setup": 100, "hold": 100}            # tSETUP, tHOLD
SEGMENTS = [0x3F, 0x06, 0x5B, 0x4F, 0x66, 0x6D]
# The datasheet's key table as printed, SG1 to SG8, turned into bytes (first bit on the wire = bit 0).
K1 = [0xF7, 0xF6, 0xF5, 0xF4, 0xF3, 0xF2, 0xF1, 0xF0]
K2 = [0xEF, 0xEE, 0xED, 0xEC, 0xEB, 0xEA, 0xE9, 0xE8]


class Device:
    def __init__(self, pads, delay=100, rise=RISE):
        self.pads, self.delay = pads, delay      # delay: CLK falling to DIO moving, ns
        pads.rise[DIO] = pads.rise[CLK] = rise
        self.present, self.nack_at, self.stick, self.code = True, None, False, 0xFF
        self.registers, self.address, self.fixed, self.shown = [0] * 6, 0, False, None
        self.transactions, self.bad, self.seen = [], [], {name: [] for name in LIMITS}
        self.active = self.reading = self.first = False
        self.falls = self.value = 0
        self.rose = self.fell = self.data_at = self.start_at = None
        self.holding = False
        pads.listeners.append(self.edge)
        cocotb.start_soon(self.controller())

    def limit(self, name, value):
        self.seen[name].append(value)
        if value < LIMITS[name]:
            self.bad.append(f"{name} {value:.0f} ns")

    async def controller(self):
        """The controller's own side of DIO: when it pulls or lets go, and that it never drives high."""
        dut, last = self.pads.dut, 0
        while True:
            await dut.uio_oe.value_change
            await Timer(1, unit="ns")
            oe, out = int(dut.uio_oe.value), int(dut.uio_out.value)
            if oe & out & 3:
                self.bad.append("a wire driven high")
            if (oe ^ last) & 1 and self.fell is not None and not self.pads.level[CLK]:
                self.limit("hold", now() - self.fell)
            last = oe

    def put(self, level):
        async def later():
            if self.delay:
                await Timer(self.delay, unit="ns")
            self.pads.drive(DIO, level)
        cocotb.start_soon(later())

    def edge(self, time, pin, level):
        if pin == CLK:
            if level:
                self.rise_(time)
            else:
                self.fall(time)
        elif pin == DIO:
            self.data_at = time
            if self.pads.level[CLK]:
                if level:
                    self.stop()
                else:
                    self.start(time)

    def start(self, time):
        if self.active:
            self.bad.append("start inside a transaction")
        self.transactions.append([])
        self.active, self.first, self.reading = True, True, False
        self.falls, self.value, self.start_at, self.rose = 0, 0, time, None

    def stop(self):
        if not self.active:
            return
        if self.falls:
            self.bad.append(f"stop after {self.falls} clocks of a byte")
        self.active = self.reading = False
        if self.stick:
            self.pads.drive(DIO, 0)

    def rise_(self, time):
        if not self.active:
            return
        self.limit("low", time - self.fell)
        self.limit("setup", time - self.data_at)
        if self.rose is not None:
            self.limit("read period" if self.reading else "period", time - self.rose)
        self.rose = time
        if not self.reading and self.falls < 8:
            self.value = (self.value & ~(1 << self.falls)) | (self.pads.level[DIO] << self.falls)

    def fall(self, time):
        if not self.active:
            self.fell = time
            return
        if self.rose is None:
            self.limit("hold", time - self.start_at)
        else:
            self.limit("high", time - self.rose)
            self.falls += 1
        self.fell = time
        if self.reading and self.falls < 8:
            self.put(None if self.code >> self.falls & 1 else 0)
        elif self.falls == 8:
            ack = self.present and (self.reading or self.nack_at != len(self.transactions[-1]))
            self.put(0 if ack else None)
        elif self.falls == 9:
            self.put(None)
            self.falls = 0
            if self.reading:
                self.reading = False
                self.transactions[-1].append("keys")
            else:
                self.byte(self.value)
            self.value = 0

    def byte(self, value):
        self.transactions[-1].append(value)
        if not self.present:
            return
        if self.first:
            self.first = False
            if value >> 6 == 1:
                self.fixed = bool(value & 4)
                if value & 2:
                    self.reading = True
                    self.put(None if self.code & 1 else 0)
            elif value >> 6 == 3:
                self.address = value & 7
            elif value >> 6 == 2:
                self.shown = (bool(value & 8), value & 7)
        elif self.address < 6:
            self.registers[self.address] = value
            self.address += not self.fixed

    def check(self, transactions):
        assert not self.bad, self.bad[0]
        assert self.transactions == transactions, f"wrong transactions: {self.transactions}"
        assert not self.active, "no stop"


def on_wire(*requests):
    return [[0x42, "keys"] if r == tm1637.KEYS else list(r[1:]) for r in requests]


def images(text=None, tag=1, bank=1):
    return make_images(text or program("tm1637"), 58, 0, bank, tag, PERIOD)


def answers(client, count, polls=2000):
    data = []
    while len(data) < count:
        waiting = client.queues(0)["rx_count"]
        data += client.get_bytes(0, min(waiting, count - len(data)))
        polls -= not waiting
        assert polls, f"no reply: got {data}"
    return data


def ask(client, *requests):
    for request in requests:
        client.send(0, request)
    return answers(client, len(requests))


@resume
async def wait(us):
    await Timer(us, unit="us")


async def bench(dut, text=None, halves=2, **device):
    pads, client = await boot(dut)
    peer = Device(pads, **device)

    @bridge
    def start():
        client.control(0)
        client.start(images(text)[:halves])
    await start()
    return pads, client, peer


@cocotb.test(timeout_time=60, timeout_unit="ms")
@cocotb.parametrize((("delay", "rise"), [(0, 0), (100, RISE), (300, RISE)]))
async def writes_and_reads(dut, delay, rise):
    pads, client, peer = await bench(dut, delay=delay, rise=rise)
    requests = [*tm1637.display(SEGMENTS), *tm1637.digit(2, 0xA5), tm1637.control(True, 5), tm1637.KEYS]

    @bridge
    def host():
        assert ask(client, *requests) == [tm1637.OK] * 5 + [0xFF]
        peer.code = K2[2]
        assert tm1637.key(ask(client, tm1637.KEYS)[0]) == (2, 3)
        healthy(client, 0)
    await host()
    peer.check(on_wire(*requests, tm1637.KEYS))
    assert peer.registers == [*SEGMENTS[:2], 0xA5, *SEGMENTS[3:]] and peer.shown == (True, 5)
    dut._log.info("least, ns: " + ", ".join(f"{n} {min(v):.0f}" for n, v in peer.seen.items()))


@cocotb.test(timeout_time=60, timeout_unit="ms")
async def every_key(dut):
    _, client, peer = await bench(dut)

    @bridge
    def host():
        for k, codes in ((1, K1), (2, K2)):
            for sg, code in enumerate(codes, 1):
                peer.code = code
                assert tm1637.key(ask(client, tm1637.KEYS)[0]) == (k, sg), (k, sg)
        peer.code = 0xFF
        assert tm1637.key(ask(client, tm1637.KEYS)[0]) is None
    await host()
    peer.check(on_wire(*[tm1637.KEYS] * 17))


@cocotb.test(timeout_time=60, timeout_unit="ms")
async def absent_and_refusing(dut):
    """No device, then one that misses the third byte. The rest of a refused request is dropped."""
    _, client, peer = await bench(dut)
    digits = tm1637.transaction(0xC0, *SEGMENTS)

    @bridge
    def host():
        peer.present = False
        assert ask(client, digits, tm1637.KEYS) == [tm1637.NACK] * 2
        peer.present, peer.nack_at = True, 2
        assert ask(client, digits) == [tm1637.NACK]
        peer.nack_at = None
        assert ask(client, digits) == [tm1637.OK]
        healthy(client, 0)
    await host()
    peer.check([[0xC0], [0x42], list(digits[1:4]), list(digits[1:])])


@cocotb.test(timeout_time=60, timeout_unit="ms")
async def late_host(dut):
    """Half a request, then nothing for 2 ms: the wires must not move until it is whole."""
    pads, client, peer = await bench(dut)
    request = tm1637.transaction(0xC0, *SEGMENTS)

    @bridge
    def host():
        client.send(0, request[:4])
        wait(2000)
        assert not pads.log, "a wire moved before the request was whole"
        client.send(0, request[4:])
        assert answers(client, 1) == [tm1637.OK]
    await host()
    peer.check(on_wire(request))


@cocotb.test(timeout_time=60, timeout_unit="ms")
async def held_wires(dut):
    """DIO held low after a stop is reported. While CLK is held low the program waits."""
    pads, client, peer = await bench(dut)

    @bridge
    def host():
        peer.stick = True
        assert ask(client, tm1637.control()) == [tm1637.STUCK]
        peer.stick = False
        pads.drive(DIO, None)
        wait(20)
        assert ask(client, tm1637.KEYS) == [0xFF]
        peer.stick = True
        assert ask(client, tm1637.KEYS) == [tm1637.STUCK]
        peer.stick = False
        pads.drive(DIO, None)
        wait(20)
        pads.drive(CLK, 0)
        client.send(0, tm1637.control())
        wait(2000)
        assert client.queues(0)["rx_count"] == 0, "answered with CLK held"
        pads.drive(CLK, None)
        assert answers(client, 1) == [tm1637.OK]
        assert peer.transactions[-1] == on_wire(tm1637.control())[0], peer.transactions[-1]
        healthy(client, 0)
    await host()


@cocotb.test(timeout_time=60, timeout_unit="ms")
async def keys_before_the_second_half(dut):
    _, client, peer = await bench(dut, halves=1)

    @bridge
    def host():
        assert ask(client, tm1637.KEYS) == [tm1637.NOT_LOADED]
        assert not peer.transactions, "the wires moved"
        client.upload(images()[1])
        assert ask(client, tm1637.KEYS) == [0xFF]
    await host()


@cocotb.test(timeout_time=100, timeout_unit="ms")
async def live_swap(dut):
    """Replace the program while a queue of requests is going out. Nothing on the wires may break."""
    pads, client, peer = await bench(dut)
    requests = [tm1637.transaction(0xC0, *[(n + d) & 0xFF for d in range(6)]) for n in range(24)]
    # The new program answers 6 for success, so the replies show which one served each request.
    new = mutate(program("tm1637"), "        SAMPLESHIFT 0           ; still in the ninth clock: A = 2, or 3 if not acknowledged",
                 "        SAMPLESHIFT 0\n        ORI 4")

    @bridge
    def host():
        client.send(0, b"".join(requests))
        wait(600)
        client.start(images(new, tag=2, bank=0))
        replies = answers(client, len(requests))
        old = replies.index(6)
        assert 0 < old < len(requests) and replies == [2] * old + [6] * (len(requests) - old), replies
        assert ask(client, tm1637.KEYS) == [0xFF]
        healthy(client, 0)
        dut._log.info(f"swapped after request {old} of {len(requests)}")
    await host()
    peer.check(on_wire(*requests, tm1637.KEYS))


FAULTS = {"clock too fast": (None, None, "high "),
          "no hold": ("        QUALIFY 1, 0, 1         ; hold\n", "", "hold "),
          "no ninth clock": ("ORI 0x300               ;", "ORI 0x100               ;", "wrong transactions"),
          "no stop": ("        PIN 1, 0, 0             ; stop: DIO rises while CLK is high\n", "", "wrong transactions"),
          "driven high": ("        ODBIT 0, 0\n        QUALIFY 1, 0, 1         ; set-up", "        PIN 1, 1, 1\n        QUALIFY 1, 0, 1         ; set-up", "driven high")}


@cocotb.test(timeout_time=100, timeout_unit="ms")
@cocotb.parametrize(fault=list(FAULTS))
async def mistakes_are_noticed(dut, fault):
    old, new, reason = FAULTS[fault]
    text = program("tm1637") if old is None else mutate(program("tm1637"), old, new)
    pads, client = await boot(dut)
    peer = Device(pads)
    requests = [tm1637.transaction(0x40), tm1637.transaction(0xC0, 0x55, 0xAA)]

    @bridge
    def host():
        client.control(0)
        client.start(make_images(text, 58, 0, 1, 1, 10 if old is None else PERIOD))
        for request in requests:
            client.send(0, request)
        wait(600)
    await host()
    fails(peer.check, reason, on_wire(*requests))
