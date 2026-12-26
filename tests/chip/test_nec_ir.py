"""NEC infrared: channel 1 sends to a model receiver while channel 0 hears a model remote."""
from surprise import (Timer, bridge, boot, cocotb, fails, get, healthy, load, mutate, program, put, reverse)

INPUT, LED = 0, 4
TX_PERIOD, RX_PERIOD = 173, 1125
UNIT = 562.5    # microseconds


def frame(address, command):
    return [address, address ^ 255, command, command ^ 255]


class Receiver:
    """Turns the LED's carrier into marks and spaces and decodes them by length."""

    def __init__(self, pads):
        self.pads = pads

    def bursts(self):
        """(start, end, cycles) in microseconds; also checks every carrier cycle."""
        edges = [(t / 1000, level) for t, level in self.pads.edges(LED)]
        while edges and not edges[0][1]:
            edges.pop(0)
        pulses = [(edges[i][0], edges[i + 1][0]) for i in range(0, len(edges) - 1, 2)]
        out = []
        self.periods = []
        for rise, fall in pulses:
            assert 0.25 <= (fall - rise) / 26.3 <= 0.5, f"carrier duty: high for {fall - rise:.2f} us"
            if out and rise - out[-1][3] < 40:
                self.periods.append(rise - out[-1][3])
                out[-1][1:] = [fall, out[-1][2] + 1, rise]
            else:
                out.append([rise, fall, 1, rise])
        # The middle of the leader has one cycle 0.2 us long, where the program loops again.
        assert all(abs(1000 / p - 38) < 0.76 for p in self.periods), "a cycle is not 38 kHz within 2%"
        average = 1000 * len(self.periods) / sum(self.periods)
        assert abs(average - 38) < 0.38, f"carrier is {average:.2f} kHz, not 38 within 1%"
        # A mark lasts until the end of its last whole carrier cycle.
        return [(a, d + 26.3, n) for a, _, n, d in out]

    def decode(self, tolerance=0.05):
        self.error = 0

        def close(value, units):
            wanted = units * UNIT
            error = abs(value - wanted) / wanted
            if error <= tolerance:
                self.error = max(self.error, error)
            return error <= tolerance
        marks, frames = self.bursts(), []
        i = 0
        while i < len(marks):
            assert close(marks[i][1] - marks[i][0], 16), f"leader of {marks[i][1] - marks[i][0]:.0f} us"
            space = marks[i + 1][0] - marks[i][1]
            i += 1
            if close(space, 4):
                frames.append("repeat")
                i += 1
                continue
            assert close(space, 8), f"leader space of {space:.0f} us"
            bits = []
            for _ in range(32):
                assert close(marks[i][1] - marks[i][0], 1), f"bit mark of {marks[i][1] - marks[i][0]:.0f} us"
                space = marks[i + 1][0] - marks[i][1]
                assert close(space, 1) or close(space, 3), f"bit space of {space:.0f} us"
                bits.append(int(space > 2 * UNIT))
                i += 1
            assert close(marks[i][1] - marks[i][0], 1), "stop mark"
            i += 1
            frames.append([sum(b << k for k, b in enumerate(bits[n:n + 8])) for n in range(0, 32, 8)])
        return frames


async def remote(pads, data, scale=1.0, stretch=0, leader=16, bits=None):
    """What a demodulator gives: scale is the remote's clock, stretch lengthens each mark."""
    async def pulse(level, units):
        extra = -stretch if level else stretch
        pads.drive(INPUT, level)
        await Timer(round((units * UNIT * scale + extra) * 1000), unit="ns")
    await pulse(0, leader)
    if data is None:
        await pulse(1, 4)
    else:
        await pulse(1, 8)
        for n, byte in enumerate(data):
            for i in range(8):
                if bits == 8 * n + i:
                    pads.drive(INPUT, 1)
                    return
                await pulse(0, 1)
                await pulse(1, 3 if (byte >> i) & 1 else 1)
    await pulse(0, 1)
    pads.drive(INPUT, 1)


