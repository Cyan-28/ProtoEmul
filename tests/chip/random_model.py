"""Source-level oracle for the randomized chip test.

Instruction semantics come from instruction-set.md and packet-instructions.md.
Transfer timing follows the DIV and paired transfer handoffs. The assembler
only encodes the separate stream sent to the chip.
"""
from dataclasses import dataclass, field


DEPTH = 64
CAPACITY = 32
MASK32 = 0xFFFFFFFF


@dataclass(frozen=True)
class Image:
    source: str
    tag: int
    period: int
    first_delay: int
    width: int
    lsb_first: bool
    count: int = 8
    illegal_word: int | None = None

    def operations(self):
        labels, rows = {}, []
        for line in self.source.splitlines():
            if ":" in line:
                label, line = line.split(":", 1)
                labels[label.strip()] = len(rows)
            if line.strip():
                rows.append(line.split())

        def operand(token):
            if token in labels:
                return labels[token]
            if token.isalpha() or token.startswith("MATCH"):
                return token
            return int(token, 0)

        return [(op, *map(operand, args)) for op, *args in rows]


@dataclass
class Queue:
    visible: list = field(default_factory=list)
    tentative: list = field(default_factory=list)

    @property
    def used(self):
        return len(self.visible) + len(self.tentative)


@dataclass
class Transfer:
    mode: str
    remaining: int
    due: int
    serial: list
    sampled: list = field(default_factory=list)
    high: bool = False


