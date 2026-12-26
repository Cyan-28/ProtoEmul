"""Host side of programs/usb_low_speed_device.asm: endpoint 0 of a USB device.

The chip meets the bus deadlines; this decides what the replies say. Call poll()
repeatedly. It has no timing requirement beyond USB's own multi-millisecond limits.
"""
from line_config import usb_token

SETUP, DATA = 0x2D, (0xC3, 0x4B)


class UsbFirmware:
    def __init__(self, client, channel, descriptors):
        """descriptors maps wValue of GET_DESCRIPTOR to bytes."""
        self.client, self.channel, self.descriptors = client, channel, descriptors
        self.packet_size = descriptors[0x0100][7]
        self.address, self.configuration = 0, 0
        self.reply, self.toggle, self.new_address = None, 1, None
        self.log = []
        client.line_word(8, usb_token(0, 0))

    def reset(self):
        self.address, self.configuration, self.reply, self.new_address = 0, 0, None, None
        self.client.clear_tx(self.channel)
        self.client.line_word(8, usb_token(0, 0))
        self.client.line_word(10, 1 | (self.channel << 1) | 4)  # clear the reset flag

    def poll(self):
        queues = self.client.queues(self.channel)
        if queues["line_long_low"]:
            self.reset()
        if queues["rx_count"]:
            self.receive(queues["rx_count"])
        elif queues["tx_used"] == 0:
            # Whatever was queued has been acknowledged. The address changes only
            # after the empty reply that confirms the request.
            if self.new_address is not None and self.reply == []:
                self.client.line_word(8, usb_token(self.new_address, 0))
                self.address, self.new_address = self.new_address, None
            self.send_next()

    def receive(self, count):
        first = self.client.get_byte(self.channel)
        # A SETUP is 12 bytes and can follow a waiting status packet. Nothing else
        # queues behind an unread packet, so the lengths are unambiguous.
        count = 12 if first == SETUP else count - 12 if count > 12 else count
        if first == SETUP:  # the rest stays unread until the old reply is gone
            self.client.clear_tx(self.channel)
        packet = bytes([first] + [self.client.get_byte(self.channel) for _ in range(count - 1)])
        self.log.append(packet)
        if first != SETUP:
            self.reply = None  # the status stage ends a control read
            return
        self.toggle, self.new_address = 1, None
        self.reply = self.answer(packet[2:10])

    def answer(self, setup):
        kind, request = setup[0], setup[1]
        value, length = int.from_bytes(setup[2:4], "little"), int.from_bytes(setup[6:8], "little")
        if (kind, request) == (0x80, 6) and value in self.descriptors:
            data = self.descriptors[value][:length]
            size = self.packet_size
            parts = [data[i:i + size] for i in range(0, len(data), size)]
            # A short answer must end with a short packet.
            if len(data) < length and len(data) % size == 0:
                parts.append(b"")
            return parts
        if (kind, request) == (0x00, 5):
            self.new_address = value
            return [b""]
        if (kind, request) == (0x00, 9):
            self.configuration = value
            return [b""]
        return None  # unsupported: the host sees NAK and times out

    def send_next(self):
        if self.reply:
            data = self.reply.pop(0)
            for byte in bytes([len(data) + 1, DATA[self.toggle]]) + data:
                self.client.put_byte(self.channel, byte)
            self.toggle ^= 1
