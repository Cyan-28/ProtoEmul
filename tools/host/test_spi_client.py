import unittest
from dev_image import PROFILE, pack
from spi_client import SpiClient, OutcomeUnknown, CommandRejected, ActivationFailed
from spi_host import Op, Result


class Transport:
    def __init__(self):
        self.frames = []
        self.statuses = [1 << 22]
        self.fail_at = None
        self.result = Result.OK

    def __call__(self, frame):
        self.frames.append(frame)
        if self.fail_at == len(self.frames):
            raise OSError('response lost after possible command execution')
        payload = self.statuses.pop(0) if frame[2] == Op.STATUS else 0
        return bytes(9) + bytes((0x5a, frame[1], self.result, frame[2])) + payload.to_bytes(4, 'big')


def source(depth=16):
    return dict(profile=PROFILE, channel=1, bank=1, tag=0xabcd, program_words=depth,
                program=[0x2000, 0x3000, 0xc000, 0x9000]+[0xf000]*(depth-4),
                config=dict(startup=0, first_delay=8, period=8, count=1, width=8, lsb_first=False))


class ClientTests(unittest.TestCase):
    def test_upload_and_atomic_commit(self):
        transport=Transport(); client=SpiClient(transport,16)
        image=client.upload(source())
        self.assertEqual(image,pack(source()))
        self.assertEqual(len(transport.frames),23)  # status, begin, 20 words, finish
        begin=transport.frames[1]
        self.assertEqual(begin[:4],bytes((0xa5,1,Op.BEGIN,3)))
        self.assertEqual(int.from_bytes(begin[4:8],'big'),0xabcd0000|image['expected_crc'])
        for index,word in enumerate(image['words']):
            frame=transport.frames[2+index]
            self.assertEqual(frame[2:4],bytes((Op.WORD,3)))
            self.assertEqual(int.from_bytes(frame[4:8],'big'),index<<16|word)
        client.commit(1,2048,enable=True)
        self.assertEqual(transport.frames[-1][2:8],bytes.fromhex('21 01 00 00 08 00'))

    def test_local_validation_precedes_io(self):
        transport=Transport(); client=SpiClient(transport,32)
        with self.assertRaises(ValueError): client.upload(source(16))
        with self.assertRaises(ValueError): client.commit(0,0,enable=True)
        with self.assertRaises(ValueError): client.control(0,released=False,enabled=True)
        self.assertEqual(transport.frames,[])

    def test_no_retry_or_cleanup_after_unknown_upload(self):
        transport=Transport(); transport.fail_at=4
        client=SpiClient(transport,16)
        with self.assertRaises(OutcomeUnknown) as caught: client.upload(source())
        self.assertEqual(len(transport.frames),4)
        self.assertEqual(caught.exception.request.operation,Op.WORD)
        self.assertEqual(caught.exception.request.argument>>16,1)
        self.assertEqual(client.sequence,4)

    def test_explicit_rejection_and_corrupt_response(self):
        transport=Transport(); transport.result=Result.RETRY_FLUSH
        client=SpiClient(transport)
        with self.assertRaises(CommandRejected) as caught: client.put_byte(0,0x55)
        self.assertTrue(caught.exception.response.retryable)
        self.assertEqual(len(transport.frames),1)
        bad=SpiClient(lambda frame: bytes(17))
        with self.assertRaises(OutcomeUnknown): bad.get_byte(0)

    def test_activation_requires_tag_bank_valid_and_no_pending(self):
        transport=Transport(); tag=0xabcd
        live=tag | (1<<19) | (1<<20) | (1<<22)
        transport.statuses=[live|(1<<24), live^1, live^(1<<19), live^(1<<20), live]
        status=SpiClient(transport).wait_active(1,1,tag,max_polls=5)
        self.assertEqual(status['resident_tag'],tag)
        self.assertEqual(len(transport.frames),5)
        transport=Transport(); transport.statuses=[live|(1<<21)|(1<<25)]
        with self.assertRaises(ActivationFailed): SpiClient(transport).wait_active(1,1,tag)
        self.assertEqual(len(transport.frames),1)
        transport=Transport(); transport.statuses=[live|(1<<24)]*2
        with self.assertRaises(TimeoutError): SpiClient(transport).wait_active(1,1,tag,max_polls=2)
        self.assertEqual(len(transport.frames),2)

    def test_identifier_wrap(self):
        transport=Transport(); client=SpiClient(transport)
        for value in range(257): client.put_byte(0,value&255)
        self.assertEqual([frame[1] for frame in transport.frames],list(range(256))+[0])


if __name__=='__main__':
    unittest.main()
