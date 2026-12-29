"""Short USB and Ethernet checks, using pins only, so that they also run on the finished netlist.

test/Makefile runs these next to test/test.py. test_usb.py and test_ethernet.py test far more,
but on the RTL only.
"""
import binascii

import cocotb
from cocotb.clock import Clock
from cocotb.task import bridge
from cocotb.triggers import Timer

import test_ethernet as ethernet  # first: this sets the path to the tools
import test_usb as usb
import line_config
from usb_firmware import UsbFirmware
from usb_host import IN, UsbHost


async def boot(dut):
    """Gates start unknown, so reset once before the bench's own reset starts watching the pins."""
    dut.ena.value, dut.rst_n.value, dut.ui_in.value, dut.uio_in.value = 1, 0, 1, 0xFE
    clock = cocotb.start_soon(Clock(dut.clk, usb.CLOCK_PS, unit="ps").start())
    await Timer(10 * usb.CLOCK_PS, unit="ps")
    dut.rst_n.value = 1
    await Timer(10 * usb.CLOCK_PS, unit="ps")
    clock.cancel()
    return await usb.boot(dut)


@cocotb.test(timeout_time=60, timeout_unit="ms")
async def usb_device_answers(dut):
    """Read the descriptor, change address, configure: the start of every enumeration."""
    pins, client = await boot(dut)
    control = {"run": True}

    @bridge
    def software():
        client.control(0)
        client.line_setup(line_config.usb_low_speed(usb.CLOCK_HZ), channel=0)
        usb.load(client, 0, usb.PROGRAM, 0x10, 16)
        control["ready"] = firmware = UsbFirmware(
            client, 0, {0x0100: usb.DEVICE, 0x0200: usb.CONFIG}, clock=usb.seconds)
        while control["run"]:
            firmware.poll()
        return client.basic_status(0), client.queues(0)

    task = cocotb.start_soon(software())
    while "ready" not in control:
        await Timer(20, unit="us")
        assert not task.done(), task.result()
    pc = UsbHost(pins, 0.01, 0)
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
