"""Synchronous SPI host operations over a caller-supplied 17-byte transport.

The transport must complete one mode-0 CS selection per call, return all received
bytes, and enforce its own I/O timeout. No device is opened and nothing is retried.
One client owns the link; concurrent calls/external channel changes are unsupported.
"""
from dev_image import pack, integer
from spi_host import Request, Op, Result, decode_status, decode_lifecycle, decode_queues, decode_levels


class OutcomeUnknown(RuntimeError):
    def __init__(self, request):
        self.request = request
        super().__init__(f'No trustworthy response for {request.operation.name}; do not blindly retry')


class CommandRejected(RuntimeError):
    def __init__(self, request, response):
        self.request, self.response = request, response
        super().__init__(f'{request.operation.name}: {response.result.name}')


class ActivationFailed(RuntimeError):
    def __init__(self, status):
        self.status = status
        super().__init__('Channel entered ERROR while awaiting activation')


class SwapCancelled(RuntimeError):
    """No safe point came in time. The old program still runs, and commit() can be tried again."""
    def __init__(self, status):
        self.status = status
        super().__init__('Swap cancelled; the old program is still running')


class SpiClient:
    def __init__(self, exchange, depth=32):
        if not callable(exchange) or depth not in range(16, 65, 2):
            raise ValueError('need an exchange callable and an even depth, 16 to 64')
        self.exchange, self.depth, self.sequence = exchange, depth, 0

    def command(self, operation, channel, argument=0, bank=0):
        request = Request(self.sequence, Op(operation), channel, argument, bank)
        frame = request.frame()  # Local validation precedes any transport action.
        self.sequence = (self.sequence + 1) & 255
        try:
            response = request.response(self.exchange(frame))
        except Exception as exc:
            raise OutcomeUnknown(request) from exc
        if response.result != Result.OK:
            raise CommandRejected(request, response)
        return response.payload

    def control(self, channel, *, released=True, enabled=False):
        if type(released) is not bool or type(enabled) is not bool:
            raise ValueError('control flags must be boolean')
        self.command(Op.CONTROL, channel, int(released) | (int(enabled) << 1))

    def status(self, channel):
        return decode_lifecycle(self.command(Op.STATUS, channel, 1), 32 if self.depth > 32 else 4)

    def basic_status(self, channel):
        return decode_status(self.command(Op.STATUS, channel))

    def upload(self, source, *, begin_tries=1):
        """Accept the assembler's SOURCE image object; stop at the first rejection.

        Does not reset, enable, commit, retry or abort on the caller's behalf.
        A failed upload can leave a partial staging image; inspect the exception.
        begin_tries: how often to ask again while a program runs its second half there.
        """
        image = pack(source)
        if image['program_words'] != self.depth or image['config_words'] != 4:
            raise ValueError('image must match configured device depth and include four config words')
        channel, bank = image['channel'], image['bank']
        status = self.status(channel)
        if not status['reset_released'] or status['update_pending'] or status['bank'] == bool(bank):
            raise ValueError('upload requires a released channel and unlocked inactive bank')
        while True:
            try:
                self.command(Op.BEGIN, channel, (image['tag'] << 16) | image['expected_crc'], bank)
                break
            except CommandRejected as refusal:
                begin_tries -= 1
                if refusal.response.result != Result.RETRY_LOAD or begin_tries < 1:
                    raise
        for index, word in enumerate(image['words']):
            self._load_step(begin_tries, Op.WORD, channel, (index << 16) | word, bank)
        self._load_step(begin_tries, Op.FINISH, channel, 0, bank)
        return image

    def _load_step(self, tries, op, channel, argument, bank):
        """A long program can cross into this bank on the very clock that the load began.
        It is then refused, and nothing changes, until the program comes back."""
        for left in range(tries, -1, -1):
            try:
                return self.command(op, channel, argument, bank)
            except CommandRejected as refusal:
                if refusal.response.result != Result.RETRY_LOAD or not left:
                    raise

    def start(self, sources, *, timeout=60000, flush=0, enable=True, max_tries=1000):
        """Swap in a program of one or two halves from proto_asm.make_images.

        The old program keeps running until the first half takes over. The second half
        follows. Until it arrives, FJMP does nothing and the program runs on past it.
        That needs a tag unlike the old program's, whose other half may still be loaded.
        """
        first = sources[0]
        if len(sources) > 1:
            status = self.status(first['channel'])
            if status['active_valid'] and status['resident_tag'] == first['tag']:
                raise ValueError('a program of two halves needs a tag unlike the one it replaces')
        self.upload(first, begin_tries=max_tries)
        self.commit(first['channel'], timeout, flush=flush, enable=enable)
        self.wait_active(first['channel'], first['bank'], first['tag'], max_polls=max_tries)
        for second in sources[1:]:
            self.upload(second, begin_tries=max_tries)

    def commit(self, channel, timeout, *, flush=0, enable=False, keep=False):
        """Ask for the swap at the next safe point, at most `timeout` clocks away. If none comes the
        channel stops with an error, or with keep=True the old program carries on undisturbed."""
        timeout = integer(timeout, 1, 65535, 'timeout')
        flush = integer(flush, 0, 3, 'flush')
        if type(enable) is not bool or type(keep) is not bool:
            raise ValueError('enable and keep must be boolean')
        self.command(Op.COMMIT_ENABLE if enable else Op.COMMIT, channel, (keep << 18) | (flush << 16) | timeout)

    def wait_active(self, channel, bank, tag, *, max_polls=100):
        bank = integer(bank, 0, 1, 'bank')
        tag = integer(tag, 0, 65535, 'tag')
        max_polls = integer(max_polls, 1, 1000000, 'max_polls')
        for _ in range(max_polls):
            status = self.status(channel)
            if status['error']:
                raise ActivationFailed(status)
            if (status['active_valid'] and not status['update_pending'] and
                    status['bank'] == bool(bank) and status['resident_tag'] == tag):
                return status
            if status['timeout_seen'] and not status['update_pending']:
                raise SwapCancelled(status)
        raise TimeoutError('Activation not observed within max_polls; channel was not reset')

    def put_byte(self, channel, value):
        self.command(Op.TX, channel, value)

    def get_byte(self, channel):
        return self.command(Op.RX, channel)

    def put_bytes(self, channel, data):
        """Queue bytes that are known to fit, four to a command (extended core)."""
        data = bytes(data)
        for at in range(0, len(data), 4):
            self._put_some(channel, data[at:at + 4])

    def _put_some(self, channel, part):
        self.command(Op.TX1 + len(part) - 1, channel, int.from_bytes(part, 'big'))

    def get_bytes(self, channel, count):
        """Read bytes that are known to be waiting, four to a command (extended core)."""
        data = b''
        while len(data) < count:
            size = min(4, count - len(data))
            data += self.command(Op.RX1 + size - 1, channel).to_bytes(size, 'big')
        return data

    def send(self, channel, data, *, max_tries=100000):
        """Queue any number of bytes, waiting for the program to make space (extended core)."""
        data, tries = bytes(data), 0
        while data:
            try:
                self._put_some(channel, data[:4])
                data = data[4:]
            except CommandRejected as refusal:
                tries += 1
                if refusal.response.result != Result.WOULD_BLOCK or tries >= max_tries:
                    raise

    def clear_tx(self, channel):
        self.command(Op.CLEAR_TX, channel)

    def queues(self, channel):
        return decode_queues(self.command(Op.STATUS, channel, 2))

    def levels(self, channel):
        return decode_levels(self.command(Op.STATUS, channel, 3))

    def put_packet(self, channel, data):
        """Queue bytes that are known to fit, and show the program all of them at once (long queues)."""
        data = bytes(data)
        for at in range(0, len(data), 4):
            part = data[at:at + 4]
            self.command(Op.HIDE1 + len(part) - 1, channel, int.from_bytes(part, 'big'))
        self.command(Op.SHOW_TX, channel)

    def line_word(self, index, value, channel=0):
        self.command(Op.LINE, channel, (index << 16) | integer(value, 0, 65535, 'line word'))

    def link(self, channel, on=True):
        """Send this channel's received bytes to the other channel's send queue instead of the host (long queues).
        For a channel without the packet engine. With it, use line_setup(link=True)."""
        self.line_word(10, on << 3, channel)

    def line_setup(self, words, channel, counted=False, link=False):
        """Load line_config.words() into a channel's packet engine and switch it on.
        counted: each group of received bytes starts with its length, two bytes, low first (long queues).
        link: they go to the other channel's send queue instead of the host (long queues)."""
        self.line_word(10, 0, channel)
        for index, value in enumerate(words):
            self.line_word(index, value, channel)
        self.line_word(10, 1 | counted << 1 | link << 3, channel)
