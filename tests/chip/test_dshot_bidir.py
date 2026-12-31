"""Bidirectional DShot600 against a speed controller written from brushlesswhoop.com "DShot and Bidirectional
DShot": line inverted and idle high, frame checksum inverted, reply 30 us after the frame at 5/4 of the bit rate
(750 kbit/s), 16 bits as four 5-bit GCR codes, sent as 21 line bits where each 1 is a change of level.
The reply's own checksum is inverted here, as in Betaflight's decoder. That page says it is not.
"""
import os

os.environ.setdefault("USB_CLOCK_HZ", "60000000")
from surprise import Timer, boot, bridge, cocotb, fails, healthy, mutate, now, program, put  # noqa: E402
from proto_asm import make_images  # noqa: E402
import dshot  # noqa: E402

WIRE = 0
BIT, ONE, ZERO, ROOM, REPLY = 1667, 1250, 625, 0.05, 1e9 / 750_000
CODES = [0x19, 0x1B, 0x12, 0x13, 0x1D, 0x15, 0x16, 0x17, 0x1A, 0x09, 0x0A, 0x0B, 0x1E, 0x0D, 0x0E, 0x0F]
VALUES = [0x000, 0xFFF, 0x5A5, 0xA5A, 0x123, 0x800, 0x07F, 0xC31, 0x249, 0xEEE, 0x001, 0x9B6]


def reply_levels(value):
    word = value << 4 | ((value ^ (value >> 4) ^ (value >> 8)) & 15) ^ 15
    coded = 0
    for shift in (12, 8, 4, 0):
        coded = coded << 5 | CODES[(word >> shift) & 15]
    levels = [0]
    for n in range(19, -1, -1):
        levels.append(levels[-1] ^ (coded >> n) & 1)
    return levels


class Controller:
    """Reads inverted frames and answers each. `plan` gives (rate error %, delay us) in turn, or None: silent."""

    def __init__(self, pads, plan):
        self.pads, self.plan = pads, plan
        self.frames, self.bad, self.sent, self.pulses = [], [], [], []
        self.fall = self.start = None
        self.replying = False
        pads.listeners.append(self.edge)

    def edge(self, time, pin, level):
        if pin != WIRE or self.replying:
            return
        if not level:
            if self.pulses and time - self.fall > 2 * BIT:
                self.bad.append(f"frame of {len(self.pulses)} bits")
                self.pulses = []
            elif self.pulses and abs(time - self.fall - BIT) > ROOM * BIT:
                self.bad.append(f"bit period {time - self.fall:.0f} ns")
            self.fall = time
            if not self.pulses:
                self.start = time
            return
        if self.fall is None:
            return
        low = time - self.fall
        bit = int(low > (ONE + ZERO) / 2)
        if abs(low - (ONE if bit else ZERO)) > ROOM * (ONE if bit else ZERO):
            self.bad.append(f"low {low:.0f} ns")
        self.pulses.append(bit)
        if len(self.pulses) == 16:
            word = int("".join(map(str, self.pulses)), 2)
            self.pulses = []
            value = word >> 4
            if ((value ^ (value >> 4) ^ (value >> 8)) & 15) ^ 15 != word & 15:
                self.bad.append(f"checksum of {word:04x}")
            self.frames.append((self.start, value >> 1, value & 1))
            turn = self.plan[len(self.frames) % len(self.plan)] if self.plan else None
            if turn:
                cocotb.start_soon(self.reply(self.start + 16 * BIT, *turn))

    async def reply(self, end, error, delay):
        await Timer(round(end + delay * 1000 - now()), unit="ns")
        value = VALUES[len(self.sent) % len(VALUES)]
        self.replying = True
        for level in reply_levels(value):
            if self.pads.chip_drives(WIRE):
                self.bad.append("the chip drove the wire during a reply")
            self.pads.drive(WIRE, level)
            await Timer(round(REPLY * (1 + error / 100)), unit="ns")
        self.pads.drive(WIRE, None)
        await Timer(100, unit="ns")
        self.replying = False
        self.sent.append((value, error, delay))

    def check(self):
        assert not self.bad, self.bad[0]


def load(client, text, tag, first=False):
    if first:
        client.control(0)
    bank = int(not client.status(0)["bank"])
    settings = dict(dshot.SETTINGS)
    client.start(make_images(text, 58, 0, bank, tag, settings.pop("period"), **settings), max_tries=2000)


