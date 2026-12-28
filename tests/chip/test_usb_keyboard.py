"""The chip as a USB keyboard: a PC configures it, reads key presses and sets its lights.

Programs and host code: programs/usb_low_speed_device.asm, tools/host/usb_keyboard.py.
The PC side here follows the order Windows and Linux use and shares no code with them.
"""
import cocotb
from cocotb.task import bridge
from cocotb.triggers import Timer

from test_usb import CLOCK_HZ, PROGRAM, boot, line_config, load, seconds
from usb_keyboard import UsbKeyboard
from usb_host import DATA0, DATA1, IN, NAK, UsbHost, crc5

BIT = 13 * CLOCK_HZ // 20_000_000  # clocks in one USB bit, rounded down

UNSHIFTED = {**{4 + n: chr(97 + n) for n in range(26)}, **{30 + n: "1234567890"[n] for n in range(10)}, 0x2C: " "}


def get(kind, value, index, length):
    return bytes([kind, 6, value & 255, value >> 8, index & 255, index >> 8, length & 255, length >> 8])


async def typed(usb, count, toggle, busy=None):
    """Read count key presses as a PC would; return the text and the next toggle."""
    out = ""
    for n in range(count):
        press = await usb.take(toggle, endpoint=1, lose_first_ack=n == 1)
        if busy and n == 2:
            await busy()
        release = await usb.take(toggle ^ DATA0 ^ DATA1, endpoint=1)
        assert release == bytes(8) and len(press) == 8 and not any(press[3:]) and press[0] in (0, 2), press
        letter = UNSHIFTED[press[2]]
        out += letter.upper() if press[0] else letter
    return out


async def plug_in(dut, rate_error=0.0):
    """Start the chip and its host software; return the PC, the keyboard and a way to stop."""
    pins, client = await boot(dut)
    control = {"run": True, "text": "", "swap": False}

    @bridge
    def software():
        client.control(0)
        client.line_setup(line_config.usb_low_speed(CLOCK_HZ), owner=0)
        load(client, 0, PROGRAM, 0x10, BIT)
        control["board"] = board = UsbKeyboard(client, 0, clock=seconds)
        while control["run"]:
            if control["text"]:
                words, control["text"] = control["text"], ""
                board.type(words)
            if control["swap"]:
                load(client, 0, PROGRAM, 0x11, BIT)
                control["swap"] = False
            board.poll()
        return client.basic_status(0), client.queues(0)

    task = cocotb.start_soon(software())
    while "board" not in control:
        await Timer(20, unit="us")
        assert not task.done(), task.result()
    usb = UsbHost(pins, rate_error, 25_000 if rate_error else 0)
    await usb.reset()
    await Timer(300, unit="us")

    async def finish():
        control["run"] = False
        status, queues = await task
        assert status["active_valid"] and not status["sequencer_fault"] and not status["error"]
        assert not queues["line_underrun"] and queues["tx_used"] == 0
        dut._log.info(f"turnaround {min(usb.turnaround):.2f}..{max(usb.turnaround):.2f} bit times, {usb.naks} NAKs")
    return usb, control, finish


async def set_address(usb, value):
    await usb.control_write(bytes([0, 5, value, 0, 0, 0, 0, 0]))
    await Timer(700, unit="us")
    usb.address = value


async def light(usb, value, **more):
    await usb.control_write(bytes.fromhex("2109000200000100"), bytes([value]), **more)


CONFIGURE = bytes.fromhex("0009010000000000")


@cocotb.test(timeout_time=60, timeout_unit="ms")
async def set_up(dut):
    """The PC finds out what the device is."""
    usb, control, finish = await plug_in(dut)
    device = await usb.control_read(get(0x80, 0x0100, 0, 64))
    assert len(device) == 18 and device[:2] == b"\x12\x01" and device[7] == 8
    await set_address(usb, 7)
    await usb.token(IN, endpoint=1)
    assert await usb.receive() is None, "endpoint 1 must not exist before configuration"
    await usb.bits(20)
    total = int.from_bytes((await usb.control_read(get(0x80, 0x0200, 0, 9)))[2:4], "little")
    config = await usb.control_read(get(0x80, 0x0200, 0, total))
    parts, rest = [], config
    while rest:
        assert rest[0] and len(rest) >= rest[0], "descriptor lengths do not add up"
        parts.append(rest[:rest[0]])
        rest = rest[rest[0]:]
    assert len(config) == total and [p[1] for p in parts] == [2, 4, 0x21, 5]
    _, interface, hid, endpoint = parts
    assert interface[4] == 1 and interface[5:8] == b"\x03\x01\x01", "one endpoint, HID boot keyboard"
    assert endpoint[2:4] == b"\x81\x03" and endpoint[4:6] == b"\x08\0" and endpoint[6] >= 10
    await usb.control_write(CONFIGURE)
    await usb.control_write(bytes.fromhex("210a000000000000"))  # SET_IDLE
    size = int.from_bytes(hid[7:9], "little")
    layout = await usb.control_read(get(0x81, 0x2200, 0, size + 64))
    assert len(layout) == size and layout[:6] == bytes.fromhex("05010906a101")
    await finish()


