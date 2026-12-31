"""Host half of programs/can_node.asm: a CAN 2.0 node on one channel, which acknowledges what it receives.

An identifier with LONG set has 29 bits, and any other 11, as in Linux.
"""
from pathlib import Path

from can_frame import crc15, number, stuff
import line_config

LONG = 1 << 31


def program():
    return (Path(__file__).resolve().parents[2] / "programs/can_node.asm").read_text(encoding="utf-8")


def line_bits(identifier, data, remote=False):
    """The bits of a frame from the start bit to the CRC delimiter. A remote frame has a length but no data."""
    if len(data) > 8 or not 0 <= identifier & ~LONG < (1 << 29 if identifier & LONG else 1 << 11):
        raise ValueError("a frame has up to 8 bytes, and an identifier of 11 bits, or 29 with LONG set")
    if identifier & LONG:
        head = number(identifier >> 18 & 0x7FF, 11) + [1, 1] + number(identifier & 0x3FFFF, 18) + [int(remote), 0, 0]
    else:
        head = number(identifier, 11) + [int(remote), 0, 0]
    body = [0] + head + number(len(data), 4)
    for byte in [] if remote else data:
        body += number(byte, 8)
    return stuff(body + number(crc15(body), 15)) + [1]


def message(bits):
    """What the program takes: a count, at least one 1 to skip, the bits with the ACK slot, and 1s to fill the last byte."""
    bits = [1] * (-(len(bits) + 1) % 8 or 1) + bits + [1]
    bits += [1] * (-len(bits) % 8)
    return bytes([len(bits) // 8] + [int("".join(map(str, bits[i:i + 8])), 2) for i in range(0, len(bits), 8)])


def parse(group):
    """(identifier, data, ours) from one group, or None if it is cut short. A remote frame has the length it asks for
    instead of data. ours: this node sent it."""
    if len(group) < 4:
        return None
    identifier, at = int.from_bytes(group[:3], "big") >> 7 & 0x7FF, 3
    if group[2] & 0x20:
        if len(group) < 7:
            return None
        rest = (group[3] & 15) << 16 | group[4] << 8 | group[5]         # 4 + 8 + 8 bits: the other 13 of the identifier and the length
        identifier = LONG | identifier << 18 | (group[2] & 0x1F) << 13 | rest >> 7
        at = 6
    remote, length = group[at - 1] & 0x40, min(8, group[at - 1] & 15)
    size = at + (0 if remote else length) + 1
    if len(group) not in (size, size + 1):
        return None                                     # the program does not notice when the queue fills up in a frame
    return identifier, length if remote else list(group[at:at + length]), len(group) > size


class CanNode:
    """setup() comes before loading program() with the settings from timing()."""
    def __init__(self, client, channel):
        self.client, self.channel = client, channel
        self.received, self.sent = [], []               # frames, each in the order of the bus
        self.waiting = 0        # frames queued and not yet acknowledged
        self.damaged = 0        # frames cut short because the chip's queue was full

    @staticmethod
    def timing(clock_hz, bit_rate):
        return dict(width=8, lsb_first=False, **line_config.can_timing(clock_hz, bit_rate))

    def setup(self):
        for index, value in enumerate(line_config.can()):
            self.client.line_word(index, value, self.channel)
        self.client.line_word(10, 1 << 1, self.channel)      # counted groups, engine off

    def send(self, identifier, data, remote=False):
        """Queue a frame. The chip repeats it until another node acknowledges it; poll() then adds it to `sent`.

        To give up, load the program again with flush=1. Never clear the send queue: that could stop the
        program in the middle of a frame, with the bus held.
        """
        self.client.put_packet(self.channel, message(line_bits(identifier, data, remote)))
        self.waiting += 1

    def poll(self):
        """Read what has arrived into `received` and `sent`."""
        while self.client.levels(self.channel)["rx_count"]:
            size = int.from_bytes(self.client.get_bytes(self.channel, 2), "little")
            frame = parse(self.client.get_bytes(self.channel, size))
            if frame is None:
                self.damaged += 1
            elif frame[2]:
                self.sent.append(frame[:2])
                self.waiting -= 1
            else:
                self.received.append(frame[:2])
