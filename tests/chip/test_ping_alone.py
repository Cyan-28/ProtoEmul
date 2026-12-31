"""The chip answers ARP and ping by itself, at its pins at 60 MHz: the host is silent once the programs run.

The computer that asks is the one of test_network.py, built from the RFCs and sharing no code with the programs.
"""
import random
import struct

import cocotb
from cocotb.task import bridge
from cocotb.triggers import Timer
from cocotb.utils import get_sim_time

import test_network as pc
from test_network import CHIP, CHIP_IP, PC, PC_IP, arp_request, chip, ping, read_reply, record, wire
import ping_alone
from proto_asm import make_images

ARP_REPLY = (PC + CHIP + struct.pack(">HHHBBH", 0x0806, 1, 0x0800, 6, 4, 2) + CHIP + CHIP_IP + PC + PC_IP).ljust(60, b"\0")


def images(channel, bank, tag, change=lambda text: text):
    return make_images(change(ping_alone.programs(CHIP, CHIP_IP)[channel]), 56, channel, bank, tag, ping_alone.PERIOD)


class Bench:
    async def start(self, dut, change=(lambda text: text,) * 2):
        chip.CLOCK_PS, chip.loopback = wire.CLOCK_PS, wire.no_loopback
        random.seed(1)
        _, self.client = await chip.boot(dut)
        dut.uio_in.value = 0xF8
        self.dut, self.bursts, self.times, self.spi = dut, [], [], 0
        cocotb.start_soon(record(dut, self.bursts, self.times, first=4))

        @bridge
        def prepare():
            for channel in (0, 1):
                self.client.control(channel)
            ping_alone.setup(self.client, CHIP, CHIP_IP)
            for channel in (1, 0):
                self.client.start(images(channel, 1, channel + 1, change[channel]))
        await prepare()
        cocotb.start_soon(self.count_spi())
        return self

    async def count_spi(self):
        while True:
            await self.dut.ui_in.value_change
            if not int(self.dut.ui_in.value) & 1:
                self.spi += 1

    async def ask(self, frame, had, **how):
        """Send a frame; return the answer and the microseconds from the request's last bit to the answer's first."""
        await wire.transmit(self.dut, frame, **how)
        ended = get_sim_time("ns") - 10_000 - 300       # transmit() ends with these
        reply = await pc.next_answer(self.bursts, had, 5)
        begun = [begin for burst, (begin, _) in zip(self.bursts, self.times) if len(burst) > 1][-1]
        return reply, (begun - ended) / 1000

    async def finish(self, spi=0):
        assert self.spi == spi, "the host was needed"

        @bridge
        def look():
            return [(self.client.basic_status(c), self.client.queues(c)) for c in (0, 1)]
        for status, queues in await look():
            assert not status["sequencer_fault"] and not status["error"] and not queues["line_underrun"], (status, queues)
            assert not queues["rx_count"] and not queues["tx_used"], queues


def message_with_check(low, high):
    """Ping data that puts the message's check between two values."""
    while True:
        data = random.randbytes(32)
        check = int.from_bytes(ping(1, data)[36:38], "big")
        if low <= check <= high:
            return data


@cocotb.test(timeout_time=60, timeout_unit="ms")
@cocotb.parametrize(size=[32, 56, 1472])
async def answers_alone(dut, size):
    bench = await Bench().start(dut)
    reply, wait = await bench.ask(arp_request(CHIP_IP), 0, ppm=100)
    assert reply == ARP_REPLY, reply.hex()
    waits = [wait]
    for number in range(1, 3 if size > 1000 else 6):
        data = random.randbytes(size)
        reply, wait = await bench.ask(ping(number, data), number, ppm=random.choice((-100, 100)))
        read_reply(reply, number, data)
        waits.append(wait)
    dut._log.info(f"WAITS us {[round(w, 2) for w in waits]}")
    assert 9.6 <= min(waits) and max(waits) < 20, waits
    await bench.finish()


@cocotb.test(timeout_time=60, timeout_unit="ms")
async def the_check_carries(dut):
    """The reply's check is the request's plus 0x0800, wrapping round."""
    bench = await Bench().start(dut)
    had = 0
    for low, high in ((0x0000, 0x07FF), (0xF700, 0xF7FF), (0xF800, 0xF8FE), (0xFF00, 0xFFFE)):
        data = message_with_check(low, high)
        read_reply((await bench.ask(ping(1, data), had))[0], 1, data)
        had += 1
    # The one case that the program gives up on, and it must do so cleanly.
    while True:
        data = random.randbytes(32)
        check = int.from_bytes(ping(1, data)[36:38], "big")
        if check >= 0xF800 and check & 255 == 255:
            break
    await wire.transmit(dut, ping(1, data))
    await Timer(1, unit="ms")
    assert len(pc.answers(bench.bursts)) == had
    read_reply((await bench.ask(ping(2, data), had))[0], 2, data)
    await bench.finish()


