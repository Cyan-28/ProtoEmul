"""Short USB and Ethernet checks, using pins only, so that they also run on the finished netlist.

test/Makefile runs these next to test/test.py. They cover full-speed USB and Ethernet in both
directions together at 60 MHz, low-speed USB at 60 MHz, the send-only Ethernet program at 20 MHz, a serial
line joined to Ethernet inside the chip, and a CAN node, both at 60 MHz.
There the gates have no delays; tests/gate/timed.py runs the same tests with them. test_usb.py, test_ethernet.py and
others test far more, but on the RTL only.
"""
import binascii
import os

for name, value in (("USB_SPEED", "full"), ("USB_CLOCK_HZ", "60000000"), ("ETH_CLOCK_HZ", "60000000")):
    os.environ[name] = value  # the benches below read these as they are imported

import cocotb  # noqa: E402
from cocotb.clock import Clock  # noqa: E402
from cocotb.task import bridge  # noqa: E402
from cocotb.triggers import Timer  # noqa: E402

import test_ethernet as ethernet  # noqa: E402  first: this sets the path to the tools
import test_usb as usb  # noqa: E402
import test_two_engines as two  # noqa: E402
import test_can_node as can  # noqa: E402
import test_link as link  # noqa: E402
import line_config  # noqa: E402
from usb_firmware import UsbFirmware  # noqa: E402
from usb_host import IN, UsbHost  # noqa: E402

BENCH = {name: getattr(usb, name) for name in ("CLOCK_HZ", "CLOCK_PS", "IDLE", "Pins", "loopback")}
SLOW_PROGRAM = (usb.ROOT / "programs/usb_device.asm").read_text(encoding="utf-8")


def bench(**changes):
    """Other tests change the shared USB bench, so each one here starts by setting it."""
    for name, value in {**BENCH, **changes}.items():
        setattr(usb, name, value)


async def wake(dut):
    """Gates start unknown, so reset once before the bench's own reset starts watching the pins."""
    dut.ena.value, dut.rst_n.value, dut.ui_in.value, dut.uio_in.value = 1, 0, 1, 0xFE
    clock = cocotb.start_soon(Clock(dut.clk, usb.CLOCK_PS, unit="ps").start())
    await Timer(10 * usb.CLOCK_PS, unit="ps")
    dut.rst_n.value = 1
    await Timer(10 * usb.CLOCK_PS, unit="ps")
    clock.cancel()


async def boot(dut):
    await wake(dut)
    return await usb.boot(dut)


@cocotb.test(timeout_time=60, timeout_unit="ms")
async def full_speed_usb_beside_ethernet(dut):
    """Both line engines at once: USB reads on channel 0, Ethernet received and answered on channel 1."""
    bench()
    await wake(dut)
    await two.both_at_once(dut, (31, 4))


@cocotb.test(timeout_time=60, timeout_unit="ms")
@cocotb.parametrize(full=[True, False])
async def usb_device_answers(dut, full):
    """Read the descriptor, change address, configure: the start of every enumeration."""
    bench(IDLE=(1, 0) if full else (0, 1))
    line = (line_config.usb_full_speed if full else line_config.usb_low_speed)(usb.CLOCK_HZ)
    program, period = (usb.PROGRAM, usb.USB_PERIOD) if full else (SLOW_PROGRAM, 48)
    pins, client = await boot(dut)
    control = {"run": True}

    @bridge
    def software():
        client.control(0)
        client.line_setup(line, channel=0)
        usb.load(client, 0, program, 0x10, period)
        control["ready"] = firmware = UsbFirmware(
            client, 0, {0x0100: usb.DEVICE, 0x0200: usb.CONFIG}, clock=usb.seconds)
        while control["run"]:
            firmware.poll()
        return client.basic_status(0), client.queues(0)

    task = cocotb.start_soon(software())
    while "ready" not in control:
        await Timer(20, unit="us")
        assert not task.done(), task.result()
    pc = UsbHost(pins, 0.0025 if full else 0.01, 0, full_speed=full)
    await pc.reset()
    await Timer(300, unit="us")
    assert await pc.control_read(bytes.fromhex("8006000100004000")) == usb.DEVICE
    await pc.control_write(bytes.fromhex("0005150000000000"))
    await Timer(500, unit="us")
    pc.address = 0x15
    await pc.token(IN, address=0)
    assert await pc.receive() is None, "still answering the old address"
    assert await pc.control_read(bytes.fromhex("800600020000ff00"), lose_ack=True) == usb.CONFIG
    await pc.control_write(bytes.fromhex("0009010000000000"))
    assert control["ready"].configuration == 1
    control["run"] = False
    status, queues = await task
    assert status["active_valid"] and not status["sequencer_fault"] and not status["error"]
    assert not queues["line_underrun"] and queues["tx_used"] == 0


