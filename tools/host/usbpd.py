"""USB Power Delivery host side for programs/usbpd_sink.asm: 4b5b, CRC-32, messages and a small sink.

The chip only times the wire. Everything about meaning is here. The host must answer a good message
with GoodCRC within 195 us, so run this on a microcontroller beside the chip, not across USB.
"""
import zlib
from collections import namedtuple

CODES = [0x1E, 0x09, 0x14, 0x15, 0x0A, 0x0B, 0x0E, 0x0F, 0x12, 0x13, 0x16, 0x17, 0x1A, 0x1B, 0x1C, 0x1D]
SYNC1, SYNC2, RST1, RST2, EOP = 0x18, 0x11, 0x07, 0x19, 0x0D


def bits(value, width=5):
    """Least significant first, the order on the wire."""
    return "".join(str(value >> n & 1) for n in range(width))


def ordered(*codes):
    return "".join(bits(code) for code in codes)


SOP = ordered(SYNC1, SYNC1, SYNC1, SYNC2)
HARD_RESET = ordered(RST1, RST1, RST1, RST2)

# Message types. Data messages carry objects; control messages do not.
GOODCRC, ACCEPT, REJECT, PS_RDY, GET_SINK_CAP, WAIT, SOFT_RESET, NOT_SUPPORTED = 1, 3, 4, 6, 8, 12, 13, 16
SOURCE_CAPABILITIES, REQUEST, SINK_CAPABILITIES = 1, 2, 4


class Message(namedtuple("Message", "header objects good")):
    type = property(lambda self: self.header & 31)
    revision = property(lambda self: self.header >> 6 & 3)
    id = property(lambda self: self.header >> 9 & 7)
    count = property(lambda self: self.header >> 12 & 7)
    extended = property(lambda self: self.header >> 15)

    def is_data(self, kind):
        return bool(self.count) and self.type == kind

    def is_control(self, kind):
        return not self.count and not self.extended and self.type == kind


def header(kind, message_id, count=0, revision=1):
    """A sink's header: port data role UFP and power role sink are both 0."""
    return kind | revision << 6 | message_id << 9 | count << 12


def frame(head, objects=()):
    """The bytes to queue for the program: byte count, bit count, then 7 bits to a byte."""
    body = head.to_bytes(2, "little") + b"".join(o.to_bytes(4, "little") for o in objects)
    body += zlib.crc32(body).to_bytes(4, "little")
    line = SOP + "".join(bits(CODES[byte & 15]) + bits(CODES[byte >> 4]) for byte in body) + bits(EOP)
    if len(line) > 255:
        raise ValueError("the program sends at most four data objects")
    packed = [int(line[at:at + 7].ljust(7, "0") + "1", 2) for at in range(0, len(line), 7)]
    return bytes([len(packed) + 1, len(line), *packed])


class Decoder:
    """Turns the program's samples back into messages. feed() takes any number of bytes."""

    def __init__(self):
        self.last, self.window, self.symbols = 0, "", None

    def feed(self, data):
        found = []
        for byte in data:
            for n in range(7, -1, -1):
                sample = byte >> n & 1
                found += self._bit("1" if sample == self.last else "0")
                self.last = sample
        return found

    def _bit(self, bit):
        self.window = (self.window + bit)[-20:]
        if self.window == SOP:                   # also drops a message that was cut short
            self.symbols, self.part = [], ""
            return []
        if self.window == HARD_RESET:
            self.symbols = None
            return ["hard reset"]
        if self.symbols is None:
            return []
        self.part += bit
        if len(self.part) < 5:
            return []
        code, self.part = int(self.part[::-1], 2), ""
        if code in CODES:
            self.symbols.append(CODES.index(code))
            if len(self.symbols) > 2 * (2 + 7 * 4 + 4):
                self.symbols = None
            return []
        nibbles, self.symbols = self.symbols, None
        if code != EOP or len(nibbles) % 2 or len(nibbles) < 12:
            return []
        body = bytes(low | high << 4 for low, high in zip(nibbles[::2], nibbles[1::2]))
        head = int.from_bytes(body[:2], "little")
        objects = [int.from_bytes(body[at:at + 4], "little") for at in range(2, len(body) - 4, 4)]
        good = (zlib.crc32(body[:-4]).to_bytes(4, "little") == body[-4:]
                and len(body) == 6 + 4 * (head >> 12 & 7))
        return [Message(head, objects, good)]


