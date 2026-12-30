"""Seeded differential checks on the two-channel chip's SPI and protocol pins."""
import os
from pathlib import Path
import random
import sys

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import FallingEdge, ReadOnly, RisingEdge, Timer

from binascii import crc_hqx

from random_model import CAPACITY, DEPTH, Channel, Image

ROOT = Path(__file__).resolve().parents[2]
sys.path[:0] = [str(ROOT / "tools/assembler"), str(ROOT / "tools/host")]
from proto_asm import make_image  # noqa: E402
from spi_host import Op, Result  # noqa: E402

CLOCK_PS = 50_000
DEFAULT_SEED = 0x51A7
ILLEGAL = (0x0880, 0x0411, 0x2001, 0x3003, 0x7043, 0x8001, 0x9040, 0xB120, 0xB400,
           0xC003, 0xE040, 0xF100, 0xF280, 0xFA40, 0xFE01)


class SpiPins:
    """Drive full 17-byte mode-0 frames, including deliberately invalid frames."""
    def __init__(self, dut):
        self.dut = dut
        self.sequence = 0

    async def exchange(self, op, channel, arg=0, bank=0):
        sequence = self.sequence
        self.sequence = (sequence + 1) & 255
        frame = bytes((0xA5, sequence, op, channel | (bank << 1))) + arg.to_bytes(4, "big") + bytes(9)
        await FallingEdge(self.dut.clk)
        self.dut.ui_in.value = 0
        await Timer(8 * CLOCK_PS, unit="ps")
        half = 4 * CLOCK_PS
        response = 0
        for byte in frame:
            for bit in range(7, -1, -1):
                mosi = ((byte >> bit) & 1) << 2
                self.dut.ui_in.value = mosi
                await Timer(half, unit="ps")
                response = (response << 1) | (int(self.dut.uo_out.value) & 1)
                self.dut.ui_in.value = mosi | 2
                await Timer(half, unit="ps")
        self.dut.ui_in.value = 0
        await Timer(8 * CLOCK_PS, unit="ps")
        self.dut.ui_in.value = 1
        await Timer(8 * CLOCK_PS, unit="ps")
        received = response.to_bytes(17, "big")[9:]
        assert (received[0], received[1], received[3]) == (0x5A, sequence, op), received.hex()
        return received[2], int.from_bytes(received[4:], "big")


async def reset_chip(dut):
    dut.ena.value, dut.rst_n.value, dut.uio_in.value, dut.ui_in.value = 1, 0, 0, 1
    await Timer(10 * CLOCK_PS, unit="ps")
    dut.rst_n.value = 1
    await Timer(10 * CLOCK_PS, unit="ps")


def packed_image(image, channel, bank):
    source = image.source.replace("ILLEGAL", "NOP")
    assert image.illegal_word is not None or source == image.source
    _, packed, _ = make_image(source, DEPTH, channel, bank, image.tag, image.period,
                              image.count, image.width, image.lsb_first, image.first_delay)
    if image.illegal_word is not None:
        (index,) = (i for i, (op, *_) in enumerate(image.operations()) if op == "ILLEGAL")
        packed["words"][index] = image.illegal_word
        blob = b"".join(word.to_bytes(2, "big") for word in
                        (0xA100 | (channel << 1) | bank, len(packed["words"]),
                         image.tag, *packed["words"]))
        packed["expected_crc"] = crc_hqx(blob, 0xFFFF)
    return packed


async def upload(send, image, channel, bank, bad_crc=False):
    packed = packed_image(image, channel, bank)
    await send(Op.BEGIN, channel, image.tag << 16 | (packed["expected_crc"] ^ bad_crc), bank)
    for index, word in enumerate(packed["words"]):
        await send(Op.WORD, channel, index << 16 | word, bank)
    await send(Op.FINISH, channel, 0, bank)


