"""Host side of programs/usb_device.asm: endpoint 0 of a USB device, and
optionally endpoint 1 for reports to the PC (a keyboard, mouse or sensor).

The chip meets the bus deadlines; this decides what the replies say. Call poll()
repeatedly, with no more than about 5 ms between calls: a PC may send its first request
10 ms after resetting the bus, and one noticed together with the reset can be lost.
"""
import time

from line_config import usb_token

SETUP, DATA = 0x2D, (0xC3, 0x4B)
STALL_REPEATS_FOR = 0.02  # seconds; a PC that missed a STALL asks again within a few ms
ABANDONED_AFTER = 5.0  # seconds; a PC gives up on a control transfer no later than this


def for_full_speed(program):
    """The device program's source for full speed, where the wire that rests high is D+, not D-."""
    assert program.count("QUALIFY 1 1") == 2
    return program.replace("QUALIFY 1 1", "QUALIFY 0 1")


class UsbFirmware:
    def __init__(self, client, channel, descriptors, reports=False, clock=time.monotonic):
        """descriptors maps wValue of GET_DESCRIPTOR to bytes; reports enables endpoint 1."""
        self.client, self.channel, self.descriptors = client, channel, descriptors
        self.packet_size, self.has_reports = descriptors[0x0100][7], reports
        self.match, self.log, self.clock, self.progress = {}, [], clock, 0.0
        self.clear_state()
        self.route(0)

    def clear_state(self):
        self.address = self.configuration = 0
        self.reply, self.toggle, self.new_address = [], 1, None
        self.in_control = self.status_sent = False
        self.stalling, self.stall_ends = False, None
        self.setup, self.expected, self.written = b"", 0, b""
        self.reports, self.sending_report, self.report_toggle = [], False, 0

    def reset(self, unread):
        # With an address set, anything unread is from before the reset. At address 0 it
        # may be the PC's next request, already acknowledged. Keeping an old one there
        # is harmless: a PC starts with a SETUP, which cancels the reply.
        for _ in range(unread if self.address else 0):
            self.client.get_byte(self.channel)
        self.clear_state()
        self.client.clear_tx(self.channel)
        self.route(0)
        self.client.line_word(10, 1 | 4, self.channel)  # clear the reset flag

    def route(self, endpoint):
        """Say which endpoint the next queued packet belongs to. The queue must be empty.

        Two registers cannot change at once, so endpoint 1 goes unanswered for a moment.
        It is polled milliseconds apart; endpoint 0 may be retried at once, so it never does.
        """
        zero = usb_token(self.address, 0)
        one = usb_token(self.address, 1) if self.has_reports and self.configuration else zero
        first, second = (one, zero) if endpoint else (zero, one)
        if self.match == {8: first, 9: second}:
            return
        for index, value in ((8, zero), (9, zero), (8, first), (9, second)):
            if self.match.get(index) != value:
                self.client.line_word(index, value, self.channel)
                self.match[index] = value

    def report(self, data):
        """Queue a report for the PC; ignored until the PC has configured the device."""
        if self.configuration:
            self.reports.append(bytes(data))

    def poll(self):
        queues = self.client.queues(self.channel)
        if queues["line_long_low"]:
            return self.reset(queues["rx_count"])
        if queues["tx_used"] == 0:
            self.acknowledged()
        if not queues["rx_count"] and self.in_control and self.clock() - self.progress > ABANDONED_AFTER:
            self.client.clear_tx(self.channel)  # nobody is coming for this reply
            self.in_control = self.status_sent = self.stalling = False
            self.reply, self.new_address = [], None
            return
        if queues["rx_count"]:
            self.receive(queues["rx_count"])
        elif self.stalling:
            self.hold_stall(queues["tx_used"])
        elif queues["tx_used"] == 0:
            self.send_next()

    def hold_stall(self, waiting):
        """A PC does not confirm a STALL, so repeat it for a while in case it was lost."""
        if not waiting:
            if self.stall_ends is None:
                self.stall_ends = self.clock() + STALL_REPEATS_FOR
            self.client.put_byte(self.channel, 0)
        elif self.stall_ends is not None and self.clock() > self.stall_ends:
            self.client.clear_tx(self.channel)
            self.stalling = self.in_control = False

    def acknowledged(self):
        """Whatever was queued has reached the PC."""
        if self.sending_report:
            self.sending_report = False
            self.reports.pop(0)
            self.report_toggle ^= 1
        elif self.status_sent:
            # A new address applies only after the empty reply that confirms it.
            self.in_control = self.status_sent = False
            if self.new_address is not None:
                self.address, self.new_address = self.new_address, None
                self.route(0)

    def receive(self, count):
        self.progress = self.clock()
        first = self.client.get_byte(self.channel)
        # Only SETUPs, of 12 bytes each, can queue behind an unread packet, and no
        # packet is longer than that. So the lengths are unambiguous.
        count = 12 if first == SETUP else (count - 1) % 12 + 1
        if first == SETUP:  # the rest stays unread until the old reply is gone
            self.client.clear_tx(self.channel)
            self.stalling, self.stall_ends = False, None
            self.sending_report = self.status_sent = False  # a cancelled report is sent again
        packet = bytes([first]) + self.client.get_bytes(self.channel, count - 1)
        self.log.append(packet)
        if first == SETUP:
            self.setup = packet[2:10]
            self.in_control, self.toggle, self.new_address, self.written = True, 1, None, b""
            length = int.from_bytes(self.setup[6:8], "little")
            self.expected = 0 if self.setup[0] & 0x80 else length
            self.reply = [] if self.expected else self.answer(self.setup, b"")
        elif self.expected:  # data the PC writes; a repeat has the old toggle
            if packet[1] == DATA[self.toggle]:
                self.toggle ^= 1
                self.written += packet[2:-2]
                if len(self.written) >= self.expected:
                    self.expected, self.toggle = 0, 1
                    self.reply = self.answer(self.setup, self.written)
        elif self.setup[:1] >= b"\x80":
            self.reply, self.in_control = [], False  # the status stage ends a control read
        # Anything else is a repeat of data already taken; its reply still stands.

    def answer(self, setup, written):
        """The packets to send back; None stands for STALL, the answer to an unknown request."""
        kind, request = setup[0], setup[1]
        value, index, length = (int.from_bytes(setup[n:n + 2], "little") for n in (2, 4, 6))
        if not kind & 0x80:
            if (kind, request) == (0x00, 5):
                self.new_address = value
            elif (kind, request) == (0x00, 9):
                self.configuration, self.report_toggle = value, 0
                self.reports = self.reports if value else []
            elif (kind, request, value, index) == (0x02, 1, 0, 0x81):
                self.report_toggle = 0  # clearing a halt restarts the toggle
            elif (kind, request, value, index) in ((0x02, 1, 0, 0), (0x01, 11, 0, 0)):
                pass  # endpoint 0 never halts, and interface 0 has one setting
            elif not self.on_write(kind, request, value, written):
                return [None]
            return [b""]
        data = self.read(kind, request, value)
        if data is None:
            return [None]
        data = data[:length]
        if not length:
            return [b""]  # no data stage, only the empty packet that confirms it
        size = self.packet_size
        parts = [data[i:i + size] for i in range(0, len(data), size)]
        if len(data) < length and len(data) % size == 0:
            parts.append(b"")  # a short answer must end with a short packet
        return parts

    def read(self, kind, request, value):
        if kind in (0x80, 0x81) and request == 6:
            return self.descriptors.get(value)
        if kind in (0x80, 0x81, 0x82) and request == 0:
            return b"\0\0"
        if (kind, request) == (0x80, 8):
            return bytes([self.configuration])
        return None

    def on_write(self, kind, request, value, written):
        """For subclasses: a class or vendor request from the PC. Return True if it is known."""
        return False

    def send_next(self):
        # A PC may stop reading reports during a control transfer, and a waiting
        # report would then block it, so reports wait for the transfer to end.
        if self.reply:
            self.route(0)
            data, toggle = self.reply.pop(0), self.toggle
            if data is None:
                self.stalling = True
                return self.client.put_byte(self.channel, 0)
            self.toggle ^= 1
            self.status_sent = not (self.setup[0] & 0x80 and any(self.setup[6:8]))
            self.progress = self.clock()
        elif self.reports and not self.in_control:
            self.route(1)
            data, toggle = self.reports[0], self.report_toggle
            self.sending_report = True
        else:
            return self.route(0)
        self.client.put_bytes(self.channel, bytes([len(data) + 2, 0x80, DATA[toggle]]) + data)
