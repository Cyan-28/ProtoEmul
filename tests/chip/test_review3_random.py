"""Random programs, swaps and multi-byte host commands, compared with a model on every clock.

test_random.py swaps only stopped channels, leaves out JPIN, WAITPINT, STOP and POPS, and
sends single bytes. Here both channels run while they are replaced, programs are random
instruction lists, and the host uses the shortest frame timing it is allowed. The model
extends the one written from the documents, with findings 1 and 2 of the third review
repaired as suggested there, so on an unrepaired src/ this test can fail. Every pin is compared on every clock and
every host answer in full. PE_REVIEW3_SEED and PE_REVIEW3_ROUNDS extend the run.
"""
from collections import Counter, deque
import os
import random

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import FallingEdge, ReadOnly, RisingEdge, Timer

from random_model import CAPACITY, Channel, Image
from test_random import CLOCK_PS, Differential, SpiPins, image_from, reset_chip
from test_review2_repros import listen, start
from spi_host import Op, Result

SEED = int(os.environ.get("PE_REVIEW3_SEED", "1"), 0)
ROUNDS = int(os.environ.get("PE_REVIEW3_ROUNDS", "1"))
WRITES, READS = range(Op.TX1, Op.TX4 + 1), range(Op.RX1, Op.RX4 + 1)
met = Counter()                   # how often each rare situation was reached


class BitCheck:
    """The check over single bits, from packet-instructions.md: the bits are kept, and judged anew when asked."""

    def __init__(self, settings=(0, 0, 0)):
        self.polynomial, self.ones, self.stuff = settings
        self.new()
        self.fresh = False

    def run(self):
        """How many equal bits came last, stuffed ones included."""
        return next((n for n, bit in enumerate(reversed(self.seen)) if bit != self.seen[-1]), len(self.seen))

    def take(self, bit):
        self.stuffed = bool(self.stuff) and self.run() >= self.stuff and bit != self.seen[-1]
        self.broken |= bool(self.stuff) and self.run() >= self.stuff and bit == self.seen[-1]
        self.seen.append(bit)
        if not self.stuffed:
            self.kept.append(bit)
        return self.stuffed

    def new(self):
        self.seen, self.kept, self.stuffed, self.broken, self.fresh = [], [], False, False, True

    def crc(self):
        """Bit 0 is the first to send. Before the first CHECKNEW the register starts from 0."""
        value = (1 << self.ones) - 1 if self.fresh else 0
        for bit in self.kept:
            value = value >> 1 ^ (self.polynomial if (value ^ bit) & 1 else 0)
        return value


