"""A whole CAN node on one channel, 60 MHz, against the independent controllers of test_can.py.

Where only the chip acknowledges, a missing acknowledgement is an error at the sender. Where another node does too,
a late one breaks the end of the frame.
"""
import os

os.environ["USB_CLOCK_HZ"] = "60000000"
import test_can as can  # noqa: E402
from test_can import Bus, Node, Timer, bridge, boot, cocotb, healthy, mutate  # noqa: E402
from surprise import chip  # noqa: E402
import can_node  # noqa: E402

TXD, RXD = 0, 1
FRAMES = [(0x2A5, [0x00, 0xFF, 0x55, 0x01, 0x80, 0xF8, 0x07, 0x3C]), (0x7EF, []), (0x000, [0x01] + [0xE1] * 7),
          (0x123, [0xAA]), (0x555, [0, 0]), (0x001, [1, 2, 3]), (0x400, [0xFF] * 4), (0x3FF, [0] * 5),
          (0x6A1, [9, 8, 7, 6, 5, 4]), (0x0F0, [0x10, 0x20, 0x30, 0x40, 0x50, 0x60, 0x70])]


class NodeBus(Bus):
    async def deliver(self, level):
        await Timer(can.LOOP_DELAY, unit="ns")
        self.pads.drive(RXD, level)


async def start(dut, rate, error=0.0, text=None):
    can.TXD = TXD               # the shared bus model looks at this pin
    pads, client = await boot(dut)
    pads.drive(RXD, 1)
    bus = NodeBus(pads)
    bit = 1e6 / rate
    nodes = [Node(bus, bit * (1 + error), "A", acknowledge=False), Node(bus, bit * (1 - error), "B", acknowledge=False)]
    for node in nodes:
        cocotb.start_soon(node.run())
    ours = can_node.CanNode(client, 0)

    @bridge
    def prepare():
        ours.setup()
        client.control(0)
        chip.load(client, 0, text or can_node.program(), 1, **ours.timing(60_000_000, rate * 1000))
    await prepare()
    await Timer(round(12 * bit), unit="ns")
    return ours, nodes, bit


async def idle(nodes, bit):
    """Wait until nothing is left to send."""
    for _ in range(5000):
        await Timer(round(20 * bit), unit="ns")
        if not any(node.pending or node.active for node in nodes):
            break
    await Timer(round(20 * bit), unit="ns")


@cocotb.test(timeout_time=100, timeout_unit="ms")
@cocotb.parametrize(rate=[125, 500], error=[0.005, -0.005], company=[False, True])
async def acknowledges(dut, rate, error, company):
    """Frames of every length back to back, from a clock half a percent off, alone or with another node that acknowledges."""
    ours, (a, b), bit = await start(dut, rate, error)
    b.ack = company
    a.pending += FRAMES
    await idle((a, b), bit)
    assert not a.errors and not b.errors, (a.errors, b.errors)
    assert a.sent == len(FRAMES) and b.received == FRAMES
    await bridge(ours.poll)()
    assert ours.received == FRAMES, ours.received
    await bridge(healthy)(ours.client, 0)


@cocotb.test(timeout_time=100, timeout_unit="ms")
@cocotb.parametrize(rate=[125, 500])
async def sends_and_arbitrates(dut, rate):
    ours, (a, b), bit = await start(dut, rate, 0.001)

    async def outcome():
        for _ in range(400):
            await Timer(round(5 * bit), unit="ns")
            result = await bridge(ours.poll)()
            if result:
                return result
        raise AssertionError("no outcome")
    a.ack = True
    for frame in FRAMES[:4]:
        await bridge(ours.send)(*frame)
        assert await outcome() == "acknowledged", (a.errors, b.errors)
    assert a.received == b.received == FRAMES[:4]
    a.received.clear(), b.received.clear()
    b.ack = True        # for the frame that beats the chip's, which the chip does not receive
    # While the chip receives a frame, both it and A get one to send. They start together after it.
    for ident, rival, want in ((0x155, 0x154, "arbitration lost"), (0x155, 0x156, "acknowledged")):
        b.pending.append((0x100, [1, 2, 3]))
        await Timer(round(30 * bit), unit="ns")
        a.pending.append((rival, [0xAB]))
        await bridge(ours.send)(ident, [9])
        assert await outcome() == want
        await idle((a, b), bit)
        await bridge(ours.poll)()
    assert ours.received[0] == (0x100, [1, 2, 3]) and (0x156, [0xAB]) in ours.received, ours.received
    assert (0x154, [0xAB]) in b.received and (0x155, [9]) in b.received and (0x156, [0xAB]) in b.received
    # Nobody acknowledges.
    a.ack = b.ack = False
    await bridge(ours.send)(0x321, [])
    assert await outcome() == "no acknowledgement"
    assert not a.errors and not b.errors, (a.errors, b.errors)
    await bridge(healthy)(ours.client, 0)


