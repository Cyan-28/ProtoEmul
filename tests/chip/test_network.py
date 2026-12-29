"""An ordinary computer finds the chip on 10BASE-T and pings it, at the chip's pins at 60 MHz.

The computer here is built from the RFCs in this file and shares no code with tools/host/network.py.
"""
import binascii
import os
import random
import struct

os.environ["ETH_CLOCK_HZ"] = "60000000"
import cocotb  # noqa: E402
from cocotb.task import bridge  # noqa: E402
from cocotb.triggers import Timer  # noqa: E402

import test_ethernet_duplex as wire  # noqa: E402  (adds tools/host to the path)
import test_usb as chip  # noqa: E402
from test_ethernet import frame_bytes, record  # noqa: E402
import network  # noqa: E402

PC, CHIP = bytes.fromhex("3c7c3f102a51"), bytes.fromhex("02000000c0de")
PC_IP, CHIP_IP = bytes([192, 168, 1, 10]), bytes([192, 168, 1, 77])
PULSE = 508                                    # shortened so that link pulses fall in the test


def ones_sum(data):
    total = sum(struct.unpack(f">{len(data) // 2 + len(data) % 2}H", data + b"\0" * (len(data) % 2)))
    return total % 65535


def arp_request(target, to=b"\xff" * 6):
    return (to + PC + struct.pack(">HHHBBH", 0x0806, 1, 0x0800, 6, 4, 1) + PC + PC_IP + bytes(6) + target).ljust(60, b"\0")


def ip_packet(payload, protocol=1, to=CHIP_IP, flags=0, spoil=0):
    head = struct.pack(">BBHHHBBH4s4s", 0x45, 0, 20 + len(payload), random.randrange(65536), flags, 128, protocol, 0, PC_IP, to)
    check = (65535 - ones_sum(head) + spoil) % 65536
    return head[:10] + check.to_bytes(2, "big") + head[12:] + payload


def ping(number, data, spoil=0, **more):
    message = struct.pack(">BBHHH", 8, 0, 0, 0x0001, number) + data
    message = message[:2] + ((65535 - ones_sum(message) + spoil) % 65536).to_bytes(2, "big") + message[4:]
    return (CHIP + PC + b"\x08\x00" + ip_packet(message, **more)).ljust(60, b"\0")


def read_reply(frame, number, data):
    """Everything a computer checks before it prints "Reply from"."""
    assert frame[:14] == PC + CHIP + b"\x08\x00", frame[:14].hex()
    ip = frame[14:]
    size = int.from_bytes(ip[2:4], "big")
    assert ip[0] == 0x45 and ip[9] == 1 and ip[12:20] == CHIP_IP + PC_IP and ip[8] > 0 and ones_sum(ip[:20]) in (0, 65535)
    message = ip[20:size]
    assert message[:2] == b"\0\0" and ones_sum(message) in (0, 65535)
    assert message[4:] == struct.pack(">HH", 1, number) + data and len(frame) == max(60, 14 + size)


async def start(dut):
    chip.CLOCK_PS, chip.loopback = wire.CLOCK_PS, wire.no_loopback
    random.seed(1)
    pins, client = await chip.boot(dut)
    dut.uio_in.value = 0xF8
    bursts, control = [], {"run": True}
    cocotb.start_soon(record(dut, bursts))
    port = network.EthernetPort(client, 0, CHIP)

    @bridge
    def prepare():
        client.control(0)
        port.setup()
        chip.load(client, 0, network.program(), 1, PULSE)

    @bridge
    def software():
        network.serve(port, network.Station(CHIP, CHIP_IP), lambda: control["run"])
        return client.basic_status(0), client.queues(0)
    await prepare()
    return client, bursts, control, software


def answers(bursts):
    frames = [frame_bytes(b) for b in bursts if len(b) > 1]
    for frame in frames:
        assert frame[:8] == b"\x55" * 7 + b"\xd5" and binascii.crc32(frame[8:-4]).to_bytes(4, "little") == frame[-4:]
    return [frame[8:-4] for frame in frames]


