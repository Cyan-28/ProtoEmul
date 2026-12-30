"""CAN 2.0A with programs only: what channel 1 can send and channel 0 can hear.

The bus is the AND of every transmitter. Two other nodes are full CAN controllers
written from the Bosch specification: they stuff, arbitrate, check the CRC,
acknowledge, and resynchronise on falling edges with a 16-quantum bit sampled at 75%.
"""
from surprise import SCALE, Timer, bridge, boot, cocotb, get, healthy, load, mutate, now, program

import can_frame

RXD0, TXD, RXD1 = 0, 4, 5
LONG = 1 << 31        # marks a 29-bit identifier
LOOP_DELAY = 200     # ns through a transceiver, out and back
RATES = {
    125: dict(tx=dict(first_delay=26, period=95), rx=dict(first_delay=156, period=105)),
    500: dict(tx=dict(first_delay=2, period=23), rx=dict(first_delay=36, period=26)),
}
if SCALE == 3:
    RATES = {
        125: dict(tx=dict(first_delay=93, period=281), rx=dict(first_delay=476, period=315)),
        500: dict(tx=dict(first_delay=19, period=69), rx=dict(first_delay=116, period=78)),
    }


class Bus:
    def __init__(self, pads):
        self.pads, self.nodes, self.level = pads, [], 1
        pads.listeners.append(lambda t, pin, v: self.update() if pin == TXD else None)
        self.log = []

    def update(self):
        level = min([self.pads.level[TXD]] + [node.tx for node in self.nodes])
        if level != self.level:
            self.level = level
            self.log.append((now(), level))
            cocotb.start_soon(self.deliver(level))

    async def deliver(self, level):
        await Timer(LOOP_DELAY, unit="ns")
        self.pads.drive(RXD0, level)
        self.pads.drive(RXD1, level)


class Node:
    """An independent CAN controller. errors counts anything a real one would flag."""

    def __init__(self, bus, bit_ns, name, acknowledge=True):
        self.bus, self.quantum, self.name, self.ack = bus, bit_ns / 16, name, acknowledge
        self.tx = 1
        self.pending, self.received, self.errors, self.lost, self.sent = [], [], [], 0, 0
        self.recessive, self.active = 0, False
        self.offset = []
        bus.nodes.append(self)

    async def run(self):
        phase, before = 0, 1
        while True:
            await Timer(round(self.quantum, 3), unit="ns", round_mode="round")
            level = self.bus.level
            phase += 1
            if before and not level:
                if not self.active and self.recessive >= 10:
                    phase = 0                                    # hard synchronisation
                    # With a frame waiting, another node's start bit serves as ours.
                    self.begin(self.pending[0] if self.pending else None)
                    self.tx = 0 if self.pending else 1
                elif self.tx:
                    error = phase if phase <= 8 else phase - 16
                    phase -= max(-3, min(3, error))              # jump width of 3 quanta
            before = level
            if phase == 12:
                self.sample(level)
            if phase >= 16:
                phase = 0
                if not self.active and self.pending and self.recessive >= 11:
                    self.begin(self.pending[0])
                self.set(self.next_bit())

    def set(self, level):
        self.tx = level
        self.bus.update()

    def begin(self, frame):
        self.active, self.raw, self.run_length, self.bits, self.need = True, [], 0, [], None
        self.reply = self.out = None
        if frame:
            identifier, data = frame
            body = [0] + identifier_bits(identifier) + bits_of(len(data), 4)
            for byte in data:
                body += bits_of(byte, 8)
            self.out = with_stuffing(body + remainder(body)) + [1] * 10

    def next_bit(self):
        if not self.active:
            return 1
        if self.reply is not None:
            level, self.reply = self.reply, None
            return level
        index = len(self.raw)
        return self.out[index] if self.out is not None and index < len(self.out) else 1

    def sample(self, level):
        self.recessive = self.recessive + 1 if level else 0
        if not self.active:
            return
        self.raw.append(level)
        if self.need == "end":
            self.tail.append(level)
            if len(self.tail) == 2 and self.out is not None:     # the ACK slot
                if level:
                    self.errors.append("nobody acknowledged")
            if len(self.tail) == 1 and not level:
                self.fail("CRC delimiter")
            elif 2 < len(self.tail) <= 10 and not level:
                self.fail("end of frame")
            elif len(self.tail) == 1 and self.ack and self.out is None and self.good:
                self.reply = 0
            elif len(self.tail) == 10:
                if self.out is None:
                    if self.good:
                        self.received.append(self.frame)
                else:
                    self.sent += 1
                    if self.pending:
                        self.pending.pop(0)
                self.active = False
            return
        if self.out is not None and self.tx != level:
            if self.tx and len(self.bits) <= (32 if self.pending[0][0] & LONG else 12):
                self.lost, self.out = self.lost + 1, None        # carry on as a receiver
            else:
                self.fail("bit error")
                return
        if self.run_length == 5:
            if level == self.last:
                self.fail("stuffing")
                return
            self.last, self.run_length = level, 1
            self.finish()
            return
        self.run_length = self.run_length + 1 if self.bits and level == self.last else 1
        self.last = level
        self.bits.append(level)
        head = 39 if len(self.bits) > 13 and self.bits[13] else 19
        if len(self.bits) == head:
            self.need = head + 15 + (0 if self.bits[head - 7] else 8 * min(8, value_of(self.bits[-4:])))    # a remote frame has no data
        if self.need == len(self.bits) and self.run_length < 5:
            self.finish()

    def finish(self):
        if self.need != len(self.bits):
            return
        body, crc = self.bits[:-15], self.bits[-15:]
        self.good = remainder(body) == crc
        if not self.good:
            self.errors.append("CRC")
        payload = body[39 if body[13] else 19:]
        self.frame = (LONG | value_of(body[1:12] + body[14:32]) if body[13] else value_of(body[1:12]), [value_of(payload[i:i + 8]) for i in range(0, len(payload), 8)])
        self.need, self.tail = "end", []

    def fail(self, why):
        self.errors.append(why)
        self.active, self.recessive = False, 0
        self.out = None


