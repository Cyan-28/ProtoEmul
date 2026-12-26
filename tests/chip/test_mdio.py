"""MDIO against a clause 22 PHY that needs a full preamble and answers 300 ns after MDC."""
from surprise import Timer, bridge, boot, cocotb, fails, get, healthy, load, mutate, program, put

MDIO, MDC = 4, 5
# Nanoseconds, IEEE 802.3 22.2.2.13 and 22.3.4.
LIMITS = dict(high=160, low=160, cycle=400, setup=10, hold=10)


class Phy:
    def __init__(self, pads, address, delay=300):
        self.pads, self.address, self.delay = pads, address, delay
        self.registers = {2: 0x0141, 3: 0x0DD1, 4: 0x01E1}
        self.ones, self.bits, self.state, self.out = 0, [], "preamble", []
        self.changed = self.rose = self.fell = None
        self.seen, self.bad = {}, []
        pads.listeners.append(self.edge)

    def note(self, name, value):
        self.seen[name] = min(self.seen.get(name, 1e12), value)

    def edge(self, time, pin, level):
        if pin == MDIO:
            if self.pads.peer[MDIO] is None and self.pads.chip_drives(MDIO):
                self.changed = time
                if self.rose:
                    self.note("hold", time - self.rose)
        elif pin == MDC and level:
            if self.changed:
                self.note("setup", time - self.changed)
            if self.fell:
                self.note("low", time - self.fell)
            if self.rose:
                self.note("cycle", time - self.rose)
            self.rose = time
            if self.pads.peer[MDIO] is not None and self.pads.chip_drives(MDIO):
                self.bad.append("both ends drove MDIO")
            self.clock(self.pads.level[MDIO])
        elif pin == MDC:
            if self.rose:
                self.note("high", time - self.rose)
            self.fell = time

    def clock(self, bit):
        if self.state == "preamble":
            if bit:
                self.ones += 1
            else:
                self.state, self.bits = ("frame", [0]) if self.ones >= 32 else ("preamble", [])
                self.ones = 0
        elif self.state == "frame":
            self.bits.append(bit)
            if len(self.bits) == 14:
                self.header()
            elif len(self.bits) == 32:
                value = self.number(16, 32)
                if self.bits[14:16] == [1, 0] and self.number(4, 9) == self.address:
                    self.registers[self.number(9, 14)] = value
                self.state = "preamble"
        elif self.state == "read":
            level = self.out.pop(0) if self.out else None
            if level is None:
                self.state = "preamble"
            cocotb.start_soon(self.later(level))

    def number(self, first, last):
        return int("".join(map(str, self.bits[first:last])), 2)

    def header(self):
        if self.bits[:2] != [0, 1] or self.bits[2:4] not in ([1, 0], [0, 1]):
            self.state = "preamble"
        elif self.bits[2:4] == [1, 0]:
            if self.number(4, 9) != self.address:
                self.state = "preamble"
                return
            value = self.registers.get(self.number(9, 14), 0xFFFF)
            # The first turnaround bit is undriven, the second is 0.
            self.out, self.state = [0] + [(value >> i) & 1 for i in range(15, -1, -1)], "read"

    async def later(self, level):
        await Timer(self.delay, unit="ns")
        self.pads.drive(MDIO, level)

    def check(self):
        assert not self.bad, self.bad[0]
        assert not self.pads.fights
        for name, least in LIMITS.items():
            assert self.seen[name] >= least, f"{name} {self.seen[name]:.0f} ns, needs {least}"


class Mdio:
    """Host software."""

    def __init__(self, client):
        self.client = client

    def frame(self, bits):
        groups = [bits[i:i + 7] for i in range(0, len(bits), 7)]
        data = [int((g + "1").ljust(8, "0"), 2) for g in groups]
        put(self.client, 1, [len(data)] + data)
        low, high, turn = get(self.client, 1, 3)
        return (high << 8) | low, turn & 1

    def read(self, phy, register):
        value, silent = self.frame(f"0110{phy:05b}{register:05b}")
        return None if silent else value

    def write(self, phy, register, value):
        self.frame(f"0101{phy:05b}{register:05b}10{value:016b}")


@cocotb.test(timeout_time=60, timeout_unit="ms")
async def phy_registers(dut):
    pads, client = await boot(dut)
    phy, bus = Phy(pads, 0x15), Mdio(client)

    @bridge
    def software():
        load(client, 1, program("mdio_controller"), 1, 4, first=True)
        found = [bus.read(0x15, 2), bus.read(0x15, 3), bus.read(0x14, 2)]
        bus.write(0x15, 4, 0xA5C3)
        bus.write(0x0A, 4, 0x1111)
        found.append(bus.read(0x15, 4))
        healthy(client, 1)
        return found
    assert await software() == [0x0141, 0x0DD1, None, 0xA5C3]
    cocotb.log.info(f"measured ns: {phy.seen}")
    phy.check()


@cocotb.test(timeout_time=60, timeout_unit="ms")
async def mistakes_are_noticed(dut):
    pads, client = await boot(dut)
    phy, bus = Phy(pads, 0x15), Mdio(client)
    good = program("mdio_controller")

    @bridge
    def read(tag, text):
        load(client, 1, text, tag, 4, first=tag == 1)
        return bus.read(0x15, 2)
    assert await read(1, mutate(good, "SETLOOP 32", "SETLOOP 31")) is None, "a short preamble was accepted"
    phy.seen = {}
    assert await read(2, mutate(good, "zero:   SHL 1\n        QUALIFY 1, 0, 1", "zero:   SHL 1")) == 0x0141
    fails(phy.check, "low")
    phy.delay = 900                  # a PHY slower than the standard allows
    assert await read(3, good) != 0x0141
