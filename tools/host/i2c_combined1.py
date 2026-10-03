"""Transport-free session for write-prefix / repeated START / one-byte read.

peek_token is stable across FIFO retries. Call accept_token ONLY after acceptance.
done means STOP token accepted, never physical STOP completion. A pending-update
watchdog is required to bound an abandoned transaction; there is no autonomous
NACK-to-STOP path in this compact program.
"""
from collections import deque
from i2c_read1 import request_byte


class CombinedReadSession:
    def __init__(self, address, prefix):
        self.read_address = request_byte(address)
        if not isinstance(prefix, (bytes, bytearray)) or not prefix:
            raise ValueError('prefix must be nonempty bytes or bytearray')
        self.transfers = deque([self.read_address & 0xfe, *prefix, self.read_address, 255])
        self.read_address_index = len(prefix) + 1
        self.index = 0
        self.tokens = deque([3, 0, self.transfers[0]])
        self.response = []
        self.rejected_at = None
        self.value = None
        self.done = False
        self.stopping = False

    def peek_token(self):
        """Return a pending token, or None while awaiting responses / when done."""
        return self.tokens[0] if self.tokens else None

    def accept_token(self):
        if not self.tokens:
            raise RuntimeError('no pending token to accept')
        self.tokens.popleft()
        if self.stopping:
            self.done = True

    def accept_response(self, value):
        if type(value) is not int or not 0 <= value <= 255:
            raise ValueError('response must be a byte')
        if self.tokens or self.done or self.stopping:
            raise RuntimeError('response without an outstanding transfer')
        if not self.response:
            self.response.append(value)
            return
        status = self.response[0]
        reading = self.index == self.read_address_index + 1
        if status & 0xfe != (value << 1) & 0xfe:
            raise ValueError('response pair disagrees')
        if not reading and value != self.transfers[0]:
            raise ValueError('transmitted byte echo mismatch')
        if reading and not status & 1:
            raise ValueError('final read must report controller NACK')
        # Validation above is non-consuming: a malformed second byte can be retried.
        self.response.clear()
        self.transfers.popleft()
        if reading:
            self.value = value
        elif status & 1:
            self.rejected_at = self.index
        if reading or self.rejected_at is not None:
            self.tokens.append(2)
            self.stopping = True
        else:
            self.index += 1
            if self.index == self.read_address_index:
                self.tokens.append(3)
            self.tokens.extend([0, self.transfers[0]])

    def result(self):
        if not self.done:
            raise RuntimeError('STOP token has not been accepted')
        return self.value