def identifier_bits(identifier):
    """The bits between the start bit and the length."""
    if identifier & LONG:
        return bits_of(identifier >> 18 & 0x7FF, 11) + [1, 1] + bits_of(identifier & 0x3FFFF, 18) + [0, 0, 0]
    return bits_of(identifier, 11) + [0, 0, 0]


def bits_of(value, width):
    return [int(c) for c in f"{value:0{width}b}"]


def value_of(bits):
    return int("".join(map(str, bits)), 2)


def remainder(bits):
    """CRC-15 by long division, not the shift register the host software uses."""
    value = value_of(bits) << 15
    for i in range(value.bit_length() - 1, 14, -1):
        if value >> i & 1:
            value ^= 0b1100010110011001 << (i - 15)
    return bits_of(value, 15)


def with_stuffing(bits):
    text, out = "".join(map(str, bits)), ""
    for c in text:
        out += c
        if out.endswith("00000") and stuffed_run(out) == 5:
            out += "1"
        elif out.endswith("11111") and stuffed_run(out) == 5:
            out += "0"
    return [int(c) for c in out]


def stuffed_run(text):
    return len(text) - len(text.rstrip(text[-1]))


class Can:
    """Host software for both channels."""

    def __init__(self, client):
        self.client, self.unread = client, b""

    def start(self, rate, tag=1, sender=None):
        for channel, name, key in ((0, "can_listen", "rx"), (1, "can_tx", "tx")):
            text = sender if channel and sender else program(name)
            load(self.client, channel, text, tag, first=tag == 1, exact=True, width=8, lsb_first=False, **RATES[rate][key])

    def queue(self, identifier, data, before_last=lambda: None):
        self.bits = can_frame.line_bits(identifier, data)
        self.sent = can_frame.message(self.bits)
        self.client.put_bytes(1, self.sent[:-1])
        before_last()
        self.client.put_bytes(1, self.sent[-1:])

    def result(self):
        reply = get(self.client, 1, 3)
        left = self.client.queues(1)["tx_used"]
        self.client.clear_tx(1)
        return can_frame.outcome(self.bits, len(self.sent) - 1, left, reply)[0]

    def heard(self):
        while 0xFF not in self.unread:
            waiting = self.client.queues(0)["rx_count"]
            self.unread += self.client.get_bytes(0, waiting)
        frame, _, self.unread = self.unread.partition(b"\xff")
        return can_frame.parse(list(frame))



async def setup(dut, rate, error=0.0):
    pads, client = await boot(dut)
    pads.drive(RXD0, 1)
    pads.drive(RXD1, 1)
    bus = Bus(pads)
    bit = 1e6 / rate
    nodes = [Node(bus, bit * (1 + error), "A"), Node(bus, bit * (1 - error), "B")]
    for node in nodes:
        cocotb.start_soon(node.run())
    return pads, nodes, Can(client)


