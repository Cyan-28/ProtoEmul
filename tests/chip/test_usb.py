"""USB enumeration through the chip's pins, with a UART running next to it.

The chip runs programs/usb_device.asm; tools/host/usb_firmware.py feeds
it over the host SPI port; usb_host.py is an independent USB host on the wires.
"""
import os
from pathlib import Path
import sys

import cocotb
from cocotb.clock import Clock
from cocotb.task import bridge, resume
from cocotb.triggers import FallingEdge, First, Timer
from cocotb.utils import get_sim_time

ROOT = Path(__file__).resolve().parents[2]
sys.path[:0] = [str(ROOT / "tools/assembler"), str(ROOT / "tools/host"), str(ROOT / "tests/chip")]
from proto_asm import make_images  # noqa: E402
from spi_client import SpiClient  # noqa: E402
import line_config  # noqa: E402
from usb_firmware import UsbFirmware, for_full_speed  # noqa: E402
from usb_host import UsbHost, IN, crc5, crc16  # noqa: E402

FULL = os.environ.get("USB_SPEED", "low") == "full"
CLOCK_HZ = int(os.environ.get("USB_CLOCK_HZ", "48000000" if FULL else "20000000"))


def seconds():
    """Simulated time, for the host software's own time limits."""
    return get_sim_time("ns") / 1e9


CLOCK_PS = 2 * round(5e11 / CLOCK_HZ)  # the clock generator needs an even number
# The replies wait for this: about one bit at low speed, half a bit at full speed.
USB_PERIOD = CLOCK_HZ // 20_000_000 if FULL else 16 * CLOCK_HZ // 20_000_000
LINE = (line_config.usb_full_speed if FULL else line_config.usb_low_speed)(CLOCK_HZ)
IDLE = (1, 0) if FULL else (0, 1)  # from the device's pull-up on D+ or D-
# Largest clock error and edge jitter the host model uses. Full speed allows 0.25%, and
# 18.5 ns between neighbouring edges, which 9 ns on each edge comes to.
WORST = (0.0025, 9_000) if FULL else (0.015, 25_000)
PROGRAM = (ROOT / "programs/usb_device.asm").read_text(encoding="utf-8")
PROGRAM = for_full_speed(PROGRAM) if FULL else PROGRAM
UART = (ROOT / "programs/uart_tx_8n1_proto.asm").read_text(encoding="utf-8")
DEVICE = bytes.fromhex("120110010000000809120100000101020001")
CONFIG = bytes.fromhex("0902120001010080320904000000ff000000")
TEXT = bytes([2 + 2 * 12, 3]) + "Programmable".encode("utf-16-le")


class Pins:
    def __init__(self, dut):
        self.dut, self.ui, self.host_pair = dut, 1, None
        dut.ui_in.value = 1
        self.drive(None)

    def host(self, pin, level):
        self.ui = (self.ui & ~(1 << pin)) | (level << pin)
        self.dut.ui_in.value = self.ui

    def sample(self):
        """The pair rests at IDLE when nobody drives it."""
        oe, out = int(self.dut.uio_oe.value) & 3, int(self.dut.uio_out.value)
        assert oe in (0, 3), "the pair must be driven together"
        if oe:
            assert self.host_pair is None, "device drove the bus while the host was driving"
            return out & 1, (out >> 1) & 1, True
        return (*(self.host_pair or IDLE), False)

    def drive(self, pair):
        self.host_pair = pair
        dp, dm = pair or IDLE
        self.dut.uio_in.value = 0xFC | dp | (dm << 1)


async def loopback(dut, pins):
    """Pads feed driven levels back to the inputs, as the real chip's do."""
    while True:
        await First(dut.uio_out.value_change, dut.uio_oe.value_change)
        await Timer(1, unit="ns")  # data and enable can change together
        if int(dut.uio_oe.value) & 3:
            dut.uio_in.value = 0xFC | (int(dut.uio_out.value) & 3)
        else:
            pins.drive(pins.host_pair)