class Differential:
    """Use the SPI request strobe only as a timestamp for concurrent host effects."""
    def __init__(self, dut, seed):
        self.dut, self.seed = dut, seed
        self.spi = SpiPins(dut)
        self.channels = [Channel(), Channel()]
        self.cycle = self.pin = 0
        self.history = [0, 0]
        self.pending = self.predicted = self.next_image = None
        self.rng = random.Random(seed ^ 0xA351)
        self.next_pin = 1

    def command_before_edge(self, op, ch, arg, bank):
        c = self.channels[ch]
        if op == Op.STATUS:
            return (Result.BAD_COMMAND, 0) if arg > 2 else (Result.OK, c.status(arg))
        if op == Op.CONTROL:
            return (Result.OK if arg in (0, 1, 3) else Result.BAD_COMMAND), 0
        if op not in Op._value2member_map_ or (op == Op.WORD and arg >> 16 >= DEPTH + 4):
            return Result.BAD_COMMAND, 0
        if not c.released:
            return Result.CHANNEL_RESET, 0
        if op == Op.TX:
            return (Result.OK if c.tx.used < CAPACITY else Result.WOULD_BLOCK), 0
        if op == Op.RX:
            return (Result.OK, c.rx.visible[0]) if c.rx.visible else (Result.WOULD_BLOCK, 0)
        if op == Op.BEGIN:
            return (Result.OK if bank != c.bank else Result.REJECTED), 0
        if op in (Op.WORD, Op.FINISH, Op.ABORT):
            allowed = c.loading is not None and bank == c.loading[0]
            if allowed and op == Op.WORD:
                allowed = arg >> 16 == len(c.loading[2])
            if allowed and op == Op.FINISH:
                _, metadata, words = c.loading
                tag, crc = metadata >> 16, metadata & 0xFFFF
                payload = b"".join(w.to_bytes(2, "big") for w in (0xA100 | (ch << 1) | bank, len(words), tag, *words))
                allowed = len(words) == DEPTH + 4 and crc_hqx(payload, 0xFFFF) == crc
            return (Result.OK if allowed else Result.REJECTED), 0
        if op in (Op.COMMIT, Op.COMMIT_ENABLE):
            if not arg & 0xFFFF or arg >> 19:
                return Result.BAD_COMMAND, 0
            return (Result.OK if c.staged is not None and not c.error else Result.REJECTED), 0
        assert op == Op.CLEAR_TX, op
        return Result.OK, 0

    def apply_command(self, op, ch, arg, bank, result):
        c = self.channels[ch]
        if result != Result.OK:
            if op == Op.FINISH and c.loading is not None and bank == c.loading[0]:
                c.loading = None
            return
        if op == Op.CONTROL:
            if arg == 0:
                self.channels[ch] = Channel()
            else:
                c.released, c.enabled = True, arg == 3
        elif op == Op.TX:
            c.tx.visible.append(arg)
        elif op == Op.RX:
            c.rx.visible.pop(0)
        elif op == Op.CLEAR_TX:
            c.tx.visible.clear()
            c.tx.tentative.clear()
        elif op == Op.BEGIN:
            c.staged, c.loading = None, (bank, arg, [])
        elif op == Op.WORD:
            c.loading[2].append(arg & 0xFFFF)
        elif op == Op.ABORT:
            c.loading = None
        elif op == Op.FINISH:
            c.loading, c.staged = None, self.next_image
        elif op in (Op.COMMIT, Op.COMMIT_ENABLE):
            # Random-model swaps stage with execution disabled. Their held phases
            # are checked at the pins. No command overlaps the settle interval.
            assert op == Op.COMMIT and not c.enabled
            c.timeout = False
            if c.image is None or c.safe:
                c.activate(c.staged, 1 - c.bank, arg >> 16 & 3)
            elif arg >> 18:
                c.timeout = True         # cancelled: the image stays ready and nothing else changes
            else:
                c.error = c.timeout = True

    async def run(self):
        request_strobe = self.dut.user_project.core.command
        while True:
            await FallingEdge(self.dut.clk)
            self.cycle += 1
            if self.cycle == self.next_pin:
                self.pin = self.rng.randrange(256)
                self.next_pin += self.rng.choice((1, 2, 3, 5, 9, 17, 41))
                self.dut.uio_in.value = self.pin
            await RisingEdge(self.dut.clk)
            command_present = int(request_strobe.value)
            if command_present:
                assert self.pending is not None and self.predicted is None
                self.predicted = self.command_before_edge(*self.pending)
            levels = self.history.pop(0)
            self.history.append(self.pin)
            for ch, model in enumerate(self.channels):
                model.step(self.cycle, (levels >> (ch * 4)) & 15)
            if command_present:
                self.apply_command(*self.pending, self.predicted[0])
            await ReadOnly()
            for ch, model in enumerate(self.channels):
                actual = tuple((int(port.value) >> (ch * 4)) & 15
                               for port in (self.dut.uio_out, self.dut.uio_oe))
                assert actual == (model.data, model.drive), (
                    f"pins seed={self.seed:#x} clk={self.cycle} ch={ch} pc={model.pc}: "
                    f"expected {(model.data, model.drive)}, got {actual}")

    async def send(self, op, ch, arg=0, bank=0):
        self.pending = (op, ch, arg, bank)
        seen = await self.spi.exchange(*self.pending)
        assert seen == self.predicted, (
            f"SPI seed={self.seed:#x} command={self.pending}: expected {self.predicted}, got {seen}")
        self.pending = self.predicted = None
        return seen

    async def upload(self, image, ch, bad_crc=False):
        self.next_image = image
        await upload(self.send, image, ch, 1 - self.channels[ch].bank, bad_crc)
        self.next_image = None


