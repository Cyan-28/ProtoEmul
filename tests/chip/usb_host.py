"""A low-speed or full-speed USB host on two wires, written from the USB 1.1 rules.

It shares no code with the RTL or the device's host-side software.
"""
import logging
import random

from cocotb.triggers import Timer
from cocotb.utils import get_sim_time

log = logging.getLogger("cocotb.usb")
RATE = {False: 1.5e6, True: 12e6}  # by full_speed
OUT, IN, SETUP, DATA0, DATA1, SOF = 0xE1, 0x69, 0x2D, 0xC3, 0x4B, 0xA5
ACK, NAK, STALL = 0xD2, 0x5A, 0x1E


def crc16(data):
    crc = 0xFFFF
    for byte in data:
        for i in range(8):
            crc = (crc >> 1) ^ (0xA001 if (crc ^ (byte >> i)) & 1 else 0)
    return (crc ^ 0xFFFF).to_bytes(2, "little")


def crc5(value):
    crc = 0x1F
    for bit in range(11):
        crc = (crc >> 1) ^ (0x14 if (crc ^ (value >> bit)) & 1 else 0)
    return crc ^ 0x1F


class UsbHost:
    def __init__(self, bus, rate_error=0.0, jitter_ps=0, seed=1, full_speed=False):
        """bus.drive(None or (dp, dm)) and bus.sample() -> (dp, dm, device_drives)."""
        self.bus, self.bit, self.jitter = bus, 1e12 / RATE[full_speed] * (1 + rate_error), jitter_ps
        self.full_speed, self.frame = full_speed, 0
        self.rng, self.address, self.turnaround = random.Random(seed), 0, []
        self.naks, self.kept_alive = 0, 0.0

    # Below, pairs are written as low speed sends them. Full speed swaps the two wires.
    def drive(self, pair):
        self.bus.drive(pair[::-1] if pair and self.full_speed else pair)

    def sample(self):
        dp, dm, driven = self.bus.sample()
        return (dm, dp, driven) if self.full_speed else (dp, dm, driven)

    async def bits(self, count):
        await Timer(round(count * self.bit), unit="ps")

    async def send(self, raw, flip=None):
        """flip inverts the wire for one bit cell, counted from the sync."""
        level, ones, cells = 0, 0, []
        for bit in [(b >> i) & 1 for b in b"\x80" + bytes(raw) for i in range(8)]:
            level ^= not bit
            cells.append(level)
            ones = ones + 1 if bit else 0
            if ones == 6:
                level, ones = level ^ 1, 0
                cells.append(level)
        if flip is not None:
            cells[flip] ^= 1
        due = get_sim_time("ps")
        for pair in [(c, 1 - c) for c in cells] + [(0, 0), (0, 0), (0, 1)]:
            self.drive(pair)
            due += self.bit
            now = get_sim_time("ps")
            await Timer(max(1000, round(due + self.rng.uniform(-self.jitter, self.jitter) - now)), unit="ps")
        self.drive(None)
        self.sent_at = get_sim_time("ps") - self.bit  # J began here: end of packet

    async def receive(self):
        """The device's packet as bytes, or None after 18 silent bit times."""
        step = self.bit / 16
        for _ in range(18 * 16):
            dp, dm, driven = self.sample()
            if driven and dp:
                break
            await Timer(round(step), unit="ps")
        else:
            return None
        gap = (get_sim_time("ps") - self.sent_at) / self.bit
        self.turnaround.append(gap)
        level, ones, bits, since, last = 0, 0, [], 0.0, 1
        while True:
            # Sample mid-cell and re-centre on each edge, as a receiver does.
            await Timer(round(step), unit="ps")
            dp, dm, driven = self.sample()
            since += 1 / 16
            if (dp, dm) == (0, 0):
                break
            assert dp != dm and driven, "both wires high, or the device let go mid-packet"
            if dp != last:
                last, since = dp, 0.0
            while since >= 0.5:
                since -= 1
                bit = int(dp == level)
                level = dp
                if ones == 6:
                    assert bit == 0, "missing stuffed bit"
                    ones = 0
                    continue
                ones = ones + 1 if bit else 0
                bits.append(bit)
            assert len(bits) < 200, "packet never ends"
        zero_from = get_sim_time("ps")
        while self.sample()[:2] == (0, 0):
            await Timer(round(step), unit="ps")
        width = (get_sim_time("ps") - zero_from) / self.bit
        assert 1.8 < width < 2.2, f"end of packet lasts {width:.2f} bits"
        while self.sample()[2]:
            await Timer(round(step), unit="ps")
        assert len(bits) % 8 == 0, f"{len(bits)} bits"
        data = bytes(sum(b << i for i, b in enumerate(bits[n:n + 8])) for n in range(0, len(bits), 8))
        assert data[0] == 0x80, f"bad sync {data.hex()}"
        assert 2 <= gap <= (6.5 if self.full_speed else 7.5), f"device answered after {gap:.2f} bit times"
        self.sent_at = get_sim_time("ps")
        return data[1:]

    async def reset(self, bits=40):
        """Shorter than the real 10 ms, to keep simulation quick."""
        self.drive((0, 0))
        await self.bits(bits)
        self.drive(None)
        self.address = 0
        await self.bits(20)

    async def keep_alive(self):
        """Every millisecond: a bare end of packet at low speed, a frame number at full speed."""
        if get_sim_time("ps") - self.kept_alive < 1e9:
            return
        self.kept_alive = get_sim_time("ps")
        if self.full_speed:
            await self.send(bytes([SOF]) + (self.frame | (crc5(self.frame) << 11)).to_bytes(2, "little"))
            self.frame = (self.frame + 1) % 2048
            await self.bits(2)
            return
        self.drive((0, 0))
        await self.bits(2)
        self.drive((0, 1))
        await self.bits(1)
        self.drive(None)
        await self.bits(4)

    async def token(self, pid, address=None, endpoint=0):
        await self.keep_alive()
        value = (self.address if address is None else address) | (endpoint << 7)
        await self.send(bytes([pid]) + (value | (crc5(value) << 11)).to_bytes(2, "little"))
        if pid != IN:                   # after IN the device may answer from two bits on
            await self.bits(2)

    async def give(self, pid, toggle, data, attempts=4000, flip_first=None):
        # Real host controllers give up after three unanswered tries. OUT may be
        # refused with NAK for as long as the device likes.
        silent = 0
        for attempt in range(attempts):
            assert silent < 3, "three unanswered tries: a real host gives up here"
            log.info(f"{pid:02x} {toggle:02x} {data.hex()} attempt {attempt}")
            await self.token(pid)
            await self.send(bytes([toggle]) + data + crc16(data), flip=flip_first if attempt == 0 else None)
            answer = await self.receive()
            if attempt == 0 and flip_first is not None:
                assert answer is None, "a damaged packet must get no answer"
            elif answer == bytes([ACK]):
                await self.bits(4)
                return
            else:
                assert answer is None or (answer == bytes([NAK]) and pid != SETUP), answer
                self.naks += answer is not None
            silent += answer is None
            await self.bits(20)
        raise AssertionError("device never accepted the packet")

    async def take(self, toggle, attempts=4000, lose_first_ack=False, endpoint=0):
        silent = 0
        for _ in range(attempts):
            await self.token(IN, endpoint=endpoint)
            answer = await self.receive()
            silent = silent + 1 if answer is None else 0
            assert silent < 3, "three unanswered tries: a real host gives up here"
            if answer is None or answer == bytes([NAK]):
                self.naks += answer is not None
                await self.bits(20)
                continue
            assert answer[0] == toggle, f"expected {toggle:02x}, got {answer.hex()}"
            assert answer[-2:] == crc16(answer[1:-2]), "bad CRC from the device"
            if lose_first_ack:
                lose_first_ack, first = False, answer
                await self.bits(20)
                assert await self._again(endpoint) == first, "a lost ACK must repeat the same packet"
            await self.bits(2)
            await self.send(bytes([ACK]))
            await self.bits(4)
            return answer[1:-2]
        raise AssertionError(f"device never had data, last answer {answer}")

    async def refused(self, setup, data=b"", lose_first=False):
        """A request the device does not know must end in STALL, not in silence or NAK."""
        await self.give(SETUP, DATA0, setup)
        if data:
            await self.give(OUT, DATA1, data)
        for _ in range(4000):
            await self.token(IN)
            answer = await self.receive()
            await self.bits(20)
            if answer == bytes([STALL]):
                if not lose_first:
                    return
                lose_first = False
            else:
                assert answer == bytes([NAK]), f"expected STALL, got {answer}"
        raise AssertionError("no STALL")

    async def _again(self, endpoint):
        await self.token(IN, endpoint=endpoint)
        return await self.receive()

    async def control_read(self, setup, size=8, **faults):
        await self.give(SETUP, DATA0, setup, flip_first=faults.get("flip_setup"))
        want, data, toggle = int.from_bytes(setup[6:8], "little"), b"", DATA1
        lose = faults.get("lose_ack", False)
        while len(data) < want:
            part = await self.take(toggle, lose_first_ack=lose)
            lose = False
            data += part
            toggle ^= DATA0 ^ DATA1
            if len(part) < size:
                break
        await self.give(OUT, DATA1, b"")
        return data

    async def control_write(self, setup, data=b"", size=8, repeat=False):
        """repeat sends the first data packet twice, as after a lost acknowledgement."""
        await self.give(SETUP, DATA0, setup)
        toggle = DATA1
        for start in range(0, len(data), size):
            for _ in range(2 if repeat and start == 0 else 1):
                await self.give(OUT, toggle, data[start:start + size])
            toggle ^= DATA0 ^ DATA1
        assert await self.take(DATA1) == b"", "status stage must be empty"