@cocotb.test(timeout_time=100, timeout_unit="ms")
@cocotb.parametrize(rate=[125, 500])
async def frames(dut, rate):
    """Nodes' clocks are 0.1% fast and slow, ten times worse than crystals."""
    pads, (a, b), can = await setup(dut, rate, 0.001)
    message = (0x2A5, [0x00, 0xFF, 0x55, 0x01, 0x80, 0xF8, 0x07, 0x3C])

    @bridge
    def send(identifier, data):
        can.queue(identifier, data)
        heard = can.heard()          # first: its queue is shorter than the longest frame
        return can.result(), heard

    @bridge
    def contend(identifier, data, rival):
        """The frame is waiting while node A sends one of its own, so both start together."""
        can.queue(identifier, data, lambda: a.pending.extend([(0x100, [1, 2, 3]), (rival, [0xAB])]))
        heard = [can.heard(), can.heard()]
        return can.result(), heard
    await bridge(can.start)(rate)
    assert await send(*message) == ("acknowledged", message)
    assert a.received == b.received == [message], (a.received, a.errors, b.errors)
    worst = (0x000, [0x01] + [0xE1] * 7)     # 22 stuffed bits
    assert await send(*worst) == ("acknowledged", worst)
    for node in (a, b):
        node.received.clear()
    # We lose to a lower identifier, and must leave the winner's frame whole.
    assert await contend(0x155, [9], 0x154) == ("arbitration lost", [(0x100, [1, 2, 3]), (0x154, [0xAB])])
    assert b.received == [(0x100, [1, 2, 3]), (0x154, [0xAB])] and a.sent == 2 and not a.lost
    # We win against a higher one, which then sends its frame after ours.
    b.received.clear()
    assert await contend(0x155, [9], 0x156) == ("acknowledged", [(0x100, [1, 2, 3]), (0x155, [9])])
    # Three frames back to back, which outran the host when it read one byte per command.
    assert await bridge(can.heard)() == (0x156, [0xAB])
    assert a.lost == 1 and a.received == [(0x155, [9])]
    assert b.received == [(0x100, [1, 2, 3]), (0x155, [9]), (0x156, [0xAB])], b.received
    assert not a.errors and not b.errors, (a.errors, b.errors)
    # Nobody listening.
    a.ack = b.ack = False
    assert await send(0x321, []) == ("no acknowledgement", (0x321, []))
    await bridge(healthy)(can.client, 0)
    await bridge(healthy)(can.client, 1)
    assert not (await bridge(can.client.basic_status)(0))["rx_overflow"]
    edges = [t for t, _ in pads.edges(TXD)]
    bit = 1e6 / rate
    worst = max(abs((y - x) / bit - round((y - x) / bit)) for x, y in zip(edges, edges[1:]) if y - x < 6 * bit)
    cocotb.log.info(f"{rate} kbit/s: largest edge error {100 * worst:.2f}% of a bit")
    assert worst < 0.001


@cocotb.test(timeout_time=100, timeout_unit="ms")
async def mistakes_are_noticed(dut):
    pads, (a, b), can = await setup(dut, 500)
    good = program("can_tx")

    @bridge
    def contend(tag, text):
        can.start(500, tag, text)
        can.queue(0x155, [9], lambda: a.pending.extend([(0x100, [1, 2, 3]), (0x154, [0xAB])]))

    # A sender that ignores the bus wrecks the frame that should have won.
    await contend(1, mutate(good, "JBIT 0, 0, stop         ; sent recessive", "NOP     ; sent recessive"))
    await Timer(1, unit="ms")
    assert a.errors or b.errors, "a sender without arbitration was not noticed"
    a.pending.clear()
    # The listener has no resynchronisation: a clock 0.4% fast must beat it on a long frame.
    await Timer(1, unit="ms")
    a.errors.clear(), b.errors.clear()

    @bridge
    def listen(tag):
        can.client.control(1, released=False)
        load(can.client, 0, program("can_listen"), tag, first=False, exact=True, width=8, lsb_first=False, **RATES[500]["rx"])
        while can.client.queues(0)["rx_count"]:
            can.client.get_byte(0)
        a.pending.append((0x2A5, [0x55] * 8))
        return can.heard()
    a.quantum *= 0.996
    b.quantum *= 0.996
    assert await listen(2) != (0x2A5, [0x55] * 8), "drift was not noticed"
    assert a.sent and not a.errors and not b.errors, (a.errors, b.errors)
