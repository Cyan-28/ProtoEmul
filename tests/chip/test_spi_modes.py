"""SPI modes 1, 2 and 3 as software only, swapped live in one running chip."""
from pathlib import Path
import sys

import cocotb
from cocotb.clock import Clock
from cocotb.task import bridge, resume
from cocotb.triggers import First, Timer
from cocotb.utils import get_sim_time

ROOT = Path(__file__).resolve().parents[2]
sys.path[:0] = [str(ROOT / "tools/assembler"), str(ROOT / "tools/host"), str(ROOT / "tests/chip")]
import test_usb as chip  # noqa: E402
from spi_client import SpiClient  # noqa: E402

MOSI, SCLK, MISO, CS = 4, 5, 6, 7   # channel 1's pins
PERIOD = 12
SENT = {1: [0x00, 0xFF, 0xA5, 0x3C], 2: [0x81, 0x7E, 0x55, 0xC3], 3: [0x01, 0x80, 0x96, 0xF0]}
REPLY = [0x9D, 0x62, 0x01, 0x80]


class Device:
    """An SPI device in one mode. It changes MISO only on the edges that mode allows."""

    def __init__(self, dut):
        self.dut = dut
        self.set_mode(0)

    def set_mode(self, mode):
        self.cpol, self.cpha = mode >> 1, mode & 1
        self.got, self.bad, self.miso, self.times = [], [], 1, []
        self.replies = list(REPLY)

    def pads(self):
        out, enable = int(self.dut.uio_out.value), int(self.dut.uio_oe.value)
        levels = (out & enable) | (0xFF & ~enable)
        if not (enable >> MISO) & 1:
            levels = (levels & ~(1 << MISO)) | (self.miso << MISO)
        self.dut.uio_in.value = levels
        return levels

    async def run(self):
        before = self.pads()
        bits, value = 0, 0
        while True:
            await First(self.dut.uio_out.value_change, self.dut.uio_oe.value_change)
            await Timer(1, unit="ns")
            now = self.pads()
            fell, rose = before & ~now, now & ~before
            if (fell >> CS) & 1:
                if (now >> SCLK) & 1 != self.cpol:
                    self.bad.append("clock not idle at select")
                bits, value, reply = 0, 0, self.replies.pop(0)
                if not self.cpha:
                    self.miso = reply >> 7
            elif not (now >> CS) & 1 and ((fell | rose) >> SCLK) & 1:
                self.times.append(get_sim_time("ps"))
                leading = (now >> SCLK) & 1 != self.cpol
                if leading != bool(self.cpha):          # sampling edge
                    if ((fell | rose) >> MOSI) & 1:
                        self.bad.append("MOSI changed on the sampling edge")
                    value = (value << 1) | (now >> MOSI) & 1
                    bits += 1
                elif bits < 8:                          # changing edge
                    self.miso = (reply >> (7 - bits)) & 1
            elif (rose >> CS) & 1:
                if (now >> SCLK) & 1 != self.cpol:
                    self.bad.append("clock not idle at release")
                self.got.append((bits, value))
            self.pads()
            before = now


async def boot(dut):
    dut.ena.value, dut.rst_n.value, dut.uio_in.value = 1, 0, 0xFF
    pins = chip.Pins(dut)
    cocotb.start_soon(Clock(dut.clk, chip.CLOCK_PS, unit="ps").start())
    await Timer(10 * chip.CLOCK_PS, unit="ps")
    dut.rst_n.value = 1
    await Timer(10 * chip.CLOCK_PS, unit="ps")

    @resume
    async def exchange(frame):
        return await chip.spi(dut, pins, frame)
    device = Device(dut)
    cocotb.start_soon(device.run())
    return SpiClient(exchange, depth=48), device


async def transfer(client, device, tag, program_mode, device_mode):
    program = (ROOT / f"programs/spi_master_mode{program_mode}_proto.asm").read_text(encoding="utf-8")

    @bridge
    def swap():
        if tag == 1:
            client.control(1)
        chip.load(client, 1, program, tag, PERIOD)
    await swap()
    device.set_mode(device_mode)

    @bridge
    def software():
        received = []
        for byte in SENT[program_mode]:
            client.put_byte(1, byte)
            while not client.queues(1)["rx_count"]:
                pass
            received.append(client.get_byte(1))
        return received, client.basic_status(1)
    received, status = await software()
    assert not status["sequencer_fault"] and not status["error"]
    gaps = [b - a for a, b in zip(device.times, device.times[1:])]
    assert min(gaps) >= PERIOD * chip.CLOCK_PS, "half cycle shorter than requested"
    return received


@cocotb.test(timeout_time=60, timeout_unit="ms")
async def modes_1_2_3(dut):
    client, device = await boot(dut)
    for tag, mode in enumerate((1, 2, 3), 1):
        received = await transfer(client, device, tag, mode, mode)
        assert not device.bad, device.bad
        assert device.got == [(8, byte) for byte in SENT[mode]], device.got
        assert received == REPLY, received


@cocotb.test(timeout_time=60, timeout_unit="ms")
async def wrong_mode_is_noticed(dut):
    """The device model must reject a master in the wrong mode, or it proves nothing."""
    client, device = await boot(dut)
    await transfer(client, device, 1, 1, 3)
    assert device.bad
    received = await transfer(client, device, 2, 2, 3)
    assert device.got != [(8, byte) for byte in SENT[2]] or received != REPLY