async def start(dut, plan, text=None):
    pads, client = await boot(dut)
    esc = Controller(pads, plan)

    @bridge
    def host():
        load(client, text or program("dshot600_bidir"), 1, first=True)
    await host()
    return pads, client, esc


async def send(client, throttle):
    await bridge(put)(client, 0, dshot.message(throttle, bidir=True))


async def fly(client, throttles, got=None, gap=250):
    """A flight controller's loop: a frame each turn, and the reply if one has arrived."""
    @bridge
    def take():
        if client.queues(0)["rx_count"] >= 14:
            data = client.get_bytes(0, 14)
            if got is not None:
                got.append(dshot.decode_reply(data))
    for throttle in throttles:
        await send(client, throttle)
        await Timer(gap, unit="us")
        await take()


def decoded(got):
    """Every reply read must be one the controller sent, in order."""
    assert got and None not in got, f"reply not decoded: {got}"
    wanted = iter(VALUES * 8)
    assert all(value in wanted for value in got), f"wrong reply: {[hex(v) for v in got]}"


@cocotb.test()
async def reads_replies(dut):
    """One frame for each message, its reply read back; then the host stops."""
    pads, client, esc = await start(dut, [(0, 30)])
    wanted = [0, 48, 2047, 1046, 1365, 682, 5, 300, 301, 302, 303, 304]
    got = []
    await fly(client, wanted, got)
    esc.check()
    assert [f[1] for f in esc.frames] == wanted, f"wrong frames: {[f[1] for f in esc.frames]}"
    decoded(got)
    assert got == VALUES[:len(got)] and len(got) == len(wanted), f"replies missed: {len(got)}"
    assert not pads.fights, "two drivers on the wire"
    await Timer(3000, unit="us")
    assert len(esc.frames) == len(wanted), "frames went on without the host"
    dut._log.info(f"{len(got)} replies right")
    await bridge(healthy)(client, 0)


@cocotb.test()
async def reads_replies_within_tolerance(dut):
    """Controller clock 10% off and the delay from 20 to 45 us, a different pair each frame."""
    plan = [(-10, 30), (10, 30), (-5, 20), (5, 45), (0, 25), (-10, 45), (10, 20), (0, 35)]
    pads, client, esc = await start(dut, plan)
    got = []
    await fly(client, [100] * (2 * len(plan)), got)
    esc.check()
    decoded(got)
    assert got == (VALUES * 2)[:2 * len(plan)], f"replies missed: {[hex(v) for v in got]}"
    assert not pads.fights


@cocotb.test()
async def silent_or_late_controller(dut):
    """No reply, then one far too late: the frames go on, nothing is stored, and good replies work again."""
    pads, client, esc = await start(dut, None)
    got = []
    await fly(client, [100] * 4, got)
    esc.check()
    assert len(esc.frames) == 4 and not got, "no frames, or a reply that never came"
    esc.plan = [(0, 60)]
    await fly(client, [101] * 4, got, gap=400)
    esc.check()
    assert len(esc.frames) == 8 and esc.sent and not got, "a late reply was taken"
    esc.plan = [(0, 30)]
    await fly(client, [102] * 3, got)
    assert len(got) == 3 and None not in got, f"no good reply afterwards: {got}"
    await bridge(healthy)(client, 0)


@cocotb.test()
async def swaps_live(dut):
    pads, client, esc = await start(dut, [(0, 30)])
    got = []
    await fly(client, [200] * 3, got)
    await bridge(load)(client, program("dshot600_bidir"), 2)
    await fly(client, [201] * 3, got)
    esc.check()
    assert [f[1] for f in esc.frames] == [200] * 3 + [201] * 3, "a frame lost or repeated across the swap"
    decoded(got)
    assert len(got) == 6 and not pads.fights
    await bridge(healthy)(client, 0)


@cocotb.test()
@cocotb.parametrize(fault=["hold", "slow_bit", "short_group"])
async def mistakes_are_noticed(dut, fault):
    old, new, reason = {
        "hold": ("PIN 1, 1, 0             ;", "NOP                     ;", "drove the wire"),
        "slow_bit": ("QUALIFY 0, 1, 1\n", "QUALIFY 0, 1, 2\n", "bit period"),
        "short_group": ("got:    STOP\n        RXFER 16", "got:    STOP\n        RXFER 9", "reply not decoded")}[fault]
    pads, client, esc = await start(dut, [(0, 30)], mutate(program("dshot600_bidir"), old, new))
    got = []
    await fly(client, [400] * 3, got)
    fails(decoded if fault == "short_group" else esc.check, reason, *([got] if fault == "short_group" else []))
