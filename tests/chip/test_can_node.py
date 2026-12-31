"""A whole CAN node on one channel, 60 MHz, against the independent controllers of test_can.py.

Where only the chip acknowledges, a missing acknowledgement is an error at the sender. Where another node does too,
a late one breaks the end of the frame.
"""
from collections import Counter
import os

os.environ["USB_CLOCK_HZ"] = "60000000"
import test_can as can  # noqa: E402
from test_can import Bus, Node, Timer, bridge, boot, cocotb, healthy, mutate  # noqa: E402
from surprise import chip  # noqa: E402
import can_node  # noqa: E402
from proto_asm import make_images  # noqa: E402

TXD, RXD, LONG = 0, 1, can.LONG
FRAMES = [(0x2A5, [0x00, 0xFF, 0x55, 0x01, 0x80, 0xF8, 0x07, 0x3C]), (0x7EF, []), (0x000, [0x01] + [0xE1] * 7),
          (0x123, [0xAA]), (0x555, [0, 0]), (0x001, [1, 2, 3]), (0x400, [0xFF] * 4), (0x3FF, [0] * 5),
          (0x6A1, [9, 8, 7, 6, 5, 4]), (0x0F0, [0x10, 0x20, 0x30, 0x40, 0x50, 0x60, 0x70]),
          (LONG | 0x12345678, [0xDE, 0xAD]), (LONG, []), (LONG | 0x1FFFFFFF, [0xFF] * 8), (LONG | 0x0AAAAAAA, [0] * 8), (LONG | 0x15555555, [1])]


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
    ours.pads = pads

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
    assert ours.received == FRAMES, [(hex(i), d) for i, d in ours.received]
    await bridge(healthy)(ours.client, 0)


