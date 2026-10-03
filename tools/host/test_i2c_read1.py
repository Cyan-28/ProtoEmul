import unittest
from i2c_read1 import request_byte, decode_response


class ReadResponseChecks(unittest.TestCase):
    def test_every_address_and_data_value(self):
        for address in range(8,120):
            request=request_byte(address)
            self.assertEqual(request & 1,1)
            self.assertEqual(request >> 1,address)
            status=(request*2)&254
            self.assertIsNone(decode_response(address,[status|1]))
            for value in range(256):
                self.assertEqual(decode_response(address,[status,value]),value)

    def test_address_and_response_validation(self):
        for address in (-1,0,7,120,127,128,256,True,8.0,'8'):
            with self.assertRaises(ValueError):request_byte(address)
        for response in ([],[0x42],[0x43,0],[0x42,0,0],[0x40,0],[0x42,256],
                         [0x42,-1],[0x42,True],[0x42,'0']):
            with self.assertRaises(ValueError):decode_response(0x50,response)


if __name__=='__main__':unittest.main()
