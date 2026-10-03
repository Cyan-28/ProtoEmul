import unittest
from i2c_combined1 import CombinedReadSession


def take(session):
    result = []
    while session.peek_token() is not None:
        token = session.peek_token()
        assert token == session.peek_token()  # FIFO retry leaves token pending.
        result.append(token)
        session.accept_token()
    return result


class CombinedTests(unittest.TestCase):
    def test_all_addresses_and_data(self):
        for address in range(8, 120):
            for value in range(256):
                session = CombinedReadSession(address, bytes([value, value ^ 255]))
                for index, byte in enumerate([address << 1, value, value ^ 255, (address << 1) | 1, value]):
                    expected = ([3] if index in (0, 3) else []) + [0, 255 if index == 4 else byte]
                    self.assertEqual(take(session), expected)
                    session.accept_response(((byte << 1) & 254) | int(index == 4))
                    self.assertIsNone(session.peek_token())
                    session.accept_response(byte)
                self.assertFalse(session.done)
                with self.assertRaises(RuntimeError): session.result()
                self.assertEqual(take(session), [2])
                self.assertTrue(session.done)
                self.assertEqual(session.result(), value)

    def test_nack_every_write_position(self):
        for failure in range(4):
            session = CombinedReadSession(80, b'\x00\xff')
            for index, byte in enumerate([160, 0, 255, 161]):
                take(session)
                session.accept_response(((byte << 1) & 254) | int(index == failure))
                session.accept_response(byte)
                if index == failure: break
            self.assertEqual(take(session), [2])
            self.assertEqual(session.rejected_at, failure)
            self.assertIsNone(session.result())

    def test_malformed_response_and_order(self):
        session = CombinedReadSession(80, b'\x10')
        with self.assertRaises(RuntimeError): session.accept_response(0)
        take(session)
        with self.assertRaises(RuntimeError): session.accept_token()
        for bad in (-1, 256, True, None):
            with self.assertRaises(ValueError): session.accept_response(bad)
        session.accept_response(64)
        with self.assertRaises(ValueError): session.accept_response(161)
        self.assertEqual(session.response, [64])
        session.accept_response(160)
        self.assertEqual(take(session), [0, 16])

    def test_long_prefix_and_invalid_requests(self):
        session = CombinedReadSession(8, bytes(range(256)))
        self.assertEqual(session.read_address_index, 257)
        for index, byte in enumerate([16, *range(256), 17, 0x96]):
            expected = ([3] if index in (0, 257) else []) + [0, 255 if index == 258 else byte]
            self.assertEqual(take(session), expected)
            session.accept_response(((byte << 1) & 254) | int(index == 258))
            session.accept_response(byte)
        self.assertEqual(take(session), [2])
        self.assertEqual(session.result(), 0x96)
        for address, prefix in [(7, b'a'), (120, b'a'), (True, b'a'), (8, b''), (8, [1]), (8, 'a')]:
            with self.assertRaises(ValueError): CombinedReadSession(address, prefix)


if __name__ == '__main__': unittest.main()
