"""1-Wire at standard speed against a thermometer-like device.

The device follows the DS18B20 datasheet's slot diagrams. It is told to be as awkward
as they allow: it answers a reset early and briefly or late and long, and lets go of a
0 bit after exactly 15 us. The wire takes 2 us to rise.
"""
from surprise import (Timer, bridge, boot, cocotb, fails, get, healthy, load, mutate, program, put,
                      reverse)

DQ, PERIOD = 4, 100
US = 1000
ROM = bytes.fromhex("28a1b2c3d4e500")
# Microseconds, DS18B20 datasheet AC characteristics and slot figures.
LIMITS = dict(reset_low=(480, 960), after_reset=(480, 1e9), write0_low=(60, 120), write1_low=(1, 15),
              recovery=(1, 1e9), slot=(60, 1e9))


def crc8(data):
    crc = 0
    for byte in data:
        for bit in range(8):
            crc = (crc >> 1) ^ (0x8C if (crc ^ (byte >> bit)) & 1 else 0)
    return crc


class Thermometer:
    def __init__(self, pads, *presence):
        self.pads, self.presence_times, self.ours = pads, list(presence), False
        self.fell = self.rose = self.reset_end = None
        self.scratch = [0x50, 0x05, 0, 0, 0x7F, 0xFF, 0x0C, 0x10]
        self.resets, self.state, self.out, self.bits, self.bad = 0, "deaf", [], [], []
        self.lows, self.seen = [], {}
        self.slot = 0
        pads.rise[DQ] = 2 * US
        pads.listeners.append(self.edge)

    def note(self, name, microseconds):
        low, high = self.seen.get(name, (1e9, 0))
        self.seen[name] = (min(low, microseconds), max(high, microseconds))

    def edge(self, time, pin, level):
        if pin != DQ or self.pads.peer[DQ] == 0:
            return
        if not level:
            if self.rose is not None:
                self.note("recovery", (time - self.rose) / US)
            if self.reset_end:
                self.note("after_reset", (time - self.reset_end) / US)
            if self.fell and not self.reset_end:
                self.note("slot", (time - self.fell) / US)
            self.fell, self.reset_end = time, None
            self.slot += 1
            cocotb.start_soon(self.in_slot(self.slot))
            return
        if self.ours:                      # the end of our presence pulse
            self.ours, self.rose = False, time
            return
        width = (time - self.pads.rise[DQ] - self.fell) / US
        self.rose = time
        if width > 200:
            self.note("reset_low", width)
            self.reset_end, self.resets = time, self.resets + 1
            self.state, self.bits, self.out = "rom", [], []
            cocotb.start_soon(self.presence())
        elif not self.lows or self.lows[-1] != self.slot:
            self.note("write0_low" if width > 30 else "write1_low", width)

    async def presence(self):
        if not self.presence_times:
            return                         # nobody on the bus
        wait, low = self.presence_times[0]
        self.presence_times.append(self.presence_times.pop(0))
        await Timer(wait * US, unit="ns")
        self.ours = True
        self.pads.drive(DQ, 0)
        await Timer(low * US, unit="ns")
        self.pads.drive(DQ, None)

    async def in_slot(self, slot):
        if self.out:
            bit = self.out.pop(0)
            if not bit:
                self.lows.append(slot)     # we lengthen this low, so it says nothing about the controller
                self.pads.drive(DQ, 0)
                await Timer(15 * US, unit="ns")
                self.pads.drive(DQ, None)
            return
        # A device may sample anywhere from 15 to 60 us after the edge.
        await Timer(15 * US, unit="ns")
        early = self.pads.level[DQ]
        await Timer(45 * US - 10, unit="ns")
        late = self.pads.level[DQ]
        if self.slot != slot or self.state == "deaf":
            return
        if early != late:
            self.bad.append("wire moved inside the sampling window")
        self.bits.append(early)
        if len(self.bits) == 8:
            await Timer(100, unit="ns")
            byte = sum(b << i for i, b in enumerate(self.bits))
            self.bits = []
            self.byte(byte)

    def send(self, data):
        self.out = [(byte >> i) & 1 for byte in data for i in range(8)]

    def byte(self, value):
        if self.state == "rom":
            self.state = {0x33: "function", 0xCC: "function"}.get(value, "deaf")
            if value == 0x33:
                self.send(ROM + bytes([crc8(ROM)]))
        elif self.state == "function":
            self.state = {0x4E: "write", 0xBE: "deaf"}.get(value, "deaf")
            self.count = 0
            if value == 0xBE:
                self.send(bytes(self.scratch) + bytes([crc8(self.scratch)]))
        elif self.state == "write":
            self.scratch[2 + self.count] = value
            self.count += 1
            if self.count == 3:
                self.state = "deaf"

    def check(self):
        assert not self.bad, self.bad[0]
        assert not self.pads.fights, "the wire was driven high against a low"
        for name, (low, high) in self.seen.items():
            least, most = LIMITS[name]
            assert least <= low and high <= most, f"{name}: {low:.2f}..{high:.2f} us, needs {least}..{most}"


