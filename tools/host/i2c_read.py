"""Ordered development FIFO driver state for host-paced I2C reads.

No transport access. Retain/retry a returned token until the FIFO accepts it;
do not call next_token again for retries. Complete responses do not prove STOP.
"""
from i2c_read1 import request_byte


class ReadSession:
    def __init__(self, address, length):
        self.request = request_byte(address)
        if type(length) is not int or length < 1:
            raise ValueError('read length must be a positive integer')
        self.length = length
        self.phase = 'request'
        self.rejected = False
        self.data = bytearray()

    @property
    def done(self):
        return self.phase == 'done'

    def next_token(self):
        """Return the next request/ACK-policy token; require each prior response."""
        if self.phase == 'request':
            self.phase = 'address_response'
            return self.request
        if self.phase == 'next_byte':
            self.phase = 'data_response'
            return int(len(self.data) == self.length - 1)
        raise RuntimeError('no token available: await response or session is done')

    def accept_response(self, value):
        if type(value) is not int or not 0 <= value <= 255:
            raise ValueError('response must be a byte')
        if self.phase == 'address_response':
            if value & 0xFE != (self.request << 1) & 0xFE:
                raise ValueError('address echo mismatch')
            self.rejected = bool(value & 1)
            self.phase = 'done' if self.rejected else 'next_byte'
        elif self.phase == 'data_response':
            self.data.append(value)
            self.phase = 'done' if len(self.data) == self.length else 'next_byte'
        else:
            raise RuntimeError('response without an outstanding request')

    def result(self):
        """Return bytes, or None for address NACK; lifecycle completion is separate."""
        if not self.done:
            raise RuntimeError('response is incomplete')
        return None if self.rejected else bytes(self.data)
