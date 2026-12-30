"""Review 5 reproducers at the chip's pins, 60 MHz. Each has a control, a case that always passed.

Those named limit_ still fail: they are limits of programs/can_node.asm, whose two halves are full. docs/review-findings-5.md
describes them, and cocotb counts them as passed for as long as they fail.
"""
import os

os.environ["USB_CLOCK_HZ"] = os.environ["ETH_CLOCK_HZ"] = "60000000"
import test_can as can  # noqa: E402
from surprise import now  # noqa: E402
from test_can import Timer, bridge, cocotb, healthy  # noqa: E402
import can_node  # noqa: E402
import test_can_node as node_bench  # noqa: E402
from test_can_node import FRAMES, idle, start  # noqa: E402

MS = dict(timeout_time=200, timeout_unit="ms")


def line(body, crc=None):
    """Line bits from the start bit to the CRC, without the delimiter."""
    return can.with_stuffing(body + (crc or can.remainder(body)))


def body(ident, data):
    return [0] + can.bits_of(ident, 11) + [0, 0, 0] + can.bits_of(len(data), 4) + [b for byte in data for b in can.bits_of(byte, 8)]


async def raw(node, bit, levels, rest=13):
    for level in levels:
        node.set(level)
        await Timer(round(bit), unit="ns")
    node.set(1)
    await Timer(round(rest * bit), unit="ns")


@cocotb.test(**MS)
@cocotb.parametrize(frames=[20, 165])
async def can_unread_frames_stay_whole(dut, frames):
    """The host is slow. Frames may be lost, but what it does get must be what was sent. 20 is the control."""
    ours, (a, b), bit = await start(dut, 500)
    sent = [(0x100 + n, [n, 255 - n, 0x55, n ^ 0xAA, 1, 2, n]) for n in range(frames)]
    b.ack = True
    a.pending += sent
    await idle((a, b), bit)
    for _ in range(8):
        if not a.pending:
            break
        await idle((a, b), bit)
    assert b.received == sent and not a.errors
    await bridge(ours.poll)()
    wrong = [f for f in ours.received if f not in sent]
    cocotb.log.info("%d of %d frames, wrong: %s", len(ours.received), frames, wrong)
    assert not wrong


async def _can_errors_after_the_crc(dut, fault):
    """A frame that every other node must refuse, sent again as the standard asks, reaches the host once. none is the control."""
    ours, (a, b), bit = await start(dut, 500)
    for node in (a, b):
        node.quantum = 1e6              # they only lend their wires
    await Timer(1, unit="ms")
    if fault == "stuff":                # a CRC ending in five equal bits, whose stuffed bit is then wrong
        data = next([n, m] for n in range(256) for m in range(256)
                    if line(body(0x123, [n, m]))[-6:] == [1, 1, 1, 1, 1, 0])
    else:
        data = [0x55, 0x12]
    good = line(body(0x123, data))
    flag = [0] * 6                      # another node's error flag, then eight recessive bits
    if fault == "delimiter":
        await raw(a, bit, good + flag + [0], 20)
    elif fault == "stuff":
        await raw(a, bit, good[:-1] + [1, 1] + flag, 20)
    elif fault == "eof":                # some other node saw a CRC error: its flag follows the ACK delimiter
        await raw(a, bit, good + [1, 1, 1] + flag, 20)
    await raw(a, bit, good + [1])
    await bridge(ours.poll)()
    assert ours.received == [(0x123, data)], ours.received


@cocotb.test(**MS)
@cocotb.parametrize(fault=["none"])
async def can_errors_after_the_crc(dut, fault):
    await _can_errors_after_the_crc(dut, fault)


@cocotb.test(expect_fail=True, **MS)
@cocotb.parametrize(fault=["delimiter", "stuff", "eof"])
async def limit_errors_after_the_crc(dut, fault):
    """The host gets the frame twice."""
    await _can_errors_after_the_crc(dut, fault)


@cocotb.test(**MS)
@cocotb.parametrize(rate=[50, 125, 250, 400, 500, 2000 / 3], error=[0.0, 0.005, -0.005])
async def can_back_to_back_at_every_rate(dut, rate, error):
    """Rates that can_timing accepts. 125 and 500 are the controls. It used to accept 600, 800 and 1000, which lose frames."""
    for wrong in (1000 / 3, 600, 800, 1000):
        try:
            can_node.CanNode.timing(60_000_000, wrong * 1000)
        except ValueError:
            continue
        raise AssertionError(f"{wrong} accepted")
    ours, (a, b), bit = await start(dut, rate, error)
    b.ack = True
    a.pending += FRAMES
    await idle((a, b), bit)
    assert b.received == FRAMES and not a.errors and not b.errors, (a.errors, b.errors)
    await bridge(ours.poll)()
    missing = [hex(f[0]) for f in FRAMES if f not in ours.received]
    assert ours.received == FRAMES, f"{len(missing)} of {len(FRAMES)} missing: {missing}"


