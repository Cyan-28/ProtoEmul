"""MIDI and Modbus RTU: the ordinary UART programs with other settings, and framing done by the host.

One channel sends and the other receives the same wire, as a loop between two devices would.
The bytes and gaps are also read by a receiver of our own, and by sigrok in tests/decode.py.
"""
import os

os.environ.setdefault("USB_CLOCK_HZ", "60000000")
from surprise import Timer, boot, bridge, chip, cocotb, get, healthy, load, now, program, put, resume  # noqa: E402

OUT, IN = 0, 4                                  # channel 0's pin 0, channel 1's pin 0
# Note on, note off with running status, and a clock byte: MIDI 1.0, 31,250 baud.
MIDI = bytes.fromhex("90 3c 64 3c 00 f8")
# "Read 2 holding registers from 0x006B of device 17", then "write 3 to register 1": the serial line guide.
MODBUS = [bytes.fromhex("11 03 00 6b 00 02"), bytes.fromhex("11 06 00 01 00 03")]


def crc16(data):
    """Modbus: polynomial 0xA001, start 0xFFFF, low byte first on the wire."""
    crc = 0xFFFF
    for byte in data:
        crc ^= byte
        for _ in range(8):
            crc = crc >> 1 ^ (0xA001 if crc & 1 else 0)
    return crc.to_bytes(2, "little")


class Receiver:
    def __init__(self, pads, bit):
        self.pads, self.bit, self.bytes, self.starts, self.free = pads, bit, [], [], 0
        pads.listeners.append(self.edge)

    def edge(self, time, pin, level):
        if pin == OUT:
            self.pads.drive(IN, level)          # the wire to the other channel
            if not level and time >= self.free:
                self.free = time + 9.5 * self.bit
                self.starts.append(time)
                cocotb.start_soon(self.byte())

    async def byte(self):
        await Timer(round(1.5 * self.bit), unit="ns")
        value = 0
        for n in range(8):
            value |= self.pads.level[OUT] << n
            await Timer(round(self.bit), unit="ns")
        assert self.pads.level[OUT], "stop bit missing"
        self.bytes.append(value)


async def link(dut, baud, messages, gap_us):
    """Send each message, wait gap_us after it, and return what both receivers got."""
    pads, client = await boot(dut)
    period = round(chip.CLOCK_HZ / baud)
    receiver = Receiver(pads, 1e9 / baud)

    @resume
    async def pause(us):
        await Timer(round(us), unit="us")

    @bridge
    def host():
        load(client, 0, program("uart_tx_8n1_proto"), 1, period, first=True, exact=True)
        load(client, 1, program("uart_rx_stream_8n1_proto"), 1, period, first=True, exact=True,
             first_delay=period // 2)
        pause(12e6 / baud)                      # the receiver first waits for a quiet line
        heard = []
        for message in messages:
            put(client, 0, message)
            heard += get(client, 1, len(message), polls=4000)
            pause(gap_us)
        for channel in (0, 1):
            healthy(client, channel)
        return bytes(heard)
    return receiver, await host()


@cocotb.test()
async def midi(dut):
    receiver, heard = await link(dut, 31_250, [MIDI], 100)
    assert bytes(receiver.bytes) == heard == MIDI, (receiver.bytes, heard)


@cocotb.test()
async def modbus(dut):
    """At 115,200 baud. No gap inside a message may reach 1.5 characters; above 19,200 baud 1.75 ms must separate them."""
    messages = [data + crc16(data) for data in MODBUS]
    assert messages[0][-2:] == crc16(messages[0][:-2]) and crc16(b"\x01\x04\x02\xff\xff") == b"\xb8\x80", "known answer"
    receiver, heard = await link(dut, 115_200, messages, 1750)
    assert bytes(receiver.bytes) == heard == b"".join(messages), (receiver.bytes, heard)
    character, size = 1e9 / 115_200 * 10, len(messages[0])
    steps = [b - a - character for a, b in zip(receiver.starts, receiver.starts[1:])]
    between = steps.pop(size - 1)
    assert max(steps) < 1.5 * character, f"gap of {max(steps):.0f} ns inside a message"
    assert between > 1_750_000, f"only {between:.0f} ns between messages"
    dut._log.info(f"longest gap inside a message {max(steps) / character:.2f} characters, between {between / 1e6:.2f} ms")