def random_program(rng, tag, paired, raw):
    pin, level, count = rng.randrange(4), rng.randrange(2), rng.randrange(2, 5)
    color = rng.randrange(16)
    # Reachable blocks and chosen operands provide coverage even with one seed.
    # Queue data and the synchronized external pins decide execution within them.
    return Image(f"""
        PIN 15 {color} 12
again:  SAFE
        POPT
        REWIND
        POP
        SKEQ 255
        JMP work
        JMP invalid
work:   JBIT 0 1 odd
        ORI 128
odd:    SHL 1
        SAMPLESHIFT {pin}
        PUSHT
        DROPRX
        SETLOOP {count}
loop:   ODBIT 3 {rng.randrange(4)}
        SWAP
        CALL halve
        SWAP
        CALL halve
        JNOT TXDATA empty
        CALL nothing
empty:  LOOP loop
        WAITPIN {pin} {level}
        QUALIFY {pin} {level} 1
        SAMPLE {pin}
        SHL 7
        ORI {rng.randrange(1, 128)}
        {"PXFER 0" if paired else "XFER 0"}
        {"READRX" if paired else "WAIT"}
        PUSHT
        KEEPRX
        {"NOP" if paired else "RXFER 8"}
        {"NOP" if paired else "READRX"}
        TRYPUSH
        JMP again
invalid: ILLEGAL
halve:  SHR 1
        COPY
        ADDI {rng.choice((-1024, -1, 1, 1023))}
        RET
nothing: XORI {rng.randrange(2048)}
        RET
    """, tag, rng.randrange(2, 6), rng.randrange(2, 7), 8, bool(rng.randrange(2)), 8, raw)