class LiveChannel(Channel):
    """Adds the later instructions and a swap requested while the program runs."""

    def __init__(self, check=(0, 0, 0)):
        super().__init__()
        self.check = BitCheck(check)
        self.valid = False
        self.pending = None           # (image, flush) from the request until it is over
        self.deadline = None          # clocks left; None on the clock of the request
        self.hold = 0                 # clock within the exchange of programs
        self.settle = 0               # clocks until the inputs may be used
        self.clearing = False         # the host empties the send queue on this clock
        self.clear_due = False        # and will do so on the next one, a clock after its command
        self.failing = self.stopping = False
        self.trace = deque(maxlen=24)

    def flushing(self, which):
        return self.hold == 3 and bool(self.pending[1] & which)

    def received_bits(self):
        width, bits = self.image.width, self.transfer.sampled[-self.image.width:]
        bits = [0] * (width - len(bits)) + bits if self.image.lsb_first else bits[::-1]
        return sum(bit << index for index, bit in enumerate(bits))

    def timer(self, cycle, pins):
        transfer = self.transfer
        if transfer is not None and transfer.due == cycle and transfer.mode == "XFER":
            transfer.sampled.append(pins & 1)      # not documented: XFER also shifts pin 0 in
        super().timer(cycle, pins)

    def exchange(self):
        if self.hold == 1:
            self.bank, self.tag = 1 - self.bank, self.pending[0].tag
        elif self.hold == 2:
            self.image, self.program = self.pending[0], self.pending[0].operations()
            self.initialize()
        else:
            for queue, bit in ((self.tx, 1), (self.rx, 2)):
                if self.pending[1] & bit:
                    queue.visible.clear()
                elif bit == 1:
                    queue.visible[:0] = queue.tentative
                queue.tentative.clear()
            self.pending, self.valid, self.hold, self.settle = None, True, -1, 2
        self.hold += 1

    def finish_stop(self):
        if self.stopping and self.transfer is not None:
            self.received = self.received_bits()
            self.transfer = None
        self.stopping = False

    def step(self, cycle, pins):
        if self.failing:              # the error shows one clock before the request is dropped
            self.pending, self.failing = None, False
        if self.hold:
            return self.exchange()
        active = self.transfer is not None
        running = self.valid and self.enabled and not self.fault and not self.error
        op, *args = (self.program[self.pc] if running and self.pc < len(self.program) else ("TRAP",))
        if self.pending and not self.error:
            safe = not self.valid or self.safe or (running and op == "SAFE")
            if not active and safe and self.deadline is not None:   # never on the clock of the request
                met["swap at once" if self.deadline == self.pending[2] else "swap later"] += self.valid
                self.valid, self.hold, self.safe, self.qualified = False, 1, False, 0
                return
            if self.deadline == 1:
                met["deadline"] += 1
                self.error = self.timeout = self.failing = True
                self.valid = self.safe = False
                self.finish_stop()    # a STOP on the clock before still ends its transfer
                return
            self.deadline = self.deadline - 1 if self.deadline else self.pending[2]
        if self.error:
            return
        settled = not self.settle
        self.settle = max(0, self.settle - 1)
        event = active and self.transfer.due == cycle
        stopped, self.stopping = self.stopping, False
        if not running:
            self.timer(cycle, pins)
            self.qualified = 0
        elif (op in ("PIN", "ODBIT") and event) or (op in ("POP", "POPT", "POPS") and self.clearing) or (
                stopped and op in ("XFER", "RXFER", "PXFER")) or (
                not settled and op in ("WAITPIN", "QUALIFY", "SAMPLE", "SAMPLESHIFT", "JPIN",
                                       "XFER", "RXFER", "PXFER")):
            met[f"{op} kept waiting"] += 1
            self.timer(cycle, pins)   # these wait for the clock to be free
            self.qualified = 0
        elif op in ("WAITPINT", "JPIN", "STOP", "POPS", "CHECKNEW", "CHECKBIT", "READCHECK"):
            self.timer(cycle, pins)
            self.qualified = 0
            self.added(op, args, active, settled, pins)
            if op == "STOP" and event:
                met["STOP with an event"] += 1
                met["STOP with the last event"] += self.transfer is None
            if op == "STOP" and active:
                # Finding 1: src/ loses a transfer started one clock after this. With the
                # repair suggested there, the transfer starts a clock later instead.
                self.stopping = True
                if self.transfer is not None:
                    self.transfer.due = None
        else:
            super().step(cycle, pins)
            if op in ("KEEPTX", "KEEPRX"):
                self.safe = False     # as documented; finding 2: src/ keeps it
        if stopped and self.transfer is not None:
            self.received = self.received_bits()
            self.transfer = None

    def added(self, op, args, active, settled, pins):
        following = self.pc + 1
        if op == "WAITPINT":
            if active and not (settled and (pins >> args[0]) & 1 == args[1]):
                return
        elif op == "JPIN":
            if (pins >> args[0]) & 1 == args[1]:
                following = args[2]
        elif op == "CHECKNEW":
            self.check.new()
        elif op == "CHECKBIT":
            if self.check.take(self.a & 1):
                self.a >>= 1
                met["stuffed bit"] += 1
        elif op == "READCHECK":
            self.a = self.check.crc()
        elif op == "POPS":
            if not self.tx.visible:
                return
            self.a = (self.a << 8 | self.tx.visible.pop(0)) & 0xFFFFFFFF
            self.tx.tentative.clear()
            self.safe = False
        self.pc = following

    def decision(self, condition):
        if condition == "STUFFED":
            return self.check.stuffed
        if condition == "CHECKED":
            good = self.check.crc() == 0 and not self.check.broken    # the residue is left at 0
            met["check right" if good else "check wrong"] += 1
            return good
        return super().decision(condition)

    def status(self, page):
        value = super().status(page)
        if page == 0:
            return value & ~(1 << 4) | self.valid << 4
        if page == 1:
            return value & ~(1 << 20) | self.valid << 20 | (self.pending is not None) << 24
        return value


