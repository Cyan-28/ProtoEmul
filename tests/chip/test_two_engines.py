"""Two packet protocols at once: a USB device on channel 0 and 10BASE-T, both ways, on channel 1.

Low-speed USB at 40 MHz, or with USB_SPEED=full and both clock settings at 60 MHz, full speed.

Each half is the check used when that protocol runs alone; neither may disturb the other.
"""
import binascii
from pathlib import Path
import random
import sys
from types import SimpleNamespace

import cocotb
from cocotb.task import bridge
from cocotb.triggers import First, Timer

ROOT = Path(__file__).resolve().parents[2]
sys.path[:0] = [str(ROOT / "tools/host"), str(ROOT / "tests/chip")]
import test_ethernet_duplex as ethernet  # noqa: E402
import test_usb as chip  # noqa: E402
from test_ethernet import frame_bytes, record  # noqa: E402
import line_config  # noqa: E402
from usb_firmware import UsbFirmware  # noqa: E402
from usb_host import UsbHost  # noqa: E402

CLOCK_HZ = ethernet.CLOCK_HZ


class Wires:
    """All eight pins. Channel 1 looks like a chip of its own to the Ethernet helpers."""

    def __init__(self, dut):
        self.dut, self.usb, self.eth = dut, chip.IDLE[0] | chip.IDLE[1] << 1, 0xF8
        self.uio_in = self                  # the helpers write dut.uio_in.value
        self.uio_out = self.port(dut.uio_out)
        self.uio_oe = self.port(dut.uio_oe)

    @staticmethod
    def port(signal):
        class Upper:
            value = property(lambda _: int(signal.value) >> 4)
            value_change = property(lambda _: signal.value_change)
        return Upper()

    def show(self):
        self.dut.uio_in.value = 0x3C | self.usb | (self.eth & 12) << 4

    value = property(lambda self: self.eth, lambda self, pins: (setattr(self, "eth", pins), self.show()))


async def loopback(dut, pins):
    while True:
        await First(dut.uio_out.value_change, dut.uio_oe.value_change)
        await Timer(1, unit="ns")
        if int(dut.uio_oe.value) & 3:
            pins.wires.usb = int(dut.uio_out.value) & 3
            pins.wires.show()
        else:
            pins.drive(pins.host_pair)


class Pins(chip.Pins):
    def drive(self, pair):
        self.host_pair = pair
        if not hasattr(self, "wires"):
            self.wires = Wires(self.dut)
        dp, dm = pair or chip.IDLE
        self.wires.usb = dp | dm << 1
        self.wires.show()


@cocotb.test(timeout_time=60, timeout_unit="ms")
async def usb_beside_ethernet(dut):
    await both_at_once(dut, (1, 31, 15, 2, 27, 4))


async def both_at_once(dut, sizes):
    """Exchange one Ethernet message of each size while the PC keeps reading the USB device."""
    random.seed(ethernet.SEED)
    assert not chip.FULL or chip.CLOCK_HZ == CLOCK_HZ, "set USB_CLOCK_HZ and ETH_CLOCK_HZ alike"
    line = chip.LINE if chip.FULL else line_config.usb_low_speed(CLOCK_HZ)
    chip.CLOCK_PS, chip.Pins, chip.loopback = ethernet.CLOCK_PS, Pins, loopback
    pins, client = await chip.boot(dut)
    wires, bursts = pins.wires, []
    cocotb.start_soon(record(SimpleNamespace(uio_out=wires.uio_out, uio_oe=wires.uio_oe), bursts))
    state = SimpleNamespace(run=True, ready=None, heard=[], send=[], reads=0)

    @bridge
    def software():
        client.control(0)
        client.control(1)
        client.line_setup(line, channel=0)
        client.line_setup(line_config.ethernet_10base_t(CLOCK_HZ), channel=1)
        client.line_word(8, ethernet.ADDRESS[4] << 8 | ethernet.ADDRESS[5], channel=1)
        client.line_word(9, 0xFFFF, channel=1)
        chip.load(client, 0, chip.PROGRAM, 1, chip.USB_PERIOD if chip.FULL else 32)
        chip.load(client, 1, ethernet.PROGRAM, 1, ethernet.PERIOD)
        firmware = UsbFirmware(client, 0, {0x0100: chip.DEVICE, 0x0200: chip.CONFIG, 0x0302: chip.TEXT},
                               clock=chip.seconds)
        state.ready = firmware
        while state.run:
            firmware.poll()
            queues = client.queues(1)
            if queues["rx_count"]:
                state.heard.append(client.get_bytes(1, queues["rx_count"]))
            if state.send and not queues["tx_used"]:
                client.put_bytes(1, state.send.pop(0))
        return [(client.basic_status(ch), client.queues(ch)) for ch in (0, 1)]

    task = cocotb.start_soon(software())
    while state.ready is None:
        await Timer(20, unit="us")
        assert not task.done(), task.result()
    usb = UsbHost(pins, *chip.WORST, full_speed=chip.FULL)

    async def usb_side():
        await usb.reset()
        await Timer(300, unit="us")
        while state.reads < 6 or not state.done:
            for request, want in (("8006000100001200", chip.DEVICE), ("8006000200001200", chip.CONFIG),
                                  ("800602030904ff00", chip.TEXT)):
                assert await usb.control_read(bytes.fromhex(request)) == want
                state.reads += 1

    async def ethernet_side():
        heard, replies = [], []
        for size in sizes:
            message, reply = ethernet.message_of(size), ethernet.message_of(random.randint(1, 31))
            await ethernet.transmit(wires, ethernet.frame(message))
            state.send.append(reply)
            heard.append(message)
            replies.append(reply)
            # The program cannot hear while it sends, so the peer waits for the reply, as on a shared cable.
            for _ in range(200):
                await Timer(50, unit="us")
                if sum(len(b) > 1 for b in bursts) == len(replies):
                    break
            else:
                raise AssertionError(f"no reply to message {len(heard)}")
        state.done = True
        return heard, replies

    state.done = False
    usb_task = cocotb.start_soon(usb_side())
    heard, replies = await ethernet_side()
    await usb_task
    state.run = False
    for status, queues in await task:
        assert status["active_valid"] and not status["sequencer_fault"] and not status["error"], status
        assert queues["line_enabled"] and not queues["line_underrun"], queues
    got = [message.hex() for message in state.heard]
    assert got == [message.hex() for message in heard], "\n".join(["got", *got, "sent", *(m.hex() for m in heard)])
    frames = [frame_bytes(b) for b in bursts if len(b) > 1]
    source = bytes.fromhex("020000000001") + b"\x88\xb5"
    assert [f[8:-4] for f in frames] == [b"\xff" * 6 + source + r.ljust(46, b"\0") for r in replies]
    assert all(f[-4:] == binascii.crc32(f[8:-4]).to_bytes(4, "little") for f in frames)
    dut._log.info(f"{state.reads} USB reads beside {len(heard)} Ethernet frames in and {len(frames)} out")