async def next_answer(bursts, had, milliseconds):
    for _ in range(milliseconds * 20):
        await Timer(50, unit="us")
        now = answers(bursts)
        if len(now) > had:
            assert len(now) == had + 1
            return now[-1]
    raise AssertionError("no answer")


async def finish(software, control):
    control["run"] = False
    status, queues = await software
    assert not status["sequencer_fault"] and not status["error"] and not queues["line_underrun"], (status, queues)


@cocotb.test(timeout_time=60, timeout_unit="ms")
@cocotb.parametrize(size=[32, 56, 1472])
async def answers_ping(dut, size):
    """32 bytes is what Windows sends and 56 what Linux sends. 1472 fills the longest frame there is."""
    _, bursts, control, software = await start(dut)
    software = cocotb.start_soon(software())
    await wire.transmit(dut, arp_request(CHIP_IP), ppm=100)
    reply = await next_answer(bursts, 0, 10)
    assert reply == (PC + CHIP + struct.pack(">HHHBBH", 0x0806, 1, 0x0800, 6, 4, 2) + CHIP + CHIP_IP + PC + PC_IP).ljust(60, b"\0")
    for number in range(1, 3 if size > 1000 else 5):
        data = random.randbytes(size)
        await wire.transmit(dut, ping(number, data), ppm=random.choice((-100, 100)))
        read_reply(await next_answer(bursts, number, 25), number, data)
    await finish(software, control)


@cocotb.test(timeout_time=60, timeout_unit="ms")
async def answers_only_what_it_should(dut):
    _, bursts, control, software = await start(dut)
    software = cocotb.start_soon(software())
    data = random.randbytes(56)
    good = ping(1, data)
    for frame, more in (
            (arp_request(bytes([192, 168, 1, 78])), {}),                    # someone else's address
            (bytes.fromhex("02000001c0de") + good[6:], {}),                 # same last two bytes, another computer
            (bytes.fromhex("020000001234") + good[6:], {}),
            (ping(1, data, to=bytes([192, 168, 1, 78])), {}),
            (ping(1, data, protocol=17), {}), (ping(1, data, flags=0x2000), {}),
            (ping(1, data, spoil=1), {}), (ping(1, data)[:24] + b"\x12\x34" + ping(1, data)[26:], {}),
            (good, {"flip": 64 + 8 * 40}), (good, {"bits": 64 + 8 * 50})):  # damaged on the wire
        await wire.transmit(dut, frame, **more)
    await Timer(3, unit="ms")
    assert not answers(bursts)
    # Four at once, a normal gap apart, while the software is still busy with the first.
    # The chip cannot hear while it sends, so all four must be in before the first answer goes out.
    several = [random.randbytes(18) for _ in range(4)]
    for number, data in enumerate(several):
        await wire.transmit(dut, ping(number, data))
    await Timer(8, unit="ms")
    got = answers(bursts)
    assert len(got) == 4, len(got)
    for number, data in enumerate(several):
        read_reply(got[number], number, data)
    await finish(software, control)


@cocotb.test(timeout_time=60, timeout_unit="ms")
async def a_full_queue_loses_whole_frames(dut):
    """Nobody reads: the frames that fit are kept whole and the rest are dropped whole."""
    client, bursts, _, _ = await start(dut)
    port = network.EthernetPort(client, 0, CHIP)
    frames = [CHIP + PC + b"\x88\xb5" + random.randbytes(size) for size in (700, 700, 700, 46, 500, 46)]
    for frame in frames:
        await wire.transmit(dut, frame)

    @bridge
    def read_all():
        got = []
        while (frame := port.receive()) is not None:
            got.append(frame)
        return got, client.levels(0)
    got, levels = await read_all()
    # With its CRC and length each takes 20 bytes more than its data. The third would make 2,160, and the last
    # does not fit in the 16 bytes that the others leave.
    assert got == [frames[0], frames[1], frames[3], frames[4]], [len(f) for f in got]
    assert levels == {"rx_count": 0, "tx_used": 0}
    await wire.transmit(dut, frames[2])
    assert (await read_all())[0] == [frames[2]]