class Clocked:
    """Notes when a node's bits begin. The node calls set() once at each."""
    def __init__(self, node):
        self.at, self.node, inner = 0, node, node.set

        def noted(level):
            self.at = now()
            inner(level)
        node.set = noted


async def _can_rival_starts_just_before(dut, rate, error, pair):
    """A rival's start bit up to a bit before the chip's. Whoever wins, no frame may be damaged.
    The stuffed pair of identifiers first differs at a 0 of the rival's that a stuffed 1 follows."""
    ours, (a, b), bit = await start(dut, rate, error)
    b.ack = True
    beat, clock = Clocked(a), 1000 / 60
    ids = dict(zigzag=(0x155, 0x2AA), stuffed=(0x001, 0x080))[pair]
    rival, mine = (ids[0], [0xAB, 0x0F]), (ids[1], [9])
    falls = []
    pads = a.bus.pads
    pads.listeners.append(lambda t, pin, level: falls.append(t) if pin == node_bench.TXD and not level else None)

    async def attempt(begin, with_rival_at=None):
        """The chip is asked to send at `begin`. Returns the outcome and when its start bit fell."""
        for log in (a.received, b.received, a.errors, b.errors, falls):
            log.clear()
        await Timer(round(begin - now()), unit="ns")
        sending = cocotb.start_soon(bridge(ours.send)(*mine))
        if with_rival_at:
            await Timer(round(with_rival_at - bit / 2 - now()), unit="ns")
            a.pending.append(rival)
        await sending
        result = None
        for _ in range(100):
            await Timer(round(10 * bit), unit="ns")
            result = result or await bridge(ours.poll)()
            if result and not a.pending and not a.active and not b.active:
                break
        await Timer(round(25 * bit), unit="ns")
        return result

    a.ack = True
    begin = round((now() + 1000) / 100) * 100
    assert await attempt(begin) == "acknowledged"
    delay = falls[0] - begin                                    # from the request to the start bit
    a.ack, tally, bad = False, {}, []
    span = round(bit / clock)
    for late in sorted({*range(0, span, span // 8), *range(round(0.3 * span), round(0.5 * span), span // 120)}):      # clocks from the rival's start bit to the chip's
        whole = 16 * round(a.quantum, 3)
        boundary = beat.at + whole * (int((delay + 3 * bit) / whole) + 2)
        result = await attempt(boundary + late * clock - delay, boundary)
        what = result if not (a.errors or b.errors) else "damaged"
        tally.setdefault(what, []).append(late)
        if what not in ("acknowledged", "arbitration lost") or a.pending:
            bad.append((late, result, list(a.errors), list(b.errors)))
            a.pending.clear()
            await Timer(round(40 * bit), unit="ns")
            await bridge(ours.poll)()
    cocotb.log.info("rate %s error %s, %d clocks a bit: %s", rate, error, span, tally)
    assert not bad, bad


@cocotb.test(**MS)
@cocotb.parametrize(rate=[125, 500], error=[0.0, 0.005], pair=["zigzag", "stuffed"])
async def can_rival_starts_just_before(dut, rate, error, pair):
    await _can_rival_starts_just_before(dut, rate, error, pair)


@cocotb.test(expect_fail=True, **MS)
@cocotb.parametrize(rate=[125, 500], error=[-0.005], pair=["zigzag", "stuffed"])
async def limit_rival_starts_just_before(dut, rate, error, pair):
    """Both frames are spoilt when a slightly fast rival starts at just the wrong moment."""
    await _can_rival_starts_just_before(dut, rate, error, pair)


@cocotb.test(**MS)
@cocotb.parametrize(length=[0, 5])
async def can_remote_frame_with_a_length(dut, length):
    """A remote frame asks for a length but carries no data, whatever the length. 0 is the control."""
    ours, (a, b), bit = await start(dut, 500)
    a.ack = b.ack = True
    await bridge(ours.send)(0x111, [0] * length, remote=True)
    result = None
    for _ in range(60):
        await Timer(round(10 * bit), unit="ns")
        result = result or await bridge(ours.poll)()
    raw_bits = can_node.can_frame.line_bits(0x111, [0] * length, True)
    assert result == "acknowledged"
    want = can.with_stuffing([0] + can.bits_of(0x111, 11) + [1, 0, 0] + can.bits_of(length, 4)
                             + can.remainder([0] + can.bits_of(0x111, 11) + [1, 0, 0] + can.bits_of(length, 4))) + [1, 1]
    assert raw_bits == want, (len(raw_bits), len(want))


@cocotb.test(**MS)
@cocotb.parametrize(size=[1472, 1473])
async def oversized_ping_does_not_stop_the_host(dut, size):
    """One byte over the longest frame. No answer is needed, but the ping after it must get one. 1472 is the control."""
    # tools/host has a test_network too.
    from importlib.util import module_from_spec, spec_from_file_location
    from pathlib import Path
    spec = spec_from_file_location("chip_test_network", Path(__file__).with_name("test_network.py"))
    net = module_from_spec(spec)
    spec.loader.exec_module(net)
    _, bursts, control, software = await net.start(dut)
    running = cocotb.start_soon(software())
    await net.wire.transmit(dut, net.ping(1, bytes(size)))
    await Timer(30, unit="ms")
    had = len(net.answers(bursts))
    assert had == (size == 1472) and not running.done(), "the host software has stopped"
    data = net.random.randbytes(32)
    await net.wire.transmit(dut, net.ping(2, data))
    net.read_reply(await net.next_answer(bursts, had, 10), 2, data)
    await net.finish(running, control)


@cocotb.test(**MS)
async def repeater_survives_a_stopped_port(dut):
    """Port 1 is paused until every queue is full. What comes out later must be whole frames in order, both ways after that."""
    import random
    import test_repeater as rep
    random.seed(55)
    client, (here, there) = await rep.start(dut)
    await bridge(client.control)(1, enabled=False)
    sent = [random.randbytes(size) for size in (1514, 700, 60, 1000, 333, 1514, 61, 90, 800, 60)]
    for frame in sent:
        await here.send(frame)
    await bridge(client.control)(1, enabled=True)
    await Timer(8, unit="ms")
    got = there.heard()
    cocotb.log.info("kept %s of %s", [len(f) for f in got], [len(f) for f in sent])
    rest = iter(sent)
    assert got and len(got) < len(sent) and all(f in rest for f in got)
    more = [random.randbytes(200), random.randbytes(1514)]
    await here.send(more[0])
    await Timer(1, unit="ms")
    await there.send(more[1])
    await Timer(3, unit="ms")
    assert there.heard()[-1] == more[0] and here.heard() == [more[1]]
    await rep.healthy(client)


async def _can_frame_repeated_after_an_error_frame(dut, cut):
    """A frame cut short by an error flag, then sent again after the delimiter and intermission. 0, no error frame, is the control."""
    ours, (a, b), bit = await start(dut, 500)
    for node in (a, b):
        node.quantum = 1e6              # they only lend their wires
    await Timer(1, unit="ms")
    data = [0x55, 0x12, 0x6B, 4, 5, 6, 7, 0x80]
    good = line(body(0x2A5, data))
    if cut:
        await raw(a, bit, good[:cut] + [0] * 6, 8 + 3)
    acknowledged = []
    for level in good + [1]:
        a.set(level)
        await Timer(round(bit), unit="ns")
    a.set(1)
    await Timer(round(0.6 * bit), unit="ns")
    acknowledged.append(not a.bus.level)
    await Timer(round(30 * bit), unit="ns")
    await bridge(ours.poll)()
    assert acknowledged == [True] and ours.received == [(0x2A5, data)], (acknowledged, ours.received)


@cocotb.test(**MS)
@cocotb.parametrize(cut=[0])
async def can_frame_repeated_after_an_error_frame(dut, cut):
    await _can_frame_repeated_after_an_error_frame(dut, cut)


@cocotb.test(expect_fail=True, **MS)
@cocotb.parametrize(cut=[12, 25, 60])
async def limit_frame_repeated_after_an_error_frame(dut, cut):
    """The repeat is missed."""
    await _can_frame_repeated_after_an_error_frame(dut, cut)


@cocotb.test(**MS)
async def link_restarts_cleanly_as_documented(dut):
    """Link off, both programs replaced with their queues flushed, link on: at any moment of a crossing frame, later frames are whole."""
    import random
    import test_repeater as rep
    random.seed(56)
    client, sides = await rep.start(dut)
    text = rep.wire.quick(rep.PROGRAM)

    @bridge
    def restart(tag):
        for channel in (0, 1):
            client.line_word(10, 0b0011, channel)
        for channel in (0, 1):
            bank = int(not client.status(channel)["bank"])
            client.start(two_halves(text, channel, bank, tag + channel, rep.wire.PERIOD), flush=3)
        for channel in (0, 1):
            client.line_word(10, 0b1011, channel)
    for number, wait in enumerate((0, 20, 60, 110, 300, 700)):      # us after a frame of 1.2 ms begins to be passed on
        await sides[0].send(random.randbytes(1514))
        await sides[0].send(random.randbytes(300))
        await Timer(wait * 1000 + 1, unit="ns")
        await restart(10 + 2 * number)
        await Timer(300, unit="us")
        for side in sides:
            side.bursts.clear()
        frames = [random.randbytes(77), random.randbytes(500)]
        for frame in frames:
            await sides[0].send(frame)
        await sides[1].next(1, 1500)
        assert sides[1].heard() == frames, number
        await sides[1].send(frames[1])
        await Timer(900, unit="us")
        assert sides[0].heard() == [frames[1]], number
    await rep.healthy(client)


def two_halves(text, channel, bank, tag, period):
    from proto_asm import make_images
    return make_images(text, 64, channel, bank, tag=tag, period=period)