async def finished(ours, bit, count, bits=6000):
    """Wait until the chip has sent this many frames in all."""
    for _ in range(bits // 20):
        await Timer(round(20 * bit), unit="ns")
        await bridge(ours.poll)()
        if len(ours.sent) >= count:
            return
    raise AssertionError(f"sent {len(ours.sent)} of {count}")


@cocotb.test(timeout_time=100, timeout_unit="ms")
@cocotb.parametrize(rate=[125, 500], error=[0.005, -0.005])
async def sends(dut, rate, error):
    """All frames queued at once go out in order, with bits of the right length."""
    ours, (a, b), bit = await start(dut, rate, error)
    a.ack = True
    for frame in FRAMES:
        await bridge(ours.send)(*frame)
    await finished(ours, bit, len(FRAMES))
    assert ours.sent == FRAMES and not ours.received and not ours.waiting, (ours.sent, ours.received)
    assert a.received == b.received == FRAMES and not a.errors and not b.errors, (a.errors, b.errors)
    edges = [at for at, pin, _ in ours.pads.log if pin == TXD]
    drift, widths = 0.0, Counter()
    for begin, end in zip(edges, edges[1:]):
        if end - begin < 6 * bit:
            count = round((end - begin) / bit)
            widths[count, round((end - begin - count * 1e6 / rate) * 0.06)] += 1
            drift = max(drift, abs((end - begin) / bit - count) / count)
    dut._log.info(f"SENT BITS within {100 * drift:.2f}%, by (bits, clocks too long): {sorted(widths.items())}")
    assert drift < 0.006, drift
    await bridge(healthy)(ours.client, 0)


@cocotb.test(timeout_time=100, timeout_unit="ms")
@cocotb.parametrize(rate=[125, 500])
async def arbitrates(dut, rate):
    """Both have a frame waiting when a third ends. The loser receives the winner's, acknowledges it, and sends its own next."""
    ours, (a, b), bit = await start(dut, rate, 0.001)
    long = 0x155 << 18 | LONG
    first = (0x100, [1, 2, 3])
    for mine, rival in ((0x155, 0x154), (0x155, 0x156), (0x7FF, 0x7FE), (0x400, 0x000), (long | 5, long | 4), (long | 0x3FFFF, long | 0x3FFFE),
                        (long | 5, long | 6), (long, 0x155), (0x155, long), (long, 0x154), (LONG | 0x1FFFFFFF, LONG)):
        a.received.clear(), b.received.clear(), ours.received.clear(), ours.sent.clear()
        a.ack = b.ack = False                   # the chip alone must acknowledge: a and b complain if it does not
        b.pending.append(first)
        await Timer(round(30 * bit), unit="ns")
        a.pending.append((rival, [0xAB, 0xCD]))
        b.ack = True                            # by now it is sending
        await bridge(ours.send)(mine, [9])
        await finished(ours, bit, 1)
        await idle((a, b), bit)
        await bridge(ours.poll)()
        assert ours.sent == [(mine, [9])] and ours.received == [first, (rival, [0xAB, 0xCD])], (hex(mine), ours.sent, ours.received)
        order = [frame[0] for frame in b.received]
        wins = {(0x155, 0x156), (long | 5, long | 6), (0x155, long)}
        assert order == ([mine, rival] if (mine, rival) in wins else [rival, mine]), [hex(i) for i in order]
        assert not a.errors and not b.errors, (hex(mine), hex(rival), a.errors, b.errors)
    await bridge(healthy)(ours.client, 0)


@cocotb.test(timeout_time=100, timeout_unit="ms")
async def repeats_until_acknowledged(dut):
    ours, (a, b), bit = await start(dut, 500)
    await bridge(ours.send)(0x321, [7])
    await Timer(round(400 * bit), unit="ns")
    await bridge(ours.poll)()
    assert not ours.sent and ours.waiting == 1 and len(a.received) >= 4, (ours.sent, a.received)
    a.ack = True
    await finished(ours, bit, 1)
    await Timer(round(200 * bit), unit="ns")
    seen = len(a.received)
    await Timer(round(200 * bit), unit="ns")
    assert len(a.received) == seen and set(map(str, a.received)) == {str((0x321, [7]))} and not ours.waiting
    # Giving up: a swap at a safe point, between two tries, throws the queue away.
    a.ack = False
    await bridge(ours.send)(0x322, [])
    await Timer(round(200 * bit), unit="ns")

    @bridge
    def give_up():
        ours.client.start(make_images(can_node.program(), 56, 0, 1 - ours.client.basic_status(0)["bank"], 9,
                                      **ours.timing(60_000_000, 500_000)), flush=1)
    await give_up()
    a.received.clear()
    a.ack = True
    await bridge(ours.send)(0x323, [1])
    await finished(ours, bit, 2)
    assert a.received == [(0x323, [1])] and not a.errors, (a.received, a.errors)
    await bridge(healthy)(ours.client, 0)


@cocotb.test(timeout_time=100, timeout_unit="ms")
async def acknowledges_only_what_is_right(dut):
    """Damaged frames and remote frames. Raw line bits, so that anything can be sent."""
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
    for at in (14, 30, 33, 36, 45):
        wrong = list(extended)
        wrong[at] ^= 1
        cases.append(can.with_stuffing(wrong + can.remainder(extended)) + [1])
    cases.append(line(good)[:-1] + [0])                         # a dominant CRC delimiter
    for case in cases:
        await raw(case)
        await raw(line(good))                                   # and the next good one is received
    assert acknowledged == [True] + [False, True] * len(cases), "".join("FT"[a] for a in acknowledged)
    await raw(line(body(0x111, [], remote=1, length=5)))        # a remote frame
    await raw(line(body(0x112, [1, 2, 3, 4, 5, 6, 7, 8], length=13)))      # lengths over 8 mean 8
    await raw(line(extended))
    await raw(line(extended[:32] + [1, 0, 0] + can.bits_of(8, 4)))          # a remote frame with a 29-bit identifier
    assert acknowledged[-4:] == [True] * 4
    await bridge(ours.poll)()
    assert ours.received == [(0x2A5, [0x55, 0x12])] * (len(cases) + 1) + [(0x111, 5), (0x112, [1, 2, 3, 4, 5, 6, 7, 8]),
        (LONG | 0x2A5 << 18 | 0x12345, [0x77]), (LONG | 0x2A5 << 18 | 0x12345, 8)]
    await bridge(healthy)(ours.client, 0)


@cocotb.test(timeout_time=100, timeout_unit="ms")
@cocotb.parametrize(fault=["silent", "unchecked", "no_resync"])
async def mistakes_are_noticed(dut, fault):
    """Each wrong program must fail in the way its fault predicts."""
    good = can_node.program()
    text = {"silent": lambda: mutate(good, "PIN 1, 0, 1", "PIN 1, 1, 1"),
            "unchecked": lambda: mutate(good, "JNOT CHECKED bad", "JIF CHECKED bad"),
            "no_resync": lambda: mutate(good, "WAITPINT 1, 0", "WAIT")}[fault]()
    ours, (a, b), bit = await start(dut, 500, 0.012 if fault == "no_resync" else 0.0, text)
    a.pending += FRAMES[:3]
    await Timer(round(600 * bit), unit="ns")
    assert a.errors, "not noticed"


@cocotb.test(timeout_time=100, timeout_unit="ms")
@cocotb.parametrize(guarded=[True, False])
async def quiet_while_replaced(dut, guarded):
    """Two other nodes talk while the program is loaded again and swapped, three times. Without its second half the
    node may miss frames, but must not disturb any. The program without its check for that half does, so the test can fail."""
    good = can_node.program()
    text = good if guarded else mutate(good, "JBIT 9, 1, bad", "NOP")
    ours, (a, b), bit = await start(dut, 500, 0.0, text)
    b.ack = True
    a.pending += FRAMES * 6

    @bridge
    def replace(tag):
        ours.client.start(make_images(text, 56, 0, 1 - ours.client.basic_status(0)["bank"], tag, **ours.timing(60_000_000, 500_000)), max_tries=2000)
    for tag in (5, 6, 7):
        await replace(tag)
        await Timer(round(100 * bit), unit="ns")
    traffic = bool(a.pending)
    await idle((a, b), bit)
    assert traffic, "the frames ended before the last swap"
    if not guarded:
        assert a.errors or b.errors, "not noticed"
        return
    assert not a.errors and not b.errors and b.received == FRAMES * 6, (a.errors, b.errors)
    await bridge(ours.poll)()
    assert not ours.damaged and len(FRAMES) < len(ours.received) and ours.received[-len(FRAMES):] == FRAMES, ours.received
    assert all(frame in FRAMES for frame in ours.received)
    await bridge(healthy)(ours.client, 0)