async def differential_scenario(dut, seed):
    await reset_chip(dut)
    rng = random.Random(seed)
    bench = Differential(dut, seed)
    monitor = cocotb.start_soon(bench.run())
    order = rng.sample([0, 1], 2)
    for index, ch in enumerate(order):
        await bench.send(Op.CONTROL, ch, 1)
        await bench.send(Op.COMMIT_ENABLE, ch, 20)  # absent staging image
        await bench.send(Op.RX, ch)
        await bench.send(Op.STATUS, ch, 9)
        image = random_program(rng, 11 + ch, bool(index), rng.choice(ILLEGAL))
        await bench.upload(image, ch)
        await bench.send(Op.COMMIT, ch, 24)
        await bench.send(Op.STATUS, ch, 1)
        await bench.send(Op.CONTROL, ch, 3)

    for i in range(10):
        for ch in rng.sample(order, 2):
            await bench.send(Op.TX, ch, rng.randrange(255))
            if i in (1, 6, 9):
                await bench.send(Op.STATUS, ch, rng.randrange(3))
    for _ in range(10):
        ch = rng.choice(order)
        await bench.send(rng.choice((Op.RX, Op.RX, Op.STATUS)), ch)
    for ch in order:
        await bench.send(Op.TX, ch, 255)
        await bench.send(Op.STATUS, ch)
        assert bench.channels[ch].fault, f"illegal word was not reached seed={seed:#x} ch={ch}"
        for _ in range(3):
            await bench.send(Op.RX, ch)
        await bench.send(Op.STATUS, ch, 2)

    # Failed upload and watchdog recovery, with the peer's fault/queues intact.
    ch = order[0]
    await bench.send(Op.CONTROL, ch, 1)
    replacement = Image("SAFE\nagain: POP\nPUSH\nJMP again", 19, 3, 3, 8, True)
    await bench.upload(replacement, ch)
    for _ in range(2):      # given up twice, then insisted on
        await bench.send(Op.COMMIT, ch, rng.randrange(1, 30) | (rng.randrange(4) << 16) | 1 << 18)
        await bench.send(Op.STATUS, ch, 1)
        await bench.send(Op.STATUS, ch)
    await bench.send(Op.COMMIT, ch, 29 | (rng.randrange(4) << 16))
    await bench.send(Op.STATUS, ch, 1)
    await bench.send(Op.CONTROL, ch, 0)
    await bench.send(Op.STATUS, ch, 1)
    await bench.send(Op.STATUS, order[1], 1)
    await bench.send(Op.TX, ch, 7)
    await bench.send(Op.CONTROL, ch, 1)
    await bench.send(Op.BEGIN, ch, 1, 1)
    await bench.send(Op.WORD, ch, ((DEPTH + 4) << 16), 1)
    await bench.send(Op.FINISH, ch, 0, 1)
    await bench.send(Op.STATUS, ch)
    monitor.cancel()


@cocotb.test(timeout_time=400, timeout_unit="ms")
async def whole_chip_random(dut):
    """Default one seed. PE_RANDOM_SEED and PE_RANDOM_ROUNDS extend the run."""
    cocotb.start_soon(Clock(dut.clk, CLOCK_PS, unit="ps").start())
    seed = int(os.environ.get("PE_RANDOM_SEED", str(DEFAULT_SEED)), 0)
    rounds = int(os.environ.get("PE_RANDOM_ROUNDS", "1"))
    assert rounds > 0
    for offset in range(rounds):
        current = seed + offset
        dut._log.info("random differential seed=%#x", current)
        await differential_scenario(dut, current)


class Host:
    """Checked host commands for wire-only scenarios."""
    def __init__(self, dut):
        self.spi = SpiPins(dut)

    async def send(self, op, ch, arg=0, bank=0, result=Result.OK):
        seen, payload = await self.spi.exchange(op, ch, arg, bank)
        assert seen == result, (op, ch, arg, bank, seen, result)
        if result != Result.OK:
            assert payload == 0, payload
        return payload

    async def load(self, image, ch, bank=1, *, activate=True):
        await upload(self.send, image, ch, bank)
        if activate:
            await self.send(Op.COMMIT_ENABLE, ch, 200)
            status = await self.send(Op.STATUS, ch, 1)
            assert status & 0xFFFF == image.tag and (status >> 19) & 3 == bank | 2, hex(status)

    async def line(self, *words, owner):
        await self.send(Op.LINE, owner, 10 << 16)
        for index, word in enumerate(words):
            await self.send(Op.LINE, owner, index << 16 | word)
        await self.send(Op.LINE, owner, (10 << 16) | 1)


