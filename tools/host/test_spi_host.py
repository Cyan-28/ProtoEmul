import unittest
from spi_host import Request, Response, Op, Result, decode_status, decode_lifecycle, decode_queues


class CodecTests(unittest.TestCase):
    def test_vectors(self):
        self.assertEqual(Request(0x27, Op.BEGIN, 1, 0x1234abcd, 1).frame(),
                         bytes.fromhex('a5 27 10 03 12 34 ab cd') + bytes(9))
        self.assertEqual(Request(8, Op.COMMIT, 0, 0x31234).frame()[:8],
                         bytes.fromhex('a5 08 20 00 00 03 12 34'))
        for byte in range(256):
            request = Request(byte, Op.RX, byte & 1)
            data = bytes(9) + bytes((0x5a, byte, 0, Op.RX, 0, 0, 0, byte))
            self.assertEqual(request.response(data), Response(Result.OK, byte))

    def test_rejections_and_uncertain_response(self):
        request = Request(7, Op.TX, 0, 99)
        for result in Result:
            packet = bytes(9) + bytes((0x5a, 7, result, Op.TX)) + bytes(4)
            response = request.response(packet)
            self.assertEqual(response.retryable, result in (3, 4, 5))
        good = bytes(9) + bytes.fromhex('5a 07 00 30 00 00 00 00')
        for index, bad in ((9, 0), (10, 8), (11, 7), (12, Op.RX), (16, 1)):
            mutated = bytearray(good)
            mutated[index] = bad
            with self.assertRaises(ValueError):
                request.response(bytes(mutated))
        for length in range(17):
            with self.assertRaises(ValueError):
                request.response(good[:length])
        with self.assertRaises(ValueError):
            request.response(good + b'\0')
        with self.assertRaises(ValueError):
            Request(7, Op.RX, 0).response(bytes(9) + bytes.fromhex('5a 07 03 31 00 00 00 99'))

    def test_argument_validation_and_status(self):
        for args in ((256, Op.STATUS, 0), (0, Op.STATUS, 2), (0, Op.STATUS, 0, 4),
                     (0, Op.CONTROL, 0, 2), (0, Op.COMMIT, 0, 0),
                     (0, Op.COMMIT, 0, 0x80001), (0, Op.TX, 0, 256),
                     (0, Op.RX, 0, 0, 1), (0, Op.WORD, 0, 68 << 16),
                     (0, Op.TX1, 0, 0x100), (0, Op.HIDE1, 0, 0x100), (0, Op.HIDE3, 0, 1 << 24), (0, Op.SHOW_TX, 0, 1), (0, Op.TX3, 0, 1 << 24), (0, Op.RX4, 0, 1)):
            with self.assertRaises(ValueError):
                Request(*args).frame()
        status = decode_status(0x18e17)
        self.assertEqual(status['tx_count'], 3)
        self.assertEqual(status['pc'], 7)
        self.assertTrue(status['active_valid'])
        self.assertTrue(status['enabled'])
        # A full 32-byte queue sets the count bit above the second-half flag.
        full = decode_status(1 << 21)
        self.assertEqual((full['tx_count'], full['second_half']), (32, False))
        self.assertEqual(decode_status(31 << 15 | 1 << 20)['tx_count'], 31)
        self.assertTrue(decode_status(31 << 15 | 1 << 20)['second_half'])
        self.assertEqual(decode_queues(32 << 8 | 32)['tx_used'], 32)
        self.assertEqual(decode_queues(32 << 8 | 32)['rx_count'], 32)

    def test_lifecycle_and_atomic_commit(self):
        self.assertEqual(Request(9, Op.COMMIT_ENABLE, 1, 0x20020).frame()[:8],
                         bytes.fromhex('a5 09 21 01 00 02 00 20'))
        for op in (Op.COMMIT, Op.COMMIT_ENABLE):
            for bad in (0, 0x80001, 0x30000, 0x70000):
                with self.assertRaises(ValueError):
                    Request(0, op, 0, bad).frame()
        for count in range(5):
            payload=0x3f80000 | (count << 16) | 0xabcd
            request=Request(17, Op.STATUS, 1, 1)
            wire=bytes(9)+bytes.fromhex('5a 11 00 00')+payload.to_bytes(4,'big')
            self.assertEqual(request.response(wire).payload,payload)
            decoded=decode_lifecycle(payload)
            self.assertEqual(decoded['resident_tag'],0xabcd)
            self.assertEqual(decoded['rx_count'],count)
            self.assertEqual(decoded['rx_empty'],count==0)
            self.assertEqual(decoded['rx_full'],count==4)
            self.assertTrue(decoded['update_pending'] and decoded['timeout_seen'])
        with self.assertRaises(ValueError):
            decode_lifecycle(1 << 29)


if __name__ == '__main__':
    unittest.main()