class FastPins(SpiPins):
    """Frames at the shortest allowed set-up, hold and gap, sometimes ended early."""

    def __init__(self, dut, rng):
        super().__init__(dut)
        self.rng = rng

    async def exchange(self, op, channel, arg=0, bank=0, bits=136):
        sequence = self.sequence
        self.sequence = (sequence + 1) & 255
        frame = int.from_bytes(bytes((0xA5, sequence, op, channel | bank << 1)) + arg.to_bytes(4, "big")
                               + self.rng.randbytes(9), "big")
        await FallingEdge(self.dut.clk)
        response = 0
        for bit in range(135, 135 - bits, -1):
            mosi = (frame >> bit & 1) << 2
            self.dut.ui_in.value = mosi
            await Timer(4 * CLOCK_PS, unit="ps")
            response = response << 1 | int(self.dut.uo_out.value) & 1
            self.dut.ui_in.value = mosi | 2
            await Timer(4 * CLOCK_PS, unit="ps")
        self.dut.ui_in.value = 0
        await Timer(4 * CLOCK_PS, unit="ps")
        self.dut.ui_in.value = 1
        await Timer((4 + self.rng.choice((0, 0, 1, 2, 7))) * CLOCK_PS, unit="ps")
        if bits < 136:
            return None
        received = response.to_bytes(17, "big")
        assert not any(received[:9]) and received[9:11] == bytes((0x5A, sequence)) and received[12] == op, received
        return Result(received[11]), int.from_bytes(received[13:], "big")


