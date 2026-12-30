"""Chip-pin test for RTL and gate-level netlists.

Only the pins in tb.v are touched. The project's own assembler and SpiClient
load programs through the host SPI port, exactly as an external host would.

Channel 0 runs a UART transmitter. Channel 1 runs a two-register SPI device,
which is then replaced by a version with a different status value while channel 0
is transmitting.
"""
import os
from pathlib import Path
import sys

import cocotb
from cocotb.clock import Clock
from cocotb.task import bridge, resume
from cocotb.triggers import FallingEdge, First, Timer
from cocotb.utils import get_sim_time

ROOT = Path(__file__).resolve().parents[1]
sys.path[:0] = [str(ROOT / "tools/assembler"), str(ROOT / "tools/host")]
from proto_asm import make_image  # noqa: E402
from spi_client import SpiClient  # noqa: E402

UART = (ROOT / "programs/uart_tx_8n1_proto.asm").read_text(encoding="utf-8")
DEVICE = (ROOT / "programs/spi_register_pair_proto.asm").read_text(encoding="utf-8")
NEW_DEVICE = DEVICE.replace("MOVI 0x5a", "MOVI 0xe1")
assert NEW_DEVICE != DEVICE

CLOCK_NS = float(os.environ.get("CLOCK_NS", "100"))
UART_PERIOD = 400  # clocks per bit; slow enough to straddle host commands
HOST_HALF = 5  # clocks per host SCK half period; the interface needs at least 4
DEVICE_HALF = 32  # clocks per device SCK half period

CS_N, SCK, MOSI = 0, 1, 2  # ui_in
DEV_MOSI, DEV_SCK, DEV_MISO, DEV_CS_N = 4, 5, 6, 7  # uio, channel 1


class Pins:
    """Input pins, changed on the falling clock edge to stay clear of setup/hold."""

    def __init__(self, dut):
        self.dut, self.ui, self.uio = dut, 1 << CS_N, 0xFF & ~(1 << DEV_SCK)
        self.apply()

    def apply(self):
        self.dut.ui_in.value = self.ui
        self.dut.uio_in.value = self.uio

    def host(self, pin, level):
        self.ui = (self.ui & ~(1 << pin)) | (level << pin)
        self.apply()

    def device(self, pin, level):
        self.uio = (self.uio & ~(1 << pin)) | (level << pin)
        self.apply()

    def level(self, pin):
        """Bus level of a channel pin, with a pull-up when the chip releases it."""
        if (int(self.dut.uio_oe.value) >> pin) & 1:
            return (int(self.dut.uio_out.value) >> pin) & 1
        return 1


async def wait(dut, cycles):
    """Whole clock periods. Everything starts on a falling edge and stays on one.

    One timer per wait keeps the gate-level run short.
    """
    await Timer(cycles * CLOCK_NS, unit="ns")