class Channel:
    def __init__(self):
        self.released = self.enabled = self.error = self.timeout = False
        self.bank = self.tag = self.data = self.drive = 0
        self.tx, self.rx = Queue(), Queue()
        self.staged = self.image = self.loading = None
        self.initialize()

    def initialize(self):
        self.pc = self.a = self.loop = self.received = self.qualified = 0
        self.fault = self.overflow = self.safe = False
        self.spare = 0
        self.back = 0                       # where RET goes
        self.transfer = None

    def activate(self, image, bank, flush):
        self.image, self.bank, self.tag = image, bank, image.tag
        self.program = image.operations()
        self.staged = None
        self.initialize()
        if flush & 1:
            self.tx = Queue()
        else:
            self.tx.visible[:0] = self.tx.tentative
            self.tx.tentative.clear()
        if flush & 2:
            self.rx = Queue()
        else:
            self.rx.tentative.clear()

    def pins(self, mask, data, drive):
        self.data = (self.data & ~mask) | (data & mask)
        self.drive = (self.drive & ~mask) | (drive & mask)

    def decision(self, condition):
        if condition == "PACKET":
            return bool(self.tx.visible) and len(self.tx.visible) > self.tx.visible[0]
        if condition == "TXDATA":
            return bool(self.tx.visible)
        if condition == "RXEMPTY":
            return not self.rx.visible
        if condition in ("MATCH0", "MATCH1"):
            return self.a & 0xFFFF == 0
        return False  # line engine off in the source-level scenarios

    def launch(self, op, count, cycle):
        image = self.image
        order = range(image.width) if image.lsb_first else range(image.width - 1, -1, -1)
        serial = [(self.a >> index) & 1 for index in order]
        self.received = 0
        self.transfer = Transfer(op, count or image.count, cycle + image.first_delay, serial)
        if op == "PXFER":
            self.pins(3, serial[0], 3)

    def timer(self, cycle, pins):
        transfer = self.transfer
        if transfer is None or transfer.due != cycle:
            return
        if transfer.mode == "XFER":
            self.pins(1, transfer.serial.pop(0) if transfer.serial else 0, 1)
        elif transfer.mode == "PXFER":
            transfer.high = not transfer.high
            if transfer.high:
                self.pins(2, 2, 2)
                transfer.sampled.append((pins >> 2) & 1)
                if transfer.serial:
                    transfer.serial.pop(0)
            else:
                self.pins(3, transfer.serial[0] if transfer.serial else 0, 3)
        else:
            transfer.sampled.append(pins & 1)

        transfer.remaining -= 1
        transfer.due += self.image.period
        if not transfer.remaining:
            bits = transfer.sampled[-self.image.width:]
            if self.image.lsb_first:
                bits = [0] * (self.image.width - len(bits)) + bits
            else:
                bits = bits[::-1]
            self.received = sum(bit << index for index, bit in enumerate(bits))
            self.transfer = None

    def step(self, cycle, pins):
        active = self.transfer is not None
        if not self.error:
            self.timer(cycle, pins)
        if not self.enabled or self.image is None or self.fault or self.error:
            self.qualified = 0
            return
        op, *args = self.program[self.pc] if self.pc < len(self.program) else ("TRAP",)
        if op in ("TRAP", "ILLEGAL", "LNEXT", "LGET", "LPUT", "LPUTA", "LEND", "LENDCRC"):
            self.fault = True
            return
        following = self.pc + 1
        if op == "PIN":
            self.pins(*args)
            self.safe = False
        elif op == "ODBIT":
            pin, index = args
            self.pins(1 << pin, 0, ((~self.a >> index) & 1) << pin)
            self.safe = False
        elif op in ("WAITPIN", "QUALIFY"):
            pin, level = args[:2]
            if (pins >> pin) & 1 != level:
                self.qualified = 0
                return
            if op == "QUALIFY" and self.qualified < args[2] * self.image.period:
                self.qualified += 1
                return
        elif op == "SAMPLE":
            self.a = (pins >> args[0]) & 1
        elif op == "SAMPLESHIFT":
            self.a = ((self.a << 1) | ((pins >> args[0]) & 1)) & MASK32
        elif op in ("XFER", "RXFER", "PXFER"):
            if active:
                return
            self.launch(op, args[0], cycle)
            self.safe = False
        elif op in ("WAIT", "READRX", "SAFE"):
            if active:
                return
            if op == "READRX":
                self.a = self.received
            if op == "SAFE":
                self.safe = True
        elif op == "MOVI":
            self.a = args[0]
        elif op == "ORI":
            self.a |= args[0]
        elif op == "COPY":
            self.spare = self.a
        elif op == "SWAP":
            self.a, self.spare = self.spare, self.a
        elif op == "XORI":
            self.a ^= args[0]
        elif op == "ADDI":
            self.a = (self.a + args[0]) & MASK32
        elif op == "SHL":
            self.a = (self.a << args[0]) & MASK32
        elif op == "SHR":
            self.a >>= args[0]
        elif op == "JMP":
            following = args[0]
        elif op == "CALL":
            self.back, following = following, args[0]
        elif op == "RET":
            following = self.back
        elif op == "JBIT":
            index, level, target = args
            if (self.a >> index) & 1 == level:
                following = target
        elif op == "SETLOOPW":
            self.loop = (self.a & 7) << 8 | self.a >> 8 & 255
        elif op in ("SETLOOP", "SETLOOPA"):
            self.loop = args[0] if op == "SETLOOP" else self.a & 255
        elif op == "LOOP":
            if self.loop > 1:
                following = args[0]
            self.loop = max(0, self.loop - 1)
        elif op in ("SKEQ", "SKNE"):
            if (self.a & 255 == args[0]) == (op == "SKEQ"):
                following += 1
        elif op in ("JIF", "JNOT"):
            if self.decision(args[0]) == (op == "JIF"):
                following = args[1]
        elif op in ("POP", "POPT"):
            if not self.tx.visible:
                return
            self.a = self.tx.visible.pop(0)
            if op == "POPT":
                self.tx.tentative.append(self.a)
            else:
                self.tx.tentative.clear()
            self.safe = False
        elif op in ("PUSH", "PUSHT", "TRYPUSH"):
            if self.rx.used == CAPACITY:
                if op == "PUSH":
                    return
                if op == "TRYPUSH":
                    self.overflow = True
            else:
                self.safe = False
                if op == "PUSHT":
                    self.rx.tentative.append(self.a & 255)
                else:
                    self.rx.visible.extend([*self.rx.tentative, self.a & 255])
                    self.rx.tentative.clear()
        elif op == "KEEPTX":
            self.tx.tentative.clear()
        elif op == "REWIND":
            self.tx.visible[:0] = self.tx.tentative
            self.tx.tentative.clear()
        elif op == "KEEPRX":
            self.rx.visible.extend(self.rx.tentative)
            self.rx.tentative.clear()
        elif op == "DROPRX":
            self.rx.tentative.clear()
        else:
            assert op == "NOP", op
        self.qualified = 0
        self.pc = following

    def status(self, page):
        if page == 0:
            flags = (self.released, self.enabled, self.bank, self.staged is not None,
                     self.image is not None and not self.error, self.error, self.fault,
                     self.overflow, self.transfer is not None)
            return sum(flag << index for index, flag in enumerate(flags)) | (self.pc & 63) << 9 \
                | (self.tx.used & 31) << 15 | (self.tx.used >> 5) << 21
        if page == 1:
            flags = (self.bank, self.image is not None and not self.error, self.error,
                     self.released, self.enabled, False, self.timeout)
            count = len(self.rx.visible)
            return (self.tag | (count & 7) << 16 | (count >> 3) << 26
                    | sum(flag << index for index, flag in enumerate(flags, 19)))
        return len(self.rx.visible) | self.tx.used << 8