class LiveBench(Differential):
    def __init__(self, dut, seed):
        super().__init__(dut, seed)
        self.spi = FastPins(dut, self.rng)
        self.checks = [(0, 0, 0), (0, 0, 0)]      # polynomial, ones at the start, run length
        self.channels = [LiveChannel(), LiveChannel()]
        self.burst = None
        self.script = {}              # clock: pins, for a directed test
        self.commanded = 0            # clock of the latest host command

    async def set_check(self, ch, polynomial, ones, stuff):
        """Only for a stopped channel."""
        self.checks[ch] = polynomial, ones, stuff
        for index, value in ((1, stuff << 10), (3, polynomial), (7, ones | (ones > 0) << 6)):
            await self.send(Op.LINE, ch, index << 16 | value)
        self.channels[ch].check = BitCheck(self.checks[ch])

    def command_before_edge(self, op, ch, arg, bank):
        c = self.channels[ch]
        if op == Op.LINE:
            return Result.OK, 0
        if op in WRITES or op in READS or op in (Op.TX, Op.RX):
            if op in WRITES and arg >> 8 * (op - Op.TX1 + 1) or (op in READS and arg):
                return Result.BAD_COMMAND, 0
            if not c.released:
                return Result.CHANNEL_RESET, 0
            count = op - (Op.TX1 if op in WRITES else Op.RX1) + 1 if op not in (Op.TX, Op.RX) else 1
            writing = op in WRITES or op == Op.TX
            enough = (c.tx.used + count <= CAPACITY) if writing else len(c.rx.visible) >= count
            if c.flushing(1 if writing else 2) and (enough or op in (Op.TX, Op.RX)):
                return Result.RETRY_FLUSH, 0
            if not enough:
                return Result.WOULD_BLOCK, 0
            self.burst = [writing, c, list(arg.to_bytes(count, "big")) if writing else [None] * count, 0]
            met[f"{'write' if writing else 'read'} {count}"] += 1
            return Result.OK, 0
        if op in (Op.COMMIT, Op.COMMIT_ENABLE) and c.released and c.pending:
            return Result.REJECTED, 0
        return super().command_before_edge(op, ch, arg, bank)

    def apply_command(self, op, ch, arg, bank, result):
        c = self.channels[ch]
        if result == Result.OK and op in (Op.COMMIT, Op.COMMIT_ENABLE):
            c.enabled = c.enabled or op == Op.COMMIT_ENABLE
        elif result == Result.OK and op == Op.CLEAR_TX:
            c.clear_due = True
        elif result == Result.OK and op == Op.CONTROL:
            if arg == 0:
                self.channels[ch] = LiveChannel(self.checks[ch])
            else:
                c.released, c.enabled = True, arg == 3
        elif not (op in WRITES or op in READS or op in (Op.TX, Op.RX, Op.LINE)):
            super().apply_command(op, ch, arg, bank, result)

    def move_byte(self):
        """One byte of a host command each clock, until done or the queue is emptied."""
        writing, c, data, value = self.burst
        if self.flush_now[c][0 if writing else 1]:
            met["flush during " + ("write" if writing else "read")] += 1
            if not writing:
                self.predicted = Result.RETRY_FLUSH, 0
            self.burst = None
            return
        byte = data.pop(0)
        if writing:
            c.tx.visible.append(byte)
        else:
            value = value << 8 | c.rx.visible.pop(0)
            self.burst[3] = value
        if not data:
            if not writing:
                self.predicted = Result.OK, value
            self.burst = None

    async def run(self):
        request_strobe = self.dut.user_project.core.command
        while True:
            await FallingEdge(self.dut.clk)
            self.cycle += 1
            if self.cycle == self.next_pin:
                self.pin = self.rng.randrange(256)
                self.next_pin += self.rng.choice((1, 2, 3, 5, 9, 17, 41))
                self.dut.uio_in.value = self.pin
            if self.cycle in self.script:
                self.pin = self.script.pop(self.cycle)
                self.dut.uio_in.value = self.pin
            await RisingEdge(self.dut.clk)
            command_present = int(request_strobe.value)
            if command_present:
                self.commanded = self.cycle
            self.flush_now = {c: (c.flushing(1), c.flushing(2)) for c in self.channels}
            if command_present:
                assert self.pending is not None and self.predicted is None
                op, ch, arg, _ = self.pending
                self.predicted = self.command_before_edge(*self.pending)
                c = self.channels[ch]
                if op in (Op.COMMIT, Op.COMMIT_ENABLE) and self.predicted[0] == Result.OK:
                    c.pending, c.deadline, c.staged = (c.staged, arg >> 16, arg & 0xFFFF), None, None
            levels = self.history.pop(0)
            self.history.append(self.pin)
            for ch, model in enumerate(self.channels):
                model.clearing, model.clear_due = model.clear_due, False
                model.step(self.cycle, (levels >> (ch * 4)) & 15)
                if model.clearing:
                    super().apply_command(Op.CLEAR_TX, ch, 0, 0, Result.OK)
                model.clearing = False
            if command_present:
                self.apply_command(*self.pending, self.predicted[0])
            if self.burst:
                self.move_byte()
            await ReadOnly()
            for ch, model in enumerate(self.channels):  # TRACE lines help to explain a failure
                model.trace.append((self.cycle, model.pc, model.data, model.drive, bin((levels >> (ch * 4)) & 15),
                                    model.transfer and (model.transfer.mode, model.transfer.remaining, model.transfer.due)))
                actual = tuple((int(port.value) >> (ch * 4)) & 15
                               for port in (self.dut.uio_out, self.dut.uio_oe))
                assert actual == (model.data, model.drive), (
                    f"pins seed={self.seed:#x} clk={self.cycle} ch={ch} pc={model.pc} "
                    f"op={model.program[model.pc - 1:model.pc + 1] if model.image else None}: "
                    f"expected {(model.data, model.drive)}, got {actual}\n{model.image}\n"
                    + "\n".join(map(str, model.trace)))

    async def cut(self, op, ch, arg=0):
        """End the frame early. The command acts if its last bit was sent, and nobody hears."""
        bits = self.rng.choice((1, 40, 63, 64, 65, 72, 100, 135))
        self.pending = (op, ch, arg, 0)
        await self.spi.exchange(*self.pending, bits=bits)
        assert (self.predicted is None) == (bits < 64)
        self.pending = self.predicted = None
        met["cut frame"] += 1


