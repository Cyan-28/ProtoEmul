"""SWD against a debug port that follows ADIv5: line reset, ACKs, turnarounds and parity.

The target samples on rising SWCLK edges and changes SWDIO 60 ns after them. It starts
in JTAG mode, and refuses anything but a DPIDR read after a line reset.
"""
import os

from surprise import (Timer, bridge, boot, cocotb, get, healthy, load, mutate, program, put, reverse)

SWDIO, SWCLK = 4, 5
DPIDR = 0x2BA01477
OK, WAIT, FAULT, NOBODY = 4, 2, 1, 7

DELAY = int(os.environ.get("SWD_DELAY", "60"))     # ns; tests/decode.py uses less


class Target:
    def __init__(self, pads):
        self.pads = pads
        self.power_on()
        self.regs = {4: 0, 8: 0}
        self.busy, self.log = 0, []
        self.flip_parity = False
        self.changed = self.rose = self.fell = None
        self.seen = {}
        pads.listeners.append(self.edge)

    def power_on(self):
        self.swd, self.ones, self.recent, self.driving = False, 0, 0, False
        self.mode, self.need_id, self.bits, self.out, self.bad = "lost", True, [], [], []
        self.pads.drive(SWDIO, None)

    def note(self, name, value, pick=min):
        self.seen[name] = pick(self.seen.get(name, value), value)

    def edge(self, time, pin, level):
        if pin == SWDIO:
            if self.pads.chip_drives(SWDIO):
                self.changed = time
                if self.rose:
                    self.note("hold", time - self.rose)
            return
        if pin != SWCLK:
            return
        if not level:
            if self.rose:
                self.note("high", time - self.rose)
            self.fell = time
            return
        if self.changed and self.pads.chip_drives(SWDIO):
            self.note("setup", time - self.changed)
        if self.fell:
            self.note("low", time - self.fell)
        if self.rose:
            self.note("cycle", time - self.rose)
            if self.mode not in ("lost", "idle"):
                self.note("longest pause", time - self.rose, max)
        self.rose = time
        if self.driving and self.pads.chip_drives(SWDIO):
            self.bad.append("host and target both drove SWDIO")
        self.clock(self.pads.level[SWDIO])

    def clock(self, bit):
        if not self.driving and self.mode != "ack":
            self.ones = self.ones + 1 if bit else 0
            self.recent = (self.recent >> 1) | (bit << 15)
            if self.recent == 0xE79E and not self.swd:
                self.swd = True
            if self.ones >= 50 and self.swd:
                self.mode, self.need_id, self.bits = "reset", True, []
                return
        if self.mode == "reset":
            if not bit:
                self.mode = "idle"
        elif self.mode == "idle":
            if bit or self.bits:
                self.bits.append(bit)
            if len(self.bits) == 8:
                self.request(self.bits)
                self.bits = []
        elif self.mode == "ack":              # one turnaround cycle has passed
            self.send(self.out)
        elif self.mode == "sending":
            self.send(self.out)
        elif self.mode == "turn_write":
            self.mode = "write"
        elif self.mode == "turn_idle":
            self.mode = "idle"
        elif self.mode == "write":
            self.bits.append(bit)
            if len(self.bits) == 33:
                value = sum(b << i for i, b in enumerate(self.bits[:32]))
                if sum(self.bits) % 2:
                    self.log.append(("bad write parity", self.address, value))
                else:
                    self.regs[self.address] = value
                    self.log.append(("write", self.address, value))
                self.bits, self.mode = [], "idle"

    def request(self, bits):
        start, ap, read, a2, a3, parity, stop, park = bits
        self.address, self.reading = 4 * a2 + 8 * a3, read
        if parity != (ap + read + a2 + a3) % 2 or stop or not park or (
                self.need_id and (ap or not read or self.address)):
            self.mode = "lost"                # silent until the next line reset
            self.log.append(("ignored", bits))
            return
        if self.address == 0 and read:
            self.need_id = False
        if self.busy:
            self.busy -= 1
            answer, self.after = [0, 1, 0], "turn_idle"
        elif ap:
            answer, self.after = [0, 0, 1], "turn_idle"
        elif read:
            value = DPIDR if self.address == 0 else self.regs.get(self.address, 0)
            data = [(value >> i) & 1 for i in range(32)]
            answer, self.after = [1, 0, 0] + data + [(sum(data) + self.flip_parity) % 2], "turn_idle"
            self.log.append(("read", self.address, value))
        else:
            answer, self.after = [1, 0, 0], "turn_write"
        self.out, self.mode = answer, "ack"

    def send(self, bits):
        self.mode = "sending"
        level = bits.pop(0) if bits else None
        self.driving = level is not None
        if level is None:
            self.mode = self.after
        cocotb.start_soon(self.later(level))

    async def later(self, level):
        await Timer(DELAY, unit="ns")
        self.pads.drive(SWDIO, level)