@cocotb.test(timeout_time=60, timeout_unit="ms")
async def ethernet_frame_is_valid(dut):
    bench(CLOCK_HZ=20_000_000, CLOCK_PS=50_000)
    _, client = await boot(dut)
    bursts, message = [], bytes((29 * i + 3) & 255 for i in range(14))
    cocotb.start_soon(ethernet.record(dut, bursts))

    @bridge
    def software():
        client.control(0)
        client.line_setup(line_config.ethernet_10base_t(usb.CLOCK_HZ), channel=0)
        usb.load(client, 0, ethernet.PROGRAM, 1, ethernet.PERIOD, **ethernet.settings(usb.CLOCK_HZ))
        client.put_bytes(0, bytes([len(message)]) + message)
        while client.queues(0)["tx_used"]:
            pass
        return client.basic_status(0), client.queues(0)

    status, queues = await software()
    await Timer(100, unit="us")
    (frame,) = [ethernet.frame_bytes(b) for b in bursts if len(b) > 1]
    pulses = [b for b in bursts if len(b) == 1]
    assert frame[:8] == b"\x55" * 7 + b"\xd5"
    assert frame[22:-4] == (bytes([len(message)]) + message).ljust(46, b"\0")
    assert frame[-4:] == binascii.crc32(frame[8:-4]).to_bytes(4, "little")
    assert pulses and all(level and abs(ns - 100) < 3 for [(level, ns)] in pulses)
    assert not status["sequencer_fault"] and not status["error"] and not queues["line_underrun"]


@cocotb.test(timeout_time=60, timeout_unit="ms")
async def linked_channels_join_serial_to_ethernet(dut):
    """The host only watches: bytes from a serial line on channel 1 leave channel 0 as an Ethernet frame."""
    bench()
    await wake(dut)
    client, bursts = await link.start(dut, "uart_rx_stream_8n1_proto")
    await bridge(client.link)(1)
    await Timer(15, unit="us")
    message = link.message_of(20)
    await link.type_in(dut, message)
    await link.spi_refused(client, 1, reading=True)
    await Timer(200, unit="us")     # up to 63 to look for work, 13 between frames and 57 to send
    (sent,) = [link.frame_bytes(b)[8:-4] for b in bursts if len(b) > 1]
    assert sent == link.BROADCAST + link.wire.ADDRESS + b"\x88\xb5" + message + bytes(45), sent.hex()


@cocotb.test(timeout_time=60, timeout_unit="ms")
async def can_node_answers_and_sends(dut):
    """Two frames acknowledged at 500 kbit/s, then one sent and acknowledged."""
    bench()
    await wake(dut)
    ours, (a, b), bit = await can.start(dut, 500, 0.005)
    a.pending += can.FRAMES[:2]
    await can.idle((a, b), bit)
    a.ack = True
    await bridge(ours.poll)()
    assert ours.received == can.FRAMES[:2] == b.received, (ours.received, b.received)
    await bridge(ours.send)(0x123, [0xAA, 0x0F])
    for _ in range(100):
        await Timer(round(5 * bit), unit="ns")
        outcome = await bridge(ours.poll)()
        if outcome:
            break
    assert outcome == "acknowledged" and a.received[-1] == (0x123, [0xAA, 0x0F]), (outcome, a.received)
    assert not a.errors and not b.errors, (a.errors, b.errors)
    await bridge(can.healthy)(ours.client, 0)
