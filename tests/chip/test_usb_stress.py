"""USB receive under a poor line. Every packet the host sends must get its answer at the first try.

The limits are those of USB 2.0 table 7-9 and 7-10 for what a receiver must accept: jitter, both wires
low for a moment at each transition, a short end of packet, and the clock tolerance. Full speed at 60 MHz
also passes with all of them at once; at 48 MHz, and at low speed with a fast host, some packets then need a retry.
STRESS_FIND=1 also reports how far each fault can go before packets are lost.
"""
import os

import test_usb as chip                 # first: it sets the import paths
import cocotb
from cocotb.task import bridge
from cocotb.triggers import Timer
from cocotb.utils import get_sim_time
from usb_firmware import UsbFirmware
from usb_host import ACK, DATA0, IN, NAK, SETUP, UsbHost, crc16

FULL = chip.FULL
#             clock error, jitter of an edge, both low at a transition, shortest end marker; ns
LIMIT = dict(rate=0.0025, jitter=9, skew=14, end=82) if FULL else dict(rate=0.015, jitter=37, skew=210, end=670)


class PoorHost(UsbHost):
    worst, skew, end, wobble = False, 0, None, 0

    async def send(self, raw, flip=None):
        level, ones, cells = 0, 0, []
        for bit in [(b >> i) & 1 for b in b"\x80" + bytes(raw) for i in range(8)]:
            level ^= not bit
            cells.append(level)
            ones = ones + 1 if bit else 0
            if ones == 6:
                level, ones = level ^ 1, 0
                cells.append(level)
        start, last, events = get_sim_time("ps") + 100_000, 0, []
        for n, cell in enumerate(cells):
            if cell != last:
                move = self.rng.choice((-1, 1)) if self.worst else self.rng.uniform(-1, 1)
                at = start + n * self.bit + move * self.wobble * 1000
                if self.skew:               # the falling wire leads, so both are low for a while
                    events.append((at - self.skew * 500, (0, 0)))
                events.append((at + self.skew * 500, (cell, 1 - cell)))
                last = cell
        over = start + len(cells) * self.bit
        events += [(over, (0, 0)), (over + (self.end * 1000 if self.end else 2 * self.bit), (0, 1))]
        for at, pair in events:
            await Timer(max(1, round(at - get_sim_time("ps"))), unit="ps")
            self.drive(pair)
        self.sent_at = get_sim_time("ps")
        await self.bits(1)
        self.drive(None)


@cocotb.test(timeout_time=100, timeout_unit="ms")
async def poor_line(dut):
    pins, client = await chip.boot(dut)

    @bridge
    def start():
        client.control(0)
        client.line_setup(chip.LINE, channel=0)
        chip.load(client, 0, chip.PROGRAM, 1, chip.USB_PERIOD)
        UsbFirmware(client, 0, {0x0100: chip.DEVICE}, clock=chip.seconds)     # sets the address; the test reads the queue itself
    await start()
    drain = bridge(lambda: client.get_bytes(0, client.queues(0)["rx_count"]))
    body = bytes.fromhex("00ff7f8001fe5500")

    async def score(count, rate=0.0, **line):
        usb = PoorHost(pins, rate, full_speed=FULL, seed=7)
        usb.kept_alive = 1e18
        for name, value in line.items():
            setattr(usb, name, value)
        good = 0
        for n in range(count):
            await usb.bits(20 + n % 7 / 7)
            if n % 3:
                await usb.token(IN)
                good += await usb.receive() == bytes([NAK])
            else:
                await usb.token(SETUP)
                await usb.send(bytes([DATA0]) + body + crc16(body))
                answer = await usb.receive()
                await Timer(3, unit="us")
                got = await drain()
                assert not got or body in got, f"damaged data was accepted: {got.hex()}"
                good += answer == bytes([ACK]) and body in got
        return good
    count = 30
    jitter, skew, end, rate = (LIMIT[k] for k in ("jitter", "skew", "end", "rate"))
    cases = {"clean": {}, "every edge at the jitter limit": dict(wobble=jitter, worst=True),
             "both wires low at each edge": dict(skew=skew), "short end of packet": dict(end=end)}
    for sign in (-1, 1):
        cases[f"all at once, clock {100 * sign * rate:+.2f}%"] = dict(rate=sign * rate, wobble=jitter, skew=skew, end=end)
    bad = []
    for name, line in cases.items():
        good = await score(count, **line)
        dut._log.info(f"{name}: {good} of {count}")
        required = "all at once" not in name or (FULL and chip.CLOCK_HZ == 60_000_000)
        bad += [name] if required and good != count else []
    if os.environ.get("STRESS_FIND"):
        for key, scales, more in (("wobble", (1.5, 2, 2.5, 3), dict(worst=True)), ("skew", (1.5, 2, 3), {}),
                                  ("end", (0.8, 0.6, 0.5), {}), ("rate", (2, 4, 8, -2, -4, -8), {})):
            for scale in scales if FULL else ():      # slower than the host model allows would stop it
                value = LIMIT.get(key, jitter) * scale
                dut._log.info(f"limit {key}={value:.4g}: {await score(12, **{key: value}, **more)} of 12")
    assert not bad, bad