@cocotb.test(timeout_time=100, timeout_unit="ms")
async def acknowledges_only_what_is_right(dut):
    """Damaged frames, 29-bit identifiers and remote frames. Raw line bits, so that anything can be sent."""
    ours, (a, b), bit = await start(dut, 500)
    acknowledged = []

    async def raw(bits):
        """Send line bits ending with the CRC delimiter, then look at the ACK slot."""
        for level in bits:
            a.set(level)
            await Timer(round(bit), unit="ns")
        a.set(1)
        await Timer(round(0.6 * bit), unit="ns")
        acknowledged.append(not a.bus.level)
        await Timer(round(14.4 * bit), unit="ns")

    def line(body):
        return can.with_stuffing(body + can.remainder(body)) + [1]

    def body(ident, data, remote=0, length=None):
        bits = [0] + can.bits_of(ident, 11) + [remote, 0, 0] + can.bits_of(len(data) if length is None else length, 4)
        return bits + [b for byte in data for b in can.bits_of(byte, 8)]
    for node in (a, b):             # they only lend their wires
        node.quantum = 1e6
    await Timer(1, unit="ms")
    good = body(0x2A5, [0x55, 0x12])
    await raw(line(good))
    cases = []
    for at in (3, 13, 17, 25, 34):                              # one wrong bit in the frame, right CRC for another
        wrong = list(good)
        wrong[at] ^= 1
        cases.append(can.with_stuffing(good[:at] + wrong[at:] + can.remainder(good)) + [1])
    crc = can.remainder(good)
    cases.append(can.with_stuffing(good + crc[:-1] + [1 - crc[-1]]) + [1])          # the last bit of the CRC
    cases.append([0] * 7 + [1] * 12)                            # an error frame
    extended = [0] + can.bits_of(0x2A5, 11) + [1, 1] + can.bits_of(0x12345, 18) + [0, 0, 0] + can.bits_of(1, 4) + can.bits_of(0x77, 8)
    cases.append(line(extended))
    for case in cases:
        await raw(case)
        await raw(line(good))                                   # and the next good one is received
    assert acknowledged == [True] + [False, True] * len(cases), acknowledged
    await raw(line(body(0x111, [], remote=1, length=5)))        # a remote frame
    await raw(line(body(0x112, [1, 2, 3, 4, 5, 6, 7, 8], length=13)))      # lengths over 8 mean 8
    assert acknowledged[-2:] == [True, True]
    await bridge(ours.poll)()
    assert ours.received == [(0x2A5, [0x55, 0x12])] * (len(cases) + 1) + [(0x111, 5), (0x112, [1, 2, 3, 4, 5, 6, 7, 8])]
    await bridge(healthy)(ours.client, 0)


@cocotb.test(timeout_time=100, timeout_unit="ms")
@cocotb.parametrize(fault=["silent", "unchecked", "no_resync"])
async def mistakes_are_noticed(dut, fault):
    """Each wrong program must fail in the way its fault predicts."""
    good = can_node.program()
    text = {"silent": lambda: mutate(good, "PIN 1, 0, 1", "PIN 1, 1, 1"),
            "unchecked": lambda: mutate(good, "JNOT CHECKED bad ", "JIF CHECKED bad  "),
            "no_resync": lambda: mutate(good, "WAITPINT 1, 0", "WAIT")}[fault]()
    ours, (a, b), bit = await start(dut, 500, 0.012 if fault == "no_resync" else 0.0, text)
    a.pending += FRAMES[:3]
    await Timer(round(600 * bit), unit="ns")
    assert a.errors, "not noticed"