def random_program(rng, tag):
    """A random list of instructions, with enough SAFE and queue work to stay interesting."""
    size = rng.randrange(8, 45)
    timed = rng.random() < 0.5

    def where():
        return f"L{rng.randrange(size)}"

    def pin():
        return rng.randrange(4)
    choices = [
        (4, lambda: "SAFE"), (2, lambda: "POP"), (2, lambda: "POPS"), (2, lambda: "POPT"),
        (1, lambda: "KEEPTX"), (1, lambda: "REWIND"), (2, lambda: "PUSH"), (1, lambda: "TRYPUSH"),
        (2, lambda: "PUSHT"), (1, lambda: "KEEPRX"), (1, lambda: "DROPRX"),
        (3, lambda: f"PIN {rng.randrange(16)} {rng.randrange(16)} {rng.randrange(16)}"),
        (1, lambda: f"ODBIT {pin()} {rng.randrange(32)}"),
        (1, lambda: f"WAITPIN {pin()} {rng.randrange(2)}"),
        (1, lambda: f"QUALIFY {pin()} {rng.randrange(2)} {rng.randrange(1, 4)}"),
        (2, lambda: f"SAMPLESHIFT {pin()}"), (1, lambda: f"SAMPLE {pin()}"),
        (1, lambda: "WAIT"), (2, lambda: "READRX"), (2, lambda: f"MOVI {rng.randrange(4096)}"),
        (1, lambda: f"ORI {rng.randrange(4096)}"), (1, lambda: f"SHL {rng.randrange(32)}"),
        (1, lambda: f"SHR {rng.randrange(32)}"), (1, lambda: f"JBIT {rng.randrange(32)} {rng.randrange(2)} {where()}"),
        (3, lambda: f"JPIN {pin()} {rng.randrange(2)} {where()}"), (1, lambda: f"SETLOOP {rng.randrange(1, 9)}"),
        (1, lambda: "SETLOOPA"), (1, lambda: "SETLOOPW"), (1, lambda: f"LOOP {where()}"), (1, lambda: f"SKEQ {rng.randrange(4)}"),
        (1, lambda: f"SKNE {rng.randrange(4)}"), (2, lambda: "NOP"),
        (1, lambda: f"{rng.choice(('JIF', 'JNOT'))} {rng.choice(('PACKET', 'TXDATA', 'RXEMPTY', 'END'))} {where()}"),
        (4, lambda: "CHECKBIT"), (1, lambda: "READCHECK"), (0.3, lambda: "CHECKNEW"),
        (2, lambda: f"{rng.choice(('JIF', 'JNOT'))} {rng.choice(('STUFFED', 'CHECKED'))} {where()}"),
    ]
    weights = [weight for weight, _ in choices]
    rows = []
    while len(rows) < size:
        if rng.random() < (0.3 if timed else 0.02):
            kind = rng.choice(("XFER", "RXFER", "PXFER"))
            rows.append(f"{kind} {rng.randrange(0, 12, 2 if kind == 'PXFER' else 1)}")
            if rng.random() < 0.7:
                rows += rng.choices(("NOP", f"WAITPINT {pin()} {rng.randrange(2)}"), k=rng.randrange(3))
                rows += ["STOP"] * rng.choice((1, 1, 1, 2))
                rows += rng.choices(("NOP", "READRX", "SAFE", "RXFER 3", "XFER 3", "PXFER 4"), k=rng.randrange(3))
        else:
            rows.append(rng.choices(choices, weights)[0][1]())
    rows = rows[:size] + ["SAFE", "JMP L0"]
    return Image("\n".join(f"L{n}: {row}" for n, row in enumerate(rows)), tag, rng.randrange(1, 8),
                 rng.randrange(1, 8), rng.choice((8, 16, 32)), bool(rng.randrange(2)), 8)


