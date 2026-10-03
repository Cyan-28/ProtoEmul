import unittest
from i2c_read import ReadSession


class MultiReadChecks(unittest.TestCase):
    def test_lengths_addresses_and_every_data_value(self):
        for address in range(8,120):
            for length in (1,2,4,255,256):
                session=ReadSession(address,length)
                request=session.next_token()
                self.assertEqual(request,(address<<1)|1)
                with self.assertRaises(RuntimeError):session.next_token()
                session.accept_response((request<<1)&254)
                values=bytes(i&255 for i in range(length))
                for i,value in enumerate(values):
                    self.assertEqual(session.next_token(),int(i==length-1))
                    with self.assertRaises(RuntimeError):session.next_token()
                    session.accept_response(value)
                self.assertTrue(session.done)
                self.assertEqual(session.result(),values)
                with self.assertRaises(RuntimeError):session.next_token()
                with self.assertRaises(RuntimeError):session.accept_response(0)

    def test_nack_never_emits_data_token(self):
        for address in range(8,120):
            session=ReadSession(address,256);request=session.next_token()
            session.accept_response(((request<<1)&254)|1)
            self.assertTrue(session.done)
            self.assertIsNone(session.result())
            self.assertEqual(session.data,b'')
            with self.assertRaises(RuntimeError):session.next_token()

    def test_bad_response_preserves_pending_state(self):
        session=ReadSession(0x50,2)
        with self.assertRaises(RuntimeError):session.accept_response(0x42)
        session.next_token()
        for value in (-1,256,True,'0',0x40):
            with self.assertRaises(ValueError):session.accept_response(value)
            self.assertEqual(session.phase,'address_response')
        with self.assertRaises(RuntimeError):session.result()
        session.accept_response(0x42);self.assertEqual(session.next_token(),0)
        with self.assertRaises(ValueError):session.accept_response(256)
        self.assertEqual(session.phase,'data_response')
        session.accept_response(0xFF)
        with self.assertRaises(RuntimeError):session.result()
        self.assertEqual(session.next_token(),1);session.accept_response(0)
        self.assertEqual(session.result(),b'\xff\x00')

    def test_invalid_request(self):
        for length in (0,-1,True,1.0,'1'):
            with self.assertRaises(ValueError):ReadSession(0x50,length)
        for address in (0,7,120,128,True,'80'):
            with self.assertRaises(ValueError):ReadSession(address,1)


if __name__=='__main__':unittest.main()