async def host_exchange(dut, pins, frame):
    received = 0
    pins.host(CS_N, 0)
    await wait(dut, 8)
    for bit in range(8 * len(frame)):
        pins.host(MOSI, (frame[bit // 8] >> (7 - bit % 8)) & 1)
        await wait(dut, HOST_HALF)
        received = (received << 1) | (int(dut.uo_out.value) & 1)
        pins.host(SCK, 1)
        await wait(dut, HOST_HALF)
        pins.host(SCK, 0)
    await wait(dut, 8)
    pins.host(CS_N, 1)
    await wait(dut, 8)
    return received.to_bytes(len(frame), "big")


async def device_read(dut, pins, register):
    """Act as the external SPI controller: selector byte, then one reply byte."""
    received = 0
    pins.device(DEV_CS_N, 0)
    await wait(dut, DEVICE_HALF)
    for bit in range(16):
        pins.device(DEV_MOSI, ((register << 8) >> (15 - bit)) & 1)
        await wait(dut, DEVICE_HALF)
        received = (received << 1) | pins.level(DEV_MISO)
        pins.device(DEV_SCK, 1)
        await wait(dut, DEVICE_HALF)
        pins.device(DEV_SCK, 0)
    await wait(dut, DEVICE_HALF)
    pins.device(DEV_CS_N, 1)
    await wait(dut, 2 * DEVICE_HALF)
    return received & 0xFF


async def uart_monitor(dut, pins, frames):
    """Record (first low clock, byte). Checks start and stop bits."""
    while True:
        while pins.level(0):
            await First(dut.uio_out.value_change, dut.uio_oe.value_change)
        # The pin moves on a rising edge; sample on the following falling edges.
        await FallingEdge(dut.clk)
        if pins.level(0):
            continue
        start, value = int(get_sim_time("ns") / CLOCK_NS), 0      # mid-clock, so round() would waver
        await wait(dut, UART_PERIOD // 2)
        assert pins.level(0) == 0, "UART start bit too short"
        for bit in range(8):
            await wait(dut, UART_PERIOD)
            value |= pins.level(0) << bit
        await wait(dut, UART_PERIOD)
        assert pins.level(0) == 1, "UART stop bit missing"
        frames.append((start, value))


@cocotb.test(timeout_time=100, timeout_unit="ms")
async def live_swap_through_pins(dut):
    dut.ena.value = 1
    dut.rst_n.value = 0
    pins = Pins(dut)
    cocotb.start_soon(Clock(dut.clk, CLOCK_NS, unit="ns").start())
    await FallingEdge(dut.clk)
    await wait(dut, 10)
    assert int(dut.uio_oe.value) == 0, "reset must release every channel pin"
    dut.rst_n.value = 1
    await wait(dut, 10)

    @resume
    async def exchange(frame):
        return await host_exchange(dut, pins, frame)

    client = SpiClient(exchange, depth=64)

    @bridge
    def start(channel, program, bank, tag, period):
        client.control(channel)
        image = client.upload(make_image(program, 64, channel, bank, tag, period)[0])
        client.commit(channel, 64)
        client.wait_active(channel, bank, tag)
        client.control(channel, enabled=True)
        return image

    @bridge
    def swap(channel, program, bank, tag, period):
        client.upload(make_image(program, 64, channel, bank, tag, period)[0])
        client.commit(channel, 1000, enable=True)
        return client.wait_active(channel, bank, tag)

    @bridge
    def send(data):
        for value in data:
            client.put_byte(0, value)

    await start(0, UART, 1, 0x101, UART_PERIOD)
    await start(1, DEVICE, 1, 0x201, 8)
    await wait(dut, 100)

    frames = []
    monitor = cocotb.start_soon(uart_monitor(dut, pins, frames))
    assert await device_read(dut, pins, 0) == 0xA5, "ID register"
    assert await device_read(dut, pins, 1) == 0x5A, "status before the swap"

    # An undisturbed burst gives the reference frame spacing.
    first = [0x55, 0x00, 0xFF, 0xA3]
    await send(first)
    await wait(dut, 50 * UART_PERIOD)
    assert [value for _, value in frames] == first
    spacing = {b[0] - a[0] for a, b in zip(frames, frames[1:])}
    assert len(spacing) == 1, f"uneven reference spacing {spacing}"

    # Keep channel 0 supplied for the whole of channel 1's upload and activation.
    # The host link is shared, so one more byte follows every second load command:
    # three exchanges take slightly less time than one UART frame.
    frames.clear()
    second = [(37 * n + 11) & 0xFF for n in range(56)]
    pending = list(second)
    await send(pending[:4])
    del pending[:4]
    commands = 0
    plain_command = client.command

    def command(*args, **kwargs):
        nonlocal commands
        result = plain_command(*args, **kwargs)
        commands += 1
        if pending and commands % 2 == 0:
            plain_command(0x30, 0, pending.pop(0))
        return result

    client.command = command
    status = await swap(1, NEW_DEVICE, 0, 0x202, 8)
    client.command = plain_command
    assert not status["timeout_seen"] and not status["error"]
    sent = second[: len(second) - len(pending)]
    assert 4 <= len(frames) < len(sent), "the swap must finish while channel 0 transmits"

    assert await device_read(dut, pins, 0) == 0xA5, "ID survives the swap"
    assert await device_read(dut, pins, 1) == 0xE1, "status after the swap"
    await wait(dut, 60 * UART_PERIOD)
    assert [value for _, value in frames] == sent, "UART bytes lost or corrupted"
    assert not monitor.done(), "UART monitor stopped early"
    gaps = [b[0] - a[0] for a, b in zip(frames, frames[1:])]
    dut._log.info("reference spacing %s, spacing across swap %s", spacing, gaps)
    assert set(gaps) == spacing, "swapping channel 1 changed channel 0 timing"