async def host_traffic(bench, rng, ch, steps):
    for _ in range(steps):
        target = ch if rng.random() < 0.7 else 1 - ch
        kind = rng.random()
        if kind < 0.45:
            count = rng.randint(1, 4)
            command = (Op.TX1 + count - 1, target, int.from_bytes(bytes(
                rng.choice((0, 1, 2, 3, rng.randrange(256))) for _ in range(count)), "big"))
        elif kind < 0.8:
            command = (Op.RX1 + rng.randrange(4), target)
        elif kind < 0.86:
            command = (rng.choice((Op.TX, Op.RX, Op.CLEAR_TX)), target)
        else:
            command = (Op.STATUS, target, rng.randrange(3))
        await (bench.cut if rng.random() < 0.08 else bench.send)(*command)


async def scenario(dut, seed):
    await reset_chip(dut)
    rng, bench, tag = random.Random(seed), LiveBench(dut, seed), 1
    monitor = cocotb.start_soon(bench.run())
    for ch in (0, 1):
        await bench.set_check(ch, rng.choice((0x4CD1, 0x8408, 1, rng.randrange(65536))), rng.choice((0, 1, 5, 16)),
                              rng.choice((0, 1, 2, 3, 5, 7)))
        await bench.send(Op.CONTROL, ch, 1)
    for _ in range(9):
        ch = rng.randrange(2)
        if bench.channels[ch].error or bench.channels[ch].fault:
            await bench.send(Op.STATUS, ch, 1)
            await bench.send(Op.CONTROL, ch, 0)
            await bench.send(Op.CONTROL, ch, 1)
        tag += 1
        await bench.upload(random_program(rng, tag), ch)
        flush, limit = rng.randrange(4), rng.choice((1, 7, 300, 2000, 6000))
        await bench.send(rng.choice((Op.COMMIT_ENABLE, Op.COMMIT_ENABLE, Op.COMMIT)), ch, flush << 16 | limit)
        while bench.channels[ch].pending:
            await host_traffic(bench, rng, ch, 1)
        await host_traffic(bench, rng, ch, rng.randrange(4, 16))
        for page in rng.sample(range(3), 2):
            await bench.send(Op.STATUS, ch, page)
        if rng.random() < 0.2:
            await bench.send(Op.CONTROL, ch, 1)
            await host_traffic(bench, rng, ch, 2)
            await bench.send(Op.CONTROL, ch, 3)
    monitor.cancel()


@cocotb.test(timeout_time=2, timeout_unit="sec")
async def live_channels(dut):
    cocotb.start_soon(Clock(dut.clk, CLOCK_PS, unit="ps").start())
    for seed in range(SEED, SEED + ROUNDS):
        dut._log.info(f"seed {seed}")
        await scenario(dut, seed)
    dut._log.info("reached: " + ", ".join(f"{name} {count}" for name, count in sorted(met.items())))


