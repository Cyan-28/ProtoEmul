"""Codec for the provisional 17-byte SPI host exchange; no device I/O or retries."""
from dataclasses import dataclass
from enum import IntEnum


class Op(IntEnum):
    STATUS = 0x00
    CONTROL = 0x01
    BEGIN = 0x10
    WORD = 0x11
    FINISH = 0x12
    ABORT = 0x13
    COMMIT = 0x20
    COMMIT_ENABLE = 0x21
    TX = 0x30
    RX = 0x31
    CLEAR_TX = 0x32  # extended core only: discard bytes not yet sent
    SHOW_TX = 0x33  # long queues only: let the program see bytes queued by HIDE1-4
    TX1, TX2, TX3, TX4 = range(0x34, 0x38)  # extended core only: queue all the bytes or none
    RX1, RX2, RX3, RX4 = range(0x38, 0x3c)  # extended core only: read all the bytes or none
    HIDE1, HIDE2, HIDE3, HIDE4 = range(0x3c, 0x40)  # long queues only: like TX1-4, but hidden until SHOW_TX
    LINE = 0x40  # extended core only: packet line engine settings


class Result(IntEnum):
    OK = 0
    BAD_COMMAND = 1
    REJECTED = 2
    RETRY_FLUSH = 3
    WOULD_BLOCK = 4
    RETRY_LOAD = 5
    CHANNEL_RESET = 6


@dataclass(frozen=True)
class Request:
    sequence: int
    operation: Op
    channel: int
    argument: int = 0
    bank: int = 0

    def frame(self) -> bytes:
        """17 transmit bytes, held under one CS; receive response at offsets 9..16."""
        if not 0 <= self.sequence <= 255 or self.channel not in (0, 1):
            raise ValueError('sequence or channel out of range')
        op = Op(self.operation)
        if self.bank not in (0, 1) or (self.bank and op not in
                                      (Op.BEGIN, Op.WORD, Op.FINISH, Op.ABORT)):
            raise ValueError('invalid bank selector')
        arg = self.argument
        if not 0 <= arg <= 0xffffffff:
            raise ValueError('argument must fit 32 bits')
        if op == Op.STATUS and arg not in (0, 1, 2, 3):
            raise ValueError('unknown status page')
        if (op in (Op.FINISH, Op.ABORT, Op.RX, Op.CLEAR_TX, Op.SHOW_TX) or Op.RX1 <= op <= Op.RX4) and arg:
            raise ValueError('reserved argument must be zero')
        if op == Op.CONTROL and arg not in (0, 1, 3):
            raise ValueError('CONTROL: 0 reset, 1 released/disabled, 3 enabled')
        if op == Op.WORD and (arg >> 24 or (arg >> 16) >= 68):
            raise ValueError('word index outside largest supported image')
        if op in (Op.COMMIT, Op.COMMIT_ENABLE) and (arg >> 19 or not arg & 0xffff):
            raise ValueError('COMMIT needs a nonzero timeout, two flush bits and the keep bit')
        if op == Op.LINE and (arg >> 20 or (arg >> 16) > 10):
            raise ValueError('LINE needs an index 0..10 and 16 data bits')
        if op == Op.TX and arg > 255:
            raise ValueError('TX argument must be a byte')
        if (Op.TX1 <= op <= Op.TX4 or Op.HIDE1 <= op <= Op.HIDE4) and arg >> 8 * ((op & 3) + 1):
            raise ValueError('more bytes than the operation sends')
        return bytes((0xa5, self.sequence, op, self.channel | (self.bank << 1))) + \
            arg.to_bytes(4, 'big') + bytes(9)

    def response(self, received: bytes) -> 'Response':
        """Require the full exchange and matching identifier/opcode; never retry."""
        self.frame()  # Reject invalid requests even when only decoding a response.
        if not isinstance(received, bytes) or len(received) != 17:
            raise ValueError('expected exactly 17 received bytes')
        packet = received[9:]
        if packet[0] != 0x5a or packet[1] != self.sequence or packet[3] != self.operation:
            raise ValueError('response framing or command correlation failed')
        result = Result(packet[2])
        payload = int.from_bytes(packet[4:], 'big')
        if result != Result.OK and payload:
            raise ValueError('failed operation has invalid payload')
        if result == Result.OK:
            mask = ({0: 0x3fffff, 1: 0x1fffffff, 2: 0x1d3f3f, 3: 0x0fff0fff}[self.argument]
                    if self.operation == Op.STATUS else 0xff if self.operation == Op.RX else
                    (1 << 8 * (self.operation - Op.RX1 + 1)) - 1
                    if Op.RX1 <= self.operation <= Op.RX4 else 0)
            if payload & ~mask:
                raise ValueError('reserved response payload bits set')
        return Response(result, payload)


@dataclass(frozen=True)
class Response:
    result: Result
    payload: int

    @property
    def retryable(self) -> bool:
        """Only these explicit rejections establish that no operation occurred."""
        return self.result in (Result.RETRY_FLUSH, Result.WOULD_BLOCK, Result.RETRY_LOAD)


def decode_status(payload: int) -> dict:
    if not 0 <= payload <= 0x3fffff:
        raise ValueError('reserved status bits set')
    names = ('reset_released', 'enabled', 'bank', 'image_ready', 'active_valid',
             'error', 'sequencer_fault', 'rx_overflow', 'runtime_active')
    status = {name: bool(payload & (1 << bit)) for bit, name in enumerate(names)}
    status['pc'] = (payload >> 9) & 63
    status['tx_count'] = (payload >> 15) & 31 | (payload >> 21) << 5
    status['second_half'] = bool(payload >> 20 & 1)  # pc is in the inactive bank
    return status


def decode_lifecycle(payload: int, depth: int = 4) -> dict:
    """STATUS page 1 is one atomic snapshot; tag is active only when valid is true."""
    if not 0 <= payload <= 0x1fffffff:
        raise ValueError('reserved lifecycle bits set')
    names = ('bank', 'active_valid', 'error', 'reset_released', 'enabled',
             'update_pending', 'timeout_seen')
    status = {name: bool(payload & (1 << bit)) for bit, name in enumerate(names, 19)}
    status['resident_tag'] = payload & 0xffff
    status['rx_count'] = ((payload >> 16) & 7) | ((payload >> 26) << 3)
    status['rx_empty'] = status['rx_count'] == 0
    # Queue depth is 4 on the basic core and 32 on the extended one.
    status['rx_full'] = status['rx_count'] == depth
    return status


def decode_queues(payload: int) -> dict:
    """STATUS page 2, extended core: queue levels and the packet line engine."""
    if payload & ~0x1d3f3f:
        raise ValueError('reserved queue status bits set')
    names = {16: 'line_enabled', 18: 'line_busy', 19: 'line_underrun', 20: 'line_long_low'}
    status = {name: bool(payload & (1 << bit)) for bit, name in names.items()}
    status['rx_count'], status['tx_used'] = payload & 63, (payload >> 8) & 63
    return status


def decode_levels(payload: int) -> dict:
    """STATUS page 3, long queues only: how many bytes each queue really holds. The other pages stop at 63."""
    if payload & ~0x0fff0fff:
        raise ValueError('reserved queue level bits set')
    return {'rx_count': payload >> 16, 'tx_used': payload & 0xfff}