def image_from(source, tag=1, period=4):
    return Image(source, tag, period, period, 8, True)


def lsb_bits(data):
    return [(byte >> bit) & 1 for byte in data for bit in range(8)]


def stuffed(bits, limit):
    out, ones = [], 0
    for bit in bits:
        out.append(bit)
        ones = ones + 1 if bit else 0
        if ones == limit:
            out.append(0)
            ones = 0
    return out


def line_symbols(bits, code):
    level, out = 0, []
    for bit in bits:
        if code == 1:
            level ^= 1 - bit
            out.append(1 if level else 2)
        elif code == 2:
            out.extend((2, 1) if bit else (1, 2))
        else:
            out.append(1 if bit else 2)
    return out


def crc8(data):
    residue = 0xFF
    for bit in lsb_bits(data):
        residue = (residue >> 1) ^ (0x8C if (residue ^ bit) & 1 else 0)
    return residue ^ 0xFF


async def check_packet(dut, owner, symbols, ticks):
    """Anchor on first drive and check every output cell plus the release edge."""
    mask, shift = 3, 4 * owner
    for _ in range(100):
        await RisingEdge(dut.clk)
        await ReadOnly()
        if (int(dut.uio_oe.value) >> shift) & mask:
            break
    else:
        raise AssertionError("packet did not start in 100 clocks")
    expected = [(sym, 3) for sym in symbols for _ in range(ticks)] + [(0, 0)]
    for i, wanted in enumerate(expected):
        actual = tuple((int(port.value) >> shift) & mask for port in (dut.uio_out, dut.uio_oe))
        assert actual == wanted, f"packet pin sample {i}: expected {wanted}, got {actual}"
        if i != len(expected) - 1:
            await RisingEdge(dut.clk)
            await ReadOnly()


@cocotb.test(timeout_time=40, timeout_unit="ms")
async def random_packet_wire(dut):
    """Independent packet bitstream oracle for LPUT/LPUTA/LENDCRC/SAFE."""
    seed = int(os.environ.get("PE_RANDOM_SEED", str(DEFAULT_SEED)), 0)
    rng = random.Random(seed ^ 0x5441)
    owner, ticks, code = rng.randrange(2), rng.choice((4, 8, 16)), rng.randrange(3)
    limit = rng.randrange(3, 7)
    data = bytes([0xFF, rng.randrange(256), rng.randrange(256)])
    expected = line_symbols(stuffed(lsb_bits(data + bytes([crc8(data[1:])])), limit), code)
    expected += [0, 0, 2]
    dut._log.info("packet seed=%#x owner=%d ticks=%d code=%d data=%s",
                  seed, owner, ticks, code, data.hex())
    cocotb.start_soon(Clock(dut.clk, CLOCK_PS, unit="ps").start())
    await reset_chip(dut)
    bus = Host(dut)
    await bus.send(Op.CONTROL, owner, 1)
    await bus.line(0, (256 // ticks) | (code << 8) | (limit << 10),
                   0x112, 0x8C, 0, 0, 0, 0xC8, owner=owner)
    await bus.load(image_from(f"""
        LNEXT
        WAITPIN 3 1
        LPUT {data[0]}
        MOVI {data[1]}
        LPUTA
        LPUT {data[2]}
        LENDCRC
        SAFE
        PIN 4 4 4
done:   JMP done
    """), owner)
    await FallingEdge(dut.clk)
    dut.uio_in.value = 0x8 << (owner * 4)
    await check_packet(dut, owner, expected, ticks)
    for _ in range(5):
        await RisingEdge(dut.clk)
    await ReadOnly()
    assert (int(dut.uio_oe.value) >> (owner * 4)) & 4, "SAFE never retired after release"
    status = await bus.send(Op.STATUS, owner, 2)
    assert status & 0xC0000 == 0, f"line still busy or reported underrun: {status:#x}"