def fixed_supplies(objects):
    """(position, millivolts, milliamps) of each fixed supply in a Source_Capabilities."""
    return [(position, (o >> 10 & 1023) * 50, (o & 1023) * 10)
            for position, o in enumerate(objects, 1) if not o >> 30]


class Sink:
    """Asks for the highest voltage up to max_mv. handle() returns the frames to queue, in order."""

    def __init__(self, max_mv=9000, max_ma=1500):
        self.max_mv, self.max_ma = max_mv, max_ma
        self.reset()

    def reset(self):
        self.tx_id, self.rx_id, self.revision = 0, None, 1
        self.pending, self.tries = None, 0      # our message that awaits its GoodCRC
        self.offers, self.request, self.accepted, self.ready = [], None, False, False

    def _send(self, kind, objects=()):
        self.pending = frame(header(kind, self.tx_id, len(objects), self.revision), objects)
        self.tries = 0
        return self.pending

    def timeout(self):
        """Call if no GoodCRC has come 1 ms after our message (tReceive). Returns frames to queue."""
        if not self.pending or self.tries >= (2 if self.revision == 2 else 3):
            self.pending = None
            return []
        self.tries += 1
        return [self.pending]

    def handle(self, message):
        if message == "hard reset":
            self.reset()
            return []
        if not message.good:
            return []                            # no GoodCRC: the source repeats it
        if message.is_control(GOODCRC):
            if self.pending and message.id == self.tx_id:
                self.pending, self.tx_id = None, (self.tx_id + 1) & 7
            return []
        self.revision = min(message.revision, 2)
        if message.is_control(SOFT_RESET):
            self.tx_id, self.rx_id = 0, None
        answer = [frame(header(GOODCRC, message.id, 0, self.revision))]
        if message.id == self.rx_id:
            return answer                        # a repeat: acknowledge it, act once
        self.rx_id = message.id
        if message.is_data(SOURCE_CAPABILITIES):
            self.offers = fixed_supplies(message.objects)
            position, mv, ma = max((s for s in self.offers if s[1] <= self.max_mv), key=lambda s: s[1])
            current = min(ma, self.max_ma) // 10
            self.request = position << 28 | 1 << 24 | current << 10 | current
            self.accepted = self.ready = False
            answer.append(self._send(REQUEST, [self.request]))
        elif message.is_control(ACCEPT):
            self.accepted = True
        elif message.is_control(PS_RDY):
            self.ready = self.accepted
        elif message.is_control(SOFT_RESET):
            answer.append(self._send(ACCEPT))
        elif message.is_control(GET_SINK_CAP):
            current = self.max_ma // 10
            answer.append(self._send(SINK_CAPABILITIES, [100 << 10 | current]))     # 5 V
        elif message.type != REJECT and self.revision == 2 and not message.is_control(WAIT):
            answer.append(self._send(NOT_SUPPORTED))
        return answer


def settings(clock_hz=60_000_000):
    """The timer settings. The program's instruction times are part of its timing, so only 60 MHz."""
    if clock_hz != 60_000_000:
        raise ValueError("usbpd_sink.asm is timed for a 60 MHz clock")
    return dict(period=50, first_delay=47, width=32, lsb_first=False)


def serve(client, channel, sink, ready, running):
    """The host loop. ready(): the status wire uo[2 + channel]. running(): whether to carry on."""
    decoder = Decoder()
    while running():
        if not ready():
            continue
        for message in decoder.feed([client.get_byte(channel)]):
            for out in sink.handle(message):
                client.put_bytes(channel, out)