class Swd:
    """Host software."""

    def __init__(self, client):
        self.client = client

    def raw(self, bits, value):
        for i in range(0, bits, 8):
            put(self.client, 1, [min(8, bits - i), reverse((value >> i) & 255)])

    def connect(self):
        self.raw(56, (1 << 56) - 1)
        self.raw(16, 0xE79E)
        self.raw(56, (1 << 56) - 1)
        self.raw(8, 0)

    def request(self, ap, read, address):
        a2, a3 = (address >> 2) & 1, address >> 3
        byte = 0x81 | (ap << 1) | (read << 2) | (a2 << 3) | (a3 << 4) | ((ap + read + a2 + a3) % 2 << 5)
        put(self.client, 1, [0, reverse(byte)])
        return get(self.client, 1, 1)[0] & 7

    def read(self, address, ap=0):
        ack = self.request(ap, 1, address)
        if ack != OK:
            return ack, None
        *data, parity = get(self.client, 1, 5)
        value = int.from_bytes(bytes(reverse(b) for b in data), "big")
        assert parity & 1 == value.bit_count() % 2, "read parity"
        return ack, value

    def write(self, address, value, parity_error=0):
        ack = self.request(0, 0, address)
        if ack == OK:
            self.raw(33, value | ((value.bit_count() + parity_error) % 2) << 32)
            self.raw(8, 0)
        return ack


@cocotb.test(timeout_time=60, timeout_unit="ms")
async def debug_port(dut):
    pads, client = await boot(dut)
    target, swd = Target(pads), Swd(client)

    @bridge
    def software():
        load(client, 1, program("swd_host"), 1, 1, first=True)
        swd.connect()
        assert swd.read(0) == (OK, DPIDR), target.log
        assert swd.write(4, 0x50000001) == OK
        assert swd.read(4) == (OK, 0x50000001)
        target.busy = 2
        assert swd.read(4) == (WAIT, None) and swd.write(8, 1) == WAIT
        assert swd.read(4) == (OK, 0x50000001), "lost step after WAIT"
        assert swd.read(0, ap=1) == (FAULT, None)
        assert swd.write(8, 0x80000000) == OK
        assert swd.write(8, 0x12345678, parity_error=1) == OK
        assert swd.read(8) == (OK, 0x80000000)
        target.flip_parity = True
        try:
            swd.read(0)
        except AssertionError as problem:
            assert "parity" in str(problem)
        else:
            raise AssertionError("a wrong parity bit got through")
        target.flip_parity = False
        assert swd.read(0) == (OK, DPIDR)
        healthy(client, 1)
    await software()
    assert ("bad write parity", 8, 0x12345678) in target.log
    assert not target.bad and not pads.fights, (target.bad, pads.fights)
    assert not any(entry[0] == "ignored" for entry in target.log), target.log
    cocotb.log.info(f"measured ns: {target.seen}")
    # ADIv5 asks for clock phases of at least 10 ns.
    assert target.seen["setup"] >= 50 and target.seen["hold"] >= 30
    assert min(target.seen["high"], target.seen["low"]) >= 30
    assert target.seen["longest pause"] < 500_000, "ADIv5 allows a clock phase of 500 us"


@cocotb.test(timeout_time=60, timeout_unit="ms")
async def mistakes_are_noticed(dut):
    pads, client = await boot(dut)
    target, swd = Target(pads), Swd(client)
    good = program("swd_host")

    @bridge
    def identify(tag, text, connect=swd.connect):
        load(client, 1, text, tag, 1, first=tag == 1)
        connect()
        return swd.read(0)
    # No line reset: the target stays silent and the pull-up reads as 7.
    assert (await identify(1, good, lambda: None))[0] == NOBODY
    # No turnaround before the ACK.
    ack, _ = await identify(2, mutate(good, "SETLOOP 4 ", "SETLOOP 3 "))
    assert ack != OK
    # Keeping hold of the line through the ACK.
    text = mutate(good, "read:   PIN 3, 0, 2", "read:   PIN 3, 0, 3")
    await identify(3, text)
    assert target.bad, "both driving SWDIO was not noticed"
    target.power_on()                # it was left in the middle of a reply
    assert await identify(4, good) == (OK, DPIDR) and not target.bad
