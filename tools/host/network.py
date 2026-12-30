"""Ethernet through the chip, and a small computer on the network that answers ping.

EthernetPort moves whole frames with programs/ethernet_frames.asm. Station is everything needed
for another computer to find this one and ping it: ARP and ICMP echo over IPv4.
"""
import binascii
from pathlib import Path

import line_config

BROADCAST = b'\xff' * 6
ARP, IPV4 = b'\x08\x06', b'\x08\x00'
CLOCK_HZ, PERIOD = 60_000_000, 60
QUEUE = 2048 - 8        # what a queue takes for certain


def program():
    return (Path(__file__).resolve().parents[2] / 'programs/ethernet_frames.asm').read_text(encoding='utf-8')


class EthernetPort:
    """The channel must be running program() after setup()."""
    def __init__(self, client, channel, mac):
        self.client, self.channel, self.mac = client, channel, bytes(mac)

    def setup(self):
        self.client.line_setup(line_config.ethernet_10base_t(CLOCK_HZ), self.channel, counted=True)
        self.client.line_word(8, int.from_bytes(self.mac[4:], 'big'), self.channel)
        self.client.line_word(9, 0xffff, self.channel)

    def receive(self):
        """The next frame for this address or for everyone, without its CRC, or None."""
        while self.client.levels(self.channel)['rx_count']:
            # A frame appears all at once, so the rest of it is there too.
            size = int.from_bytes(self.client.get_bytes(self.channel, 2), 'little')
            frame = self.client.get_bytes(self.channel, size)
            if not 64 <= size <= 1518:
                continue                # not a length Ethernet allows: a collision, or nonsense
            if binascii.crc32(frame[:-4]).to_bytes(4, 'little') != frame[-4:]:
                raise RuntimeError('a frame was damaged between the wire and the host')
            if frame[:6] in (self.mac, BROADCAST):      # the program compared two bytes only
                return frame[:-4]
        return None

    def send(self, frame):
        """Queue a frame, padded to the shortest allowed. False if there is no room yet."""
        frame = bytes(frame).ljust(60, b'\0')
        if len(frame) > 1514:
            raise ValueError('an Ethernet frame has at most 1514 bytes before its CRC')
        pieces = [frame[at:at + 255] for at in range(0, len(frame), 255)]
        data = b''.join(bytes([len(piece)]) + piece for piece in pieces) + b'\0'
        if self.client.levels(self.channel)['tx_used'] + len(data) > QUEUE:
            return False
        self.client.put_packet(self.channel, data)
        return True


def checksum(data):
    """The Internet checksum. Over data that includes a right one, it is 0."""
    data = bytes(data) + b'\0' * (len(data) % 2)
    total = sum(int.from_bytes(data[at:at + 2], 'big') for at in range(0, len(data), 2))
    while total >> 16:
        total = (total & 0xffff) + (total >> 16)
    return total ^ 0xffff


class Station:
    def __init__(self, mac, ip):
        self.mac, self.ip = bytes(mac), bytes(ip)
        if len(self.mac) != 6 or len(self.ip) != 4:
            raise ValueError('need a 6-byte MAC and a 4-byte IPv4 address')

    def answer(self, frame):
        """The reply to one received frame, or None."""
        kind, body = frame[12:14], frame[14:]
        if kind == ARP:
            return self._arp(body)
        if kind == IPV4 and frame[:6] == self.mac:
            return self._ping(frame[6:12], body)
        return None

    def _arp(self, body):
        # Ethernet and IPv4 addresses, and a request for ours
        if len(body) < 28 or body[:8] != bytes.fromhex('0001080006040001') or body[24:28] != self.ip:
            return None
        asker = body[8:18]
        return asker[:6] + self.mac + ARP + bytes.fromhex('0001080006040002') + self.mac + self.ip + asker

    def _ping(self, asker, body):
        if len(body) < 20 or body[0] >> 4 != 4:
            return None
        header, size = (body[0] & 15) * 4, int.from_bytes(body[2:4], 'big')
        fragment = int.from_bytes(body[6:8], 'big') & 0x3fff
        if header < 20 or size < header + 8 or size > len(body) or checksum(body[:header]) or fragment \
                or body[9] != 1 or body[16:20] != self.ip:
            return None
        message = body[header:size]
        if message[:2] != b'\x08\0' or checksum(message):
            return None
        reply = b'\0\0\0\0' + message[4:]
        reply = reply[:2] + checksum(reply).to_bytes(2, 'big') + reply[4:]
        ip = b'\x45\0' + (20 + len(reply)).to_bytes(2, 'big') + body[4:6] + b'\0\0\x40\x01\0\0' + self.ip + body[12:16]
        ip = ip[:10] + checksum(ip).to_bytes(2, 'big') + ip[12:]
        return asker + self.mac + IPV4 + ip + reply


def serve(port, station, running=lambda: True):
    """Answer everything that arrives until running() is false."""
    waiting = None
    while running():
        if waiting is None:
            frame = port.receive()
            waiting = station.answer(frame) if frame else None
        elif port.send(waiting):
            waiting = None