@cocotb.test(timeout_time=200, timeout_unit="ms")
async def both_directions(dut):
    pads, client = await boot(dut)
    pads.pull[LED] = 0
    receiver = Receiver(pads)
    sent, heard = frame(0x5A, 0x16), frame(0x81, 0xE4)

    @bridge
    def start():
        load(client, 0, program("nec_ir_rx"), 1, RX_PERIOD, first=True)
        load(client, 1, program("nec_ir_tx"), 1, TX_PERIOD, first=True)
        put(client, 1, [4] + sent)
        healthy(client, 0)
        healthy(client, 1)

    @bridge
    def results(channel, count):
        healthy(client, channel)
        return get(client, channel, count, polls=2)
    await start()
    # Interference shorter than a leader, then a slow remote behind a stretching demodulator.
    pads.drive(INPUT, 0)
    await Timer(2, unit="ms")
    pads.drive(INPUT, 1)
    await Timer(1, unit="ms")
    await remote(pads, heard, scale=1.05, stretch=100)
    await Timer(1, unit="ms")
    got = await results(0, 5)
    assert got[0] == 1 and [reverse(b) for b in got[:0:-1]] == heard, got
    assert await results(1, 1) == [0]
    assert receiver.decode() == [sent], receiver.decode()
    await bridge(put)(client, 1, [0])
    await remote(pads, None, scale=0.95, stretch=-50)
    await Timer(1, unit="ms")
    assert await results(0, 1) == [0]
    assert await results(1, 1) == [0]
    assert receiver.decode() == [sent, "repeat"]
    cocotb.log.info(f"carrier {1000 / (sum(receiver.periods) / len(receiver.periods)):.2f} kHz, "
                    f"worst length error {100 * receiver.error:.1f}%")


@cocotb.test(timeout_time=200, timeout_unit="ms")
async def mistakes_are_noticed(dut):
    """Shorter programs, to keep the run short: one byte received and repeat codes sent."""
    pads, client = await boot(dut)
    pads.pull[LED] = 0
    receiver = Receiver(pads)
    short = mutate(program("nec_ir_rx"), "SETLOOP 32", "SETLOOP 8")
    late = mutate(short, "RXFER 15", "RXFER 32")

    @bridge
    def start(tag, rx, tx, period):
        load(client, 0, rx, tag, RX_PERIOD, first=tag == 1)
        load(client, 1, tx, tag, period, first=tag == 1)
        put(client, 1, [0])
    drain = bridge(lambda: [client.get_byte(0) for _ in range(client.queues(0)["rx_count"])])
    good = program("nec_ir_tx")
    await start(1, short, mutate(good, "SETLOOP 171", "SETLOOP 150"), TX_PERIOD)
    await remote(pads, [0xA6])
    await Timer(1, unit="ms")
    # The short program's byte is the first one pushed; it also shows the short form works.
    assert reverse((await drain())[1]) == 0xA6
    fails(receiver.decode, "leader of")
    pads.log.clear()
    await remote(pads, [0xA6], leader=11)      # not long enough to be a leader
    await Timer(1, unit="ms")
    assert await drain() == [], "took a short leader"
    await start(2, late, good, TX_PERIOD + 10)
    await remote(pads, [0xA6])
    await Timer(1, unit="ms")
    data = await drain()
    assert len(data) < 2 or reverse(data[1]) != 0xA6, "late sampling was not noticed"
    fails(receiver.decode, "not 38")


@cocotb.test(timeout_time=60, timeout_unit="ms")
async def cut_off_frame(dut):
    """Everything runs four times faster than NEC here, only to keep the test short."""
    pads, client = await boot(dut)
    short = mutate(program("nec_ir_rx"), "SETLOOP 32", "SETLOOP 8")
    drain = bridge(lambda: [client.get_byte(0) for _ in range(client.queues(0)["rx_count"])])

    async def lose_one_then_hear(tag, text):
        await bridge(load)(client, 0, text, tag, RX_PERIOD // 4, first=tag == 1)
        for bits in (0, 5):
            await remote(pads, [0x35], scale=0.25, bits=bits)
            await Timer(1, unit="ms")
            part = await drain()
            assert not part or tag > 1, f"part of a frame reached the host: {part}"
            await remote(pads, [0xC5], scale=0.25)
            await Timer(300, unit="us")
            data = await drain()
            if len(data) < 2 or reverse(data[1]) != 0xC5:
                return False
        return True
    assert await lose_one_then_hear(1, short)
    assert not await lose_one_then_hear(2, mutate(short, "WAITPINT 0, 0", "WAITPIN 0, 0")), \
        "a missing time limit was not noticed"