@cocotb.test(timeout_time=2, timeout_unit="sec")
async def swap_during_bursts(dut):
    """Move a swap of channel 1 across commands of 2 and 3 bytes, while channel 0 echoes."""
    cocotb.start_soon(Clock(dut.clk, CLOCK_PS, unit="ps").start())
    await reset_chip(dut)
    bench = LiveBench(dut, SEED)
    bench.next_pin = 0                # no random pins
    monitor = cocotb.start_soon(bench.run())

    def program(tag):
        pushes = "\n".join(f"MOVI {tag * 8 + n & 255}\nPUSH" for n in range(5))
        return Image(f"{pushes}\nWAITPIN 3 1\nSAFE\nhere: JMP here", tag, 3, 3, 8, True)
    for ch, image in enumerate((Image("SAFE\nagain: POP\nPUSH\nXFER 8\nJMP again", 99, 3, 3, 8, True), program(1))):
        await bench.send(Op.CONTROL, ch, 1)
        await bench.upload(image, ch)
        await bench.send(Op.COMMIT_ENABLE, ch, 50)
    began = bench.cycle
    await bench.send(Op.STATUS, 1)
    delay, tag, met["flush during write"], met["flush during read"] = bench.commanded - began, 2, 0, 0
    for op, flush in ((Op.TX2, 3), (Op.RX2, 2), (Op.TX3, 3), (Op.RX3, 2), (Op.TX3, 2)):
        # The queues are emptied six clocks after the pin rises.
        for ahead in range(-1, (op & 3) + 2):
            await bench.upload(program(tag), 1)
            await bench.send(Op.COMMIT, 1, flush << 16 | 60000)
            await bench.send(Op.TX4, 0, 0x01020304 * (tag & 7))
            rise = bench.cycle + delay + ahead - 6
            bench.script = {rise: 0x80, rise + 3: 0}
            await bench.send(op, 1, 0x010203 & (1 << 8 * ((op & 3) + 1)) - 1 if op in WRITES else 0)
            assert not bench.channels[1].pending, "the swap came too late"
            await bench.send(Op.STATUS, 1, 2)
            await bench.send(Op.RX4, 0)
            await bench.send(Op.CLEAR_TX, 1)
            tag += 1
    dut._log.info(f"flushes: {met}")
    assert met["flush during write"] >= 3 and met["flush during read"] >= 3, met
    monitor.cancel()


@cocotb.test(timeout_time=100, timeout_unit="ms")
@cocotb.parametrize(ending=[2, 0])
async def late_bytes_and_ends(dut, ending):
    """A second byte and an end marker, each swept across its slot. ending: cells of end marker."""
    bus = await start(dut, (0,))
    await bus.line(0, 64, ending, owner=0)       # NRZ, 4 clocks a bit
    await bus.load(image_from("""
again:  POP
        SETLOOPA
        POP
        LPUT 0xa5
first:  LOOP first
        SETLOOPA
        LPUT 0xc3
second: LOOP second
        LEND
        LNEXT
        MOVI 0
        JNOT UNDERRUN whole
        MOVI 1
whole:  PUSH
        LPUT 0x3c
        LEND
        LNEXT
        MOVI 0
        JNOT UNDERRUN fine
        MOVI 2
fine:   PUSH
        SAFE
        JMP again
    """), 0)
    packets, seen = [], Counter()
    cocotb.start_soon(listen(dut, 0, packets))
    for one in range(24, 38):
        for two in (*range(1, 8), *range(26, 38)):
            packets.clear()
            await bus.send(Op.TX2, 0, one << 8 | two)
            await Timer(9, unit="us")
            flags = await bus.send(Op.RX2, 0)
            got = tuple(packet.hex() for packet in packets)
            seen[got, flags] += 1
            assert (got, flags) in ((("a5c3", "3c"), 0), (("a5c3", "3c"), 0x100), (("a5", "3c"), 0x100)), (
                f"delays {one}, {two}: packets {got}, underrun flags {flags:#x}")
    dut._log.info(f"outcomes {dict(seen)}")
    assert len(seen) == 3, seen