@cocotb.test(timeout_time=60, timeout_unit="ms")
@cocotb.parametrize(rate_error=[-0.015, 0.015])
async def typing(dut, rate_error):
    """Key presses, a lost acknowledgement, and a control transfer in the middle."""
    usb, control, finish = await plug_in(dut, rate_error)
    await set_address(usb, 7)
    await usb.control_write(CONFIGURE)
    for _ in range(3):  # nothing typed: say so rather than stay silent
        await usb.token(IN, endpoint=1)
        assert await usb.receive() == bytes([NAK])
        await usb.bits(20)

    async def busy():
        await Timer(700, unit="us")  # let the next report reach the chip first
        await light(usb, 2, repeat=True)

    control["text"] = "Hey"
    assert await typed(usb, 3, DATA0, busy) == "Hey"
    assert control["board"].lights == 2, "caps lock light"
    await finish()


@cocotb.test(timeout_time=60, timeout_unit="ms")
async def unknown_requests(dut):
    """Requests the keyboard does not support, one with its answer lost on the way."""
    usb, control, finish = await plug_in(dut)
    await usb.refused(get(0x80, 0x0600, 0, 10))  # what every PC asks first
    assert len(await usb.control_read(get(0x80, 0x0100, 0, 64))) == 18
    await set_address(usb, 7)
    await usb.control_write(CONFIGURE)
    await usb.refused(get(0x80, 0x0600, 0, 10), lose_first=True)
    await usb.refused(bytes.fromhex("4001000000000300"), b"abc")
    # Without another request on endpoint 0, reports must still get through.
    control["text"] = "ok"
    assert await typed(usb, 2, DATA0) == "ok"
    await finish()


@cocotb.test(timeout_time=60, timeout_unit="ms")
async def waiting_report(dut):
    """A report the PC does not collect must not block other traffic, or be lost."""
    usb, control, finish = await plug_in(dut)
    await set_address(usb, 7)
    await usb.control_write(CONFIGURE)
    control["text"] = "a"
    await Timer(1500, unit="us")
    await light(usb, 1)
    assert control["board"].lights == 1
    await Timer(700, unit="us")
    await usb.token(IN)
    answer = await usb.receive()
    assert answer == bytes([NAK]), f"endpoint 0 sent {answer.hex()}, a report meant for endpoint 1"
    await usb.bits(20)
    control["swap"] = True  # replace the running program with the report still queued
    while control["swap"]:
        await Timer(50, unit="us")
    control["text"] = "B"
    assert await typed(usb, 1, DATA0) == "a"
    # Traffic for another device whose data looks like our own token must be ignored.
    token = 7 | (1 << 7)
    fake = (token | (crc5(token) << 11)).to_bytes(2, "little")
    for pid in (DATA0, DATA1):
        await usb.send(bytes([pid]) + fake)
        assert await usb.receive() is None, "answered a data packet"
        await usb.bits(20)
    assert await typed(usb, 1, DATA0) == "B"
    # Replugged with a key waiting: it starts again unconfigured, without that key.
    control["text"] = "z"
    await Timer(1500, unit="us")
    await usb.reset()
    await Timer(500, unit="us")
    await usb.token(IN, address=7, endpoint=1)
    assert await usb.receive() is None, "still answering the old address"
    await usb.bits(20)
    await usb.control_write(CONFIGURE)
    await Timer(700, unit="us")
    await usb.token(IN, endpoint=1)
    assert await usb.receive() == bytes([NAK]), "a key from before the reset survived"
    await finish()