class Controller:
    def __init__(self, client):
        self.client = client

    def reset(self):
        put(self.client, 1, [0])
        return get(self.client, 1, 1)[0]

    def slots(self, value, count=8):
        put(self.client, 1, [count, reverse(value)])
        return reverse(get(self.client, 1, 1)[0]) >> (8 - count)

    def read(self, count):
        return bytes(self.slots(0xFF) for _ in range(count))


@cocotb.test(timeout_time=120, timeout_unit="ms")
async def thermometer(dut):
    pads, client = await boot(dut)
    device = Thermometer(pads, (15, 60), (60, 240), (30, 120))
    bus = Controller(client)

    @bridge
    def software():
        load(client, 1, program("onewire_controller"), 1, PERIOD, first=True)
        assert bus.reset() == 0, "presence missed"
        bus.slots(0x33)
        # The first byte in two pieces, as a ROM search would take single bits.
        rom = bytes([bus.slots(0xFF, 3) | bus.slots(0xFF, 5) << 3]) + bus.read(7)
        assert bus.reset() == 0, "presence missed"
        for byte in (0xCC, 0x4E, 0x5A, 0x81, 0x3F):
            bus.slots(byte)
        assert bus.reset() == 0, "presence missed"
        bus.slots(0xCC)
        bus.slots(0xBE)
        scratch = bus.read(9)
        healthy(client, 1)
        return rom, scratch
    rom, scratch = await software()
    assert rom[:7] == ROM and crc8(rom) == 0, rom.hex()
    assert scratch[2:5] == bytes([0x5A, 0x81, 0x3F]) and crc8(scratch) == 0, scratch.hex()
    assert device.resets == 3
    assert set(device.seen) == set(LIMITS), device.seen
    device.check()
    cocotb.log.info("measured us: " + ", ".join(f"{k} {a:.2f}..{b:.2f}" for k, (a, b) in device.seen.items()))


@cocotb.test(timeout_time=120, timeout_unit="ms")
async def mistakes_are_noticed(dut):
    pads, client = await boot(dut)
    device = Thermometer(pads, (15, 60))
    bus = Controller(client)
    good = program("onewire_controller")

    @bridge
    def attempt(tag, text, talk):
        load(client, 1, text, tag, PERIOD, first=tag == 1)
        return talk()

    def write():
        bus.reset()
        bus.slots(0x33)

    async def trial(tag, text, talk):
        device.bad, device.seen, device.fell, device.rose, device.reset_end = [], {}, None, None, None
        return await attempt(tag, text, talk)
    await trial(1, mutate(good, "RXFER 11", "RXFER 7"), write)
    fails(device.check, "sampling window")
    await trial(2, mutate(good, "QUALIFY 0, 0, 1\n", "QUALIFY 0, 0, 4\n"), write)
    fails(device.check, "sampling window")
    await trial(3, mutate(good, "QUALIFY 0, 0, 100", "QUALIFY 0, 0, 90"), write)
    fails(device.check, "reset_low")
    # Sampling at 20 us instead of 10 reads every 0 as 1.
    rom = await trial(4, mutate(good, "RXFER 1\n", "RXFER 3\n"), lambda: (write(), bus.read(1))[1])
    assert rom[0] != ROM[0], "late sampling was not noticed"
    device.presence_times = []
    assert await trial(5, good, bus.reset) == 1, "presence reported with no device"
