"""PS/2 host against a keyboard that makes its own clock, can be held off, and answers commands."""
import os

from surprise import (Timer, bridge, boot, cocotb, fails, get, healthy, load, mutate, program, put,
                      reverse)

DATA, CLK = 4, 5
PERIOD = 100
US = 1000


class Keyboard:
    def __init__(self, pads, half_us=40):
        self.pads, self.half = pads, half_us * US
        pads.rise[DATA] = pads.rise[CLK] = 1500
        self.queue, self.commands, self.bad, self.aborted = [], [], [], 0
        self.answer = {}
        self.ours = False
        self.fell = self.shortest_hold = None
        self.accept = True
        pads.listeners.append(self.edge)

    def edge(self, time, pin, level):
        ours = self.pads.peer[CLK] == 0
        if pin == CLK and self.pads.chip_drives(CLK) and not level:
            self.fell = time
        elif pin == CLK and level and self.fell is not None and not ours:
            hold = (time - self.fell) / US
            if not self.pads.level[DATA] and hold < 100:
                self.bad.append(f"asked for the bus after {hold:.0f} us, needs 100")
            self.shortest_hold = min(self.shortest_hold or 1e9, hold)
            self.fell = None
        elif pin == DATA and self.receiving and self.pads.level[CLK] and self.pads.peer[DATA] is None:
            self.bad.append("host changed data while the clock was high")

    receiving = False

    async def pulse(self):
        """One clock pulse. Data is ours to set while the clock is high."""
        self.pads.drive(CLK, 0)
        await Timer(self.half, unit="ns")
        self.pads.drive(CLK, None)
        await Timer(self.half, unit="ns")

    async def run(self):
        while True:
            await Timer(20 * US, unit="ns")
            if not self.pads.level[CLK]:
                continue
            if not self.pads.level[DATA]:
                await self.take()
            elif self.queue:
                await Timer(50 * US, unit="ns")
                if self.pads.level[CLK] and self.pads.level[DATA] and await self.give(*self.next()):
                    self.queue.pop(0)

    def next(self):
        """A queue entry is a byte, or (byte, bits) for one cut off after that many bits."""
        return self.queue[0] if isinstance(self.queue[0], tuple) else (self.queue[0],)

    async def give(self, byte, vanish_after=None):
        bits = [0] + [(byte >> i) & 1 for i in range(8)] + [1 ^ byte.bit_count() & 1, 1]
        for i, bit in enumerate(bits):
            if i == vanish_after:
                break
            if not self.pads.level[CLK]:
                self.aborted += 1
                self.pads.drive(DATA, None)
                return False
            self.pads.drive(DATA, None if bit else 0)
            await Timer(15 * US, unit="ns")
            self.pads.drive(CLK, 0)
            await Timer(self.half, unit="ns")
            self.pads.drive(CLK, None)
            await Timer(self.half - 15 * US, unit="ns")
        self.pads.drive(DATA, None)
        return True

    async def take(self):
        bits = []
        self.receiving = True
        for _ in range(10):
            self.pads.drive(CLK, 0)
            await Timer(self.half, unit="ns")
            self.pads.drive(CLK, None)
            await Timer(self.half, unit="ns")
            bits.append(self.pads.level[DATA])     # read at the end of the high half
        self.receiving = False
        value = sum(b << i for i, b in enumerate(bits[:8]))
        if sum(bits[:9]) % 2 != 1:
            self.bad.append("wrong parity from the host")
        if not bits[9]:
            self.bad.append("no stop bit from the host")
        self.commands.append(value)
        if self.accept:
            self.pads.drive(DATA, 0)
        await Timer(10 * US, unit="ns")
        await self.pulse()
        self.pads.drive(DATA, None)
        self.queue += self.answer.get(value, [0xFA])

    def check(self):
        assert not self.bad, self.bad[0]
        assert not self.pads.fights


class Ps2:
    """Host software."""

    def __init__(self, client):
        self.client, self.keys = client, []

    def pair(self):
        low, tag = get(self.client, 1, 2)
        if tag == 0x80:
            return "sent", low
        value = (tag << 8) | low
        data, parity, stop = reverse((value >> 2) & 255), (value >> 1) & 1, value & 1
        assert not value >> 10 and stop, "framing"
        assert (data.bit_count() + parity) % 2, "parity"
        return "key", data

    def key(self):
        kind, value = self.pair()
        assert kind == "key"
        return value

    def send(self, byte):
        bits = [(byte >> i) & 1 for i in range(8)] + [1 ^ byte.bit_count() & 1, 1]
        parts = [int("".join(map(str, bits[i:i + 5])), 2) << 3 for i in (0, 5)]
        put(self.client, 1, [parts[0] | 4, parts[1]])
        while True:              # a key may have been on its way already
            kind, value = self.pair()
            if kind == "sent":
                return value & 1
            self.keys.append(value)