@cocotb.test(timeout_time=60, timeout_unit="ms")
async def answers_only_what_it_should(dut):
    bench = await Bench().start(dut)
    data = random.randbytes(56)
    good = ping(1, data)
    arp = arp_request(CHIP_IP)
    for frame, more in (
            (arp_request(bytes([192, 168, 1, 78])), {}), (arp_request(bytes([192, 169, 1, 77])), {}),
            (arp_request(bytes([193, 168, 1, 77])), {}),
            (arp[:21] + b"\x02" + arp[22:], {}),                             # somebody's ARP reply
            (bytes.fromhex("020000001234") + good[6:], {}),
            (good[:12] + b"\x86\xdd" + good[14:], {}), (good[:12] + b"\x81\x00" + good[14:], {}),    # IPv6, VLAN
            (ping(1, data, to=bytes([192, 168, 1, 78])), {}), (ping(1, data, to=bytes([10, 168, 1, 77])), {}),
            (ping(1, data, protocol=17), {}), (ping(1, data, flags=0x2000), {}), (ping(1, data, flags=0x0001), {}),
            (good[:34] + b"\x00" + good[35:], {}),                           # an echo reply
            (good, {"flip": 64 + 8 * 40}), (good, {"bits": 64 + 8 * 50}), (good, {"bits": 64 + 8 * 9})):
        await wire.transmit(dut, frame, **more)
    await Timer(1, unit="ms")
    assert not pc.answers(bench.bursts)
    # Several at once, a normal gap apart: it hears while it sends.
    several = [random.randbytes(18) for _ in range(6)]
    for number, data in enumerate(several):
        await wire.transmit(dut, ping(number, data))
    await Timer(1, unit="ms")
    got = pc.answers(bench.bursts)
    assert len(got) == 6, len(got)
    for number, data in enumerate(several):
        read_reply(got[number], number, data)
    await bench.finish()


@cocotb.test(timeout_time=60, timeout_unit="ms")
@cocotb.parametrize(channel=[0, 1])
async def replaced_while_it_answers(dut, channel):
    """Pings keep coming while the host replaces one of the programs. Every answer is right, and it goes on after.

    Replacing the sender loses nothing: the answers wait in its queue. The receiver needs both halves to answer
    a ping, so it lets those go that arrive while they are loaded.
    """
    bench = await Bench().start(dut)
    done = []

    @bridge
    def replace():
        bench.client.start(images(channel, 0, 9))

    async def swap():
        await replace()
        done.append(True)
    cocotb.start_soon(swap())
    number, after = 0, 0
    while after < 3:
        number += 1
        after += bool(done)
        await wire.transmit(dut, ping(number, bytes([number % 256]) * 32))
        await Timer(150, unit="us")
    await Timer(1500, unit="us")
    got = pc.answers(bench.bursts)
    seen = [int.from_bytes(frame[40:42], "big") for frame in got]
    for frame, at in zip(got, seen):
        read_reply(frame, at, bytes([at % 256]) * 32)
    dut._log.info(f"ANSWERED {len(got)} of {number}")
    wanted = range(1, number + 1) if channel else [1, number - 2, number - 1, number]
    assert seen == sorted(set(seen)) and set(wanted) <= set(seen), (seen, number)
    await bench.finish(bench.spi)


@cocotb.test(timeout_time=60, timeout_unit="ms")
@cocotb.parametrize(fault=["check", "address", "length"])
async def mistakes_are_noticed(dut, fault):
    channel, right, wrong = {"check": (0, "ADDI 8", "ADDI 7"), "address": (1, "LPUT 2\n", "LPUT 3\n"),
                             "length": (1, "LOOP a\n", "NOP\n")}[fault]
    change = [lambda text: text] * 2

    def spoil(text):
        assert right in text.replace(" \n", "\n") or right.strip() in text, fault
        return text.replace(right.strip(), wrong.strip(), 1)
    change[channel] = spoil
    bench = await Bench().start(dut, change)
    data = random.randbytes(32)
    try:
        reply, _ = await bench.ask(ping(1, data), 0)
        read_reply(reply, 1, data)
    except AssertionError as noticed:
        dut._log.info(f"NOTICED {str(noticed)[:80]}")
    else:
        raise AssertionError("the computer accepted a wrong reply")
