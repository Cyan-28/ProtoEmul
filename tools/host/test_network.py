import binascii
import unittest

from network import ARP, BROADCAST, IPV4, QUEUE, EthernetPort, Station, checksum

MAC, IP = bytes.fromhex('02000000c0de'), bytes([192, 168, 1, 77])
PC, PC_IP = bytes.fromhex('3c7c3f102a51'), bytes([192, 168, 1, 10])


class Chip:
    """The two queues, as the client sees them."""
    def __init__(self):
        self.rx, self.tx = bytearray(), []

    def arrive(self, frame):
        body = frame + binascii.crc32(frame).to_bytes(4, 'little')
        self.rx += len(body).to_bytes(2, 'little') + body

    def levels(self, channel):
        return {'rx_count': len(self.rx), 'tx_used': sum(map(len, self.tx))}

    def get_bytes(self, channel, count):
        data, self.rx = bytes(self.rx[:count]), self.rx[count:]
        assert len(data) == count
        return data

    def put_packet(self, channel, data):
        self.tx.append(data)


def ping(data, options=b''):
    message = b'\x08\0\0\0\0\x01\0\x07' + data
    message = message[:2] + checksum(message).to_bytes(2, 'big') + message[4:]
    head = bytes([0x45 + len(options) // 4, 0]) + (20 + len(options) + len(message)).to_bytes(2, 'big')
    head += bytes.fromhex('1234000080010000') + PC_IP + IP + options
    return MAC + PC + IPV4 + head[:10] + checksum(head).to_bytes(2, 'big') + head[12:] + message


class NetworkTest(unittest.TestCase):
    def test_checksum_of_a_published_header(self):
        # The worked example of an IPv4 header checksum on Wikipedia: b861.
        header = bytes.fromhex('450000730000400040110000c0a80001c0a800c7')
        self.assertEqual(checksum(header), 0xb861)
        self.assertEqual(checksum(header[:10] + b'\xb8\x61' + header[12:]), 0)

    def test_ping(self):
        station = Station(MAC, IP)
        for data, options in ((b'abcdefghijklmnopqrstuvwabcdefghi', b''), (b'odd', b''), (bytes(1472), b''), (b'', b'\x01' * 8)):
            reply = station.answer(ping(data, options))
            self.assertEqual(reply[:14], PC + MAC + IPV4)
            self.assertEqual((checksum(reply[14:34]), checksum(reply[34:])), (0, 0))
            self.assertEqual((reply[26:34], reply[34:36], reply[38:]), (IP + PC_IP, b'\0\0', b'\0\x01\0\x07' + data))

    def test_arp(self):
        ask = bytes.fromhex('0001080006040001') + PC + PC_IP + bytes(6)
        reply = Station(MAC, IP).answer(BROADCAST + PC + ARP + ask + IP + bytes(18))
        self.assertEqual(reply, PC + MAC + ARP + bytes.fromhex('0001080006040002') + MAC + IP + PC + PC_IP)
        self.assertIsNone(Station(MAC, IP).answer(BROADCAST + PC + ARP + ask + PC_IP + bytes(18)))

    def test_nothing_cut_short_is_answered(self):
        station, good = Station(MAC, IP), ping(b'x' * 30)
        for size in range(len(good)):
            self.assertIsNone(station.answer(good[:size]), size)
        for at in range(14, len(good)):         # any one byte wrong
            self.assertIsNone(station.answer(good[:at] + bytes([good[at] ^ 1]) + good[at + 1:]), at)

    def test_port(self):
        chip = Chip()
        port = EthernetPort(chip, 0, MAC)
        chip.arrive(b'\x02\0\0\x01\xc0\xde' + bytes(54))    # the last two bytes match, but it is not ours
        chip.rx += b'\x07\0' + bytes(7)                      # a fragment
        chip.arrive(MAC + bytes(54))
        chip.arrive(BROADCAST + bytes(1508))
        self.assertEqual([len(port.receive()), len(port.receive()), port.receive()], [60, 1514, None])
        for size in (1, 60, 255, 256, 510, 1514):
            chip.tx.clear()
            self.assertTrue(port.send(bytes(range(1, 256)) * 6 if size > 1530 else bytes(size)))
            queued, frame = chip.tx[0], b''
            while queued[0]:
                frame, queued = frame + queued[1:queued[0] + 1], queued[queued[0] + 1:]
            self.assertEqual((len(frame), queued), (max(60, size), b'\0'))
        self.assertFalse(port.send(bytes(QUEUE - 1514)))    # behind the longest frame
        with self.assertRaises(ValueError):
            port.send(bytes(1515))


if __name__ == '__main__':
    unittest.main()