@cocotb.test(timeout_time=100, timeout_unit="ms")
async def keyboard(dut):
    pads, client = await boot(dut)
    device, ps2 = Keyboard(pads), Ps2(client)
    cocotb.start_soon(device.run())

    @bridge
    def software():
        load(client, 1, program("ps2_host"), 1, PERIOD, first=True)
        device.queue += [0x1C, 0xF0, 0x1C]
        assert [ps2.key() for _ in range(3)] == [0x1C, 0xF0, 0x1C]
        for command in (0xED, 0x07):
            assert ps2.send(command) == 0 and ps2.key() == 0xFA
        # A command given while a key is arriving: neither may be lost.
        device.queue += [0x5A, 0x29]
        while device.queue[0] == 0x5A:
            client.basic_status(1)
        assert ps2.send(0xF4) == 0
        while len(ps2.keys) < 3:
            ps2.keys.append(ps2.key())
        assert sorted(ps2.keys) == [0x29, 0x5A, 0xFA], ps2.keys
        healthy(client, 1)

    @bridge
    def catch_up():
        waiting = len(device.queue)
        return waiting, [ps2.key() for _ in range(18)]
    await software()
    assert device.commands == [0xED, 0x07, 0xF4], device.commands
    # Eighteen keys with nobody reading: sixteen fit in short queues, and the rest must wait in the keyboard.
    device.queue += list(range(0x10, 0x22))
    await Timer(25, unit="ms")
    waiting, keys = await catch_up()
    assert (waiting >= 1) == (os.environ.get("SHORT_QUEUES") == "1") and keys == list(range(0x10, 0x22)), (waiting, keys)
    # Interference on the clock must not start a frame.
    pads.drive(CLK, 0)
    await Timer(2, unit="us")
    pads.drive(CLK, None)
    await Timer(100, unit="us")
    device.queue.append(0x76)
    assert await bridge(ps2.key)() == 0x76
    # A keyboard unplugged part way through a byte, then plugged in again.
    for bits in (1, 5, 10):
        device.queue.append((0x33, bits))
        await Timer(2, unit="ms")
        device.queue.append(0x40 + bits)
        assert await bridge(ps2.key)() == 0x40 + bits
    assert (await bridge(client.queues)(1))["rx_count"] == 0
    device.check()
    cocotb.log.info(f"shortest hold of the clock {device.shortest_hold:.1f} us; {device.aborted} frames given way")


@cocotb.test(timeout_time=100, timeout_unit="ms")
async def mistakes_are_noticed(dut):
    pads, client = await boot(dut)
    device, ps2 = Keyboard(pads), Ps2(client)
    cocotb.start_soon(device.run())
    good = program("ps2_host")

    @bridge
    def send(tag, text):
        load(client, 1, text, tag, PERIOD, first=tag == 1)
        while client.queues(1)["rx_count"]:
            client.get_byte(1)
        return ps2.send(0xED)
    await send(1, mutate(good, "QUALIFY 1, 0, 22", "QUALIFY 1, 0, 16"))
    fails(device.check, "asked for the bus")
    await Timer(2, unit="ms")          # let the answer to the command pass
    device.bad = []
    await send(2, mutate(good, "QUALIFY 1, 0, 1         ; data", "QUALIFY 1, 1, 3 ; data"))
    fails(device.check, "while the clock was high")
    await Timer(2, unit="ms")
    device.bad, device.accept = [], False
    # Without a time limit, the start of the next byte would complete the lost one.
    await send(3, mutate(good, "WAITPINT 1, 0", "WAITPIN 1, 0"))
    await Timer(2, unit="ms")
    drain = bridge(lambda: [client.get_byte(1) for _ in range(client.queues(1)["rx_count"])])
    await drain()
    frames = []
    for text in (None, good):
        if text:
            await bridge(load)(client, 1, text, 4, PERIOD)
        device.queue.append((0x33, 5))
        await Timer(2, unit="ms")
        device.queue.append(0x45)
        await Timer(3, unit="ms")
        frames.append(await drain())
    assert len(frames[1]) == 2 and frames[0] != frames[1], f"the missing time limit was not noticed: {frames}"
    assert await send(5, good) == 1, "a refused byte was reported as accepted"
