"""Host half of programs/can_node.asm: a CAN 2.0A node on one channel, which acknowledges what it receives."""
from pathlib import Path

import can_frame
import line_config


def program():
    return (Path(__file__).resolve().parents[2] / "programs/can_node.asm").read_text(encoding="utf-8")


def parse(group):
    """(identifier, data) from one received group. A remote frame has the length it asks for instead of data."""
    head = int.from_bytes(group[:3], "big")
    length = min(8, head & 15)
    return head >> 7 & 0x7FF, length if head >> 6 & 1 else list(group[3:3 + length])


def whole(group):
    """The program does not notice when the queue fills up in the middle of a frame, but then the length is wrong."""
    if len(group) < 4:
        return False
    remote, length = group[2] & 0x40, min(8, group[2] & 15)
    return len(group) == 4 + (0 if remote else length)


class CanNode:
    """setup() comes before loading program() with the settings from timing()."""
    def __init__(self, client, channel):
        self.client, self.channel = client, channel
        self.received, self.sending = [], None
        self.damaged = 0        # frames cut short because the chip's queue was full

    @staticmethod
    def timing(clock_hz, bit_rate):
        return dict(width=8, lsb_first=False, **line_config.can_timing(clock_hz, bit_rate))

    def setup(self):
        for index, value in enumerate(line_config.can()):
            self.client.line_word(index, value, self.channel)
        self.client.line_word(10, 1 << 1, self.channel)      # counted groups, engine off

    def send(self, identifier, data, remote=False):
        """Queue one frame. outcome() says what became of it, and must do so before the next."""
        if self.sending:
            raise RuntimeError("the last frame has no outcome yet")
        bits = can_frame.line_bits(identifier, data, remote)
        message = can_frame.message(bits)
        self.sending = bits, len(message) - 1
        self.client.put_packet(self.channel, bytes(message))

    def poll(self):
        """Read what has arrived. Returns the outcome of the frame being sent once there is one, else None."""
        result = None
        while self.client.levels(self.channel)["rx_count"]:
            size = int.from_bytes(self.client.get_bytes(self.channel, 2), "little")
            group = self.client.get_bytes(self.channel, size)
            if not group or group[0] <= 3:
                if whole(group):
                    self.received.append(parse(group))
                else:
                    self.damaged += 1
            else:
                bits, sent = self.sending
                left = sent - (size - 4) - 1        # between them, the count and three bytes at the end
                result, self.sending = can_frame.outcome(bits, sent, left, group[-3:])[0], None
        return result