async def spi(dut, pins, frame):
    half, received = 4 * CLOCK_PS, 0
    await FallingEdge(dut.clk)
    pins.host(0, 0)
    await Timer(8 * CLOCK_PS, unit="ps")
    for bit in range(8 * len(frame)):
        pins.host(2, (frame[bit // 8] >> (7 - bit % 8)) & 1)
        await Timer(half, unit="ps")
        received = (received << 1) | (int(dut.uo_out.value) & 1)
        pins.host(1, 1)
        await Timer(half, unit="ps")
        pins.host(1, 0)
    await Timer(8 * CLOCK_PS, unit="ps")
    pins.host(0, 1)
    await Timer(8 * CLOCK_PS, unit="ps")
    return received.to_bytes(len(frame), "big")


async def uart_bytes(dut, period, got):
    def line():
        return not (int(dut.uio_oe.value) >> 4) & 1 or (int(dut.uio_out.value) >> 4) & 1
    while True:
        while line():
            await First(dut.uio_out.value_change, dut.uio_oe.value_change)
            await Timer(1, unit="ns")
        await Timer(period * CLOCK_PS * 3 // 2, unit="ps")
        value = 0
        for bit in range(8):
            value |= int(line()) << bit
            await Timer(period * CLOCK_PS, unit="ps")
        assert line(), "UART stop bit missing"
        got.append(value)


async def boot(dut):
    dut.ena.value, dut.rst_n.value = 1, 0
    pins = Pins(dut)
    cocotb.start_soon(Clock(dut.clk, CLOCK_PS, unit="ps").start())
    cocotb.start_soon(loopback(dut, pins))
    await Timer(10 * CLOCK_PS, unit="ps")
    dut.rst_n.value = 1
    await Timer(10 * CLOCK_PS, unit="ps")

    @resume
    async def exchange(frame):
        return await spi(dut, pins, frame)
    return pins, SpiClient(exchange, depth=64)


def load(client, channel, program, tag, period, enable=True, **settings):
    bank = int(not client.status(channel)["bank"])
    client.start(make_images(program, 64, channel, bank, tag, period, **settings), enable=enable, max_tries=200)
    cocotb.log.info(f"channel {channel} runs image {tag:#x}")


async def scenario(dut, rate_error, jitter_ps):
    pins, client = await boot(dut)
    control = {"run": True, "swap": 0, "swapped": 0}

    @bridge
    def software():
        client.control(0)
        client.control(1)
        client.line_setup(LINE, channel=0)
        load(client, 0, PROGRAM, 0x10, USB_PERIOD)
        load(client, 1, UART, 0x20, 208)
        firmware = UsbFirmware(client, 0, {0x0100: DEVICE, 0x0200: CONFIG, 0x0302: TEXT}, clock=seconds)
        control["ready"] = firmware
        queue = list(uart_text)
        while control["run"]:
            firmware.poll()
            if queue and client.queues(1)["tx_used"] < 32:
                client.put_byte(1, queue.pop(0))
            if control["swap"] > control["swapped"]:
                load(client, 0, PROGRAM, 0x11, USB_PERIOD)
                control["swapped"] += 1
        return client.basic_status(0), client.queues(0)

    uart_text, uart_got = b"UART while USB enumerates", []
    cocotb.start_soon(uart_bytes(dut, 208, uart_got))
    task = cocotb.start_soon(software())
    while "ready" not in control:
        await Timer(20, unit="us")
        assert not task.done(), task.result()
    firmware = control["ready"]
    dut._log.info("device ready")

    usb = UsbHost(pins, rate_error, jitter_ps, full_speed=FULL)
    await usb.reset()
    await Timer(300, unit="us")
    assert await usb.control_read(bytes.fromhex("8006000100004000")) == DEVICE
    await usb.control_write(bytes.fromhex("0005150000000000"))
    await Timer(500, unit="us")  # USB allows the device 2 ms to change address
    usb.address = 0x15
    assert firmware.address == 0x15
    await usb.token(IN, address=0)
    assert await usb.receive() is None, "still answering the old address"
    if FULL:  # a frame number that reads like our own token must not cost the next request
        await Timer(100, unit="us")
        usb.frame, usb.kept_alive = 0x15, -1e9
        await usb.token(IN)
        assert await usb.receive() == b"\x5a", "a frame number was taken for a token"
        usb.frame, usb.kept_alive = 0x15, -1e9
        await usb.give(0x2D, 0xC3, bytes.fromhex("8006000100001200"), attempts=1)
    # Neighbours, and addresses whose second token byte (with the CRC) is the same.
    twins = [a for a in range(128) if a != 0x15 and crc5(a) == crc5(0x15)]
    assert twins
    for other in [0x14] + twins:
        await usb.token(IN, address=other)
        assert await usb.receive() is None, f"answered address {other:#x}"
    # A damaged request and a lost acknowledgement must both recover.
    assert await usb.control_read(bytes.fromhex("8006000100001200"), flip_setup=30, lose_ack=True) == DEVICE
    assert await usb.control_read(bytes.fromhex("8006000200000900")) == CONFIG[:9]
    control["swap"] = 1  # replace the running USB program between packets
    assert await usb.control_read(bytes.fromhex("800600020000ff00")) == CONFIG
    while not control["swapped"]:
        assert await usb.control_read(bytes.fromhex("8006020309040200")) == TEXT[:2]
        assert not task.done(), task.result()
    assert await usb.control_read(bytes.fromhex("800602030904ff00")) == TEXT
    # Abandon a request after its first packet; the next must not see its leftovers.
    await usb.give(0x2D, 0xC3, bytes.fromhex("8006000100001200"))
    assert await usb.take(0x4B) == DEVICE[:8]
    assert await usb.control_read(bytes.fromhex("8006000200001200")) == CONFIG
    # Too long for the queue: no acknowledgement, and nothing reaches the host software.
    await Timer(600, unit="us")  # let the software empty the queue, or it answers NAK
    seen = len(firmware.log)
    await usb.token(0xE1)
    long = bytes(n & 255 for n in range(2100))
    await usb.send(b"\xc3" + long + crc16(long))
    answer = await usb.receive()
    assert answer is None, f"answered {answer} to a packet it could not store"
    await usb.control_write(bytes.fromhex("0009010000000000"))
    assert [p[0] for p in firmware.log[seen:]] == [0x2D], "part of the long packet got through"
    assert firmware.configuration == 1
    await usb.reset()
    await Timer(300, unit="us")
    assert firmware.address == 0, "a bus reset must clear the address"
    assert await usb.control_read(bytes.fromhex("8006000100004000")) == DEVICE

    control["run"] = False
    status, queues = await task
    assert status["active_valid"] and not status["sequencer_fault"] and not status["error"]
    assert not queues["line_underrun"] and queues["tx_used"] == 0
    assert bytes(uart_got) == uart_text, bytes(uart_got)
    dut._log.info(f"turnaround {min(usb.turnaround):.2f}..{max(usb.turnaround):.2f} bit times, {usb.naks} NAKs")


TALK_THEN_LISTEN = """
        LNEXT
        LPUT 0x80
        LPUT 0xd2
        LEND
next:   LGET                    ; no LNEXT, so nothing would clear our own packet
        JIF END stop
        PUSH
        JMP next
stop:   JMP stop
"""


@cocotb.test(timeout_time=20, timeout_unit="ms")
async def ignores_its_own_packet(dut):
    pins, client = await boot(dut)

    @bridge
    def start():
        client.control(0)
        client.line_setup(LINE, channel=0)
        load(client, 0, TALK_THEN_LISTEN, 1, USB_PERIOD)

    received = bridge(lambda: client.queues(0)["rx_count"])
    await start()
    await Timer(50, unit="us")
    assert await received() == 0, "the chip received its own packet"
    usb = UsbHost(pins, full_speed=FULL)
    await usb.send(b"\x5a")
    await Timer(5, unit="us")
    assert await received() == 1 and await bridge(client.get_byte)(0) == 0x5A


@cocotb.test(timeout_time=60, timeout_unit="ms")
@cocotb.parametrize(side=["slow", "exact", "fast"])
async def enumerates(dut, side):
    sign = {"slow": -1, "exact": 0, "fast": 1}[side]
    await scenario(dut, sign * WORST[0], WORST[1] if sign else 0)
