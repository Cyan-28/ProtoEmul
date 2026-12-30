"""test_review3_random with two more things: swaps that may be cancelled, and programs of two halves
whose second half is loaded, reloaded and thrown away while FJMP, FCALL, CALL and RET run. Compared with the model on every clock."""
import os
import random

import cocotb
from cocotb.clock import Clock

import test_review3_random as base
from test_review3_random import LiveBench, LiveChannel, met
from test_random import CLOCK_PS, reset_chip, packed_image
from spi_host import Op, Result

SEED = int(os.environ.get("PE_HALVES_SEED", "1"), 0)
ROUNDS = int(os.environ.get("PE_HALVES_ROUNDS", "1"))
LOADS = (Op.BEGIN, Op.WORD, Op.FINISH, Op.ABORT)


class Channel(LiveChannel):
    def __init__(self):
        super().__init__()
        self.second = False
        self.spare = None             # (tag, image) while the inactive bank is complete

    def initialize(self):
        super().initialize()
        self.back, self.back_first = 0, True    # where RET goes, and whether the call was in the first half

    def halves(self):
        return self.spare is not None and self.spare[0] == self.tag

    def exchange(self):
        if self.hold == 1:
            old = (self.tag, self.image) if self.image else None
            super().exchange()
            self.spare = old
        else:
            if self.hold == 2:
                self.second = False
            super().exchange()

    def step(self, cycle, pins):
        if self.pending and not self.error and not self.hold and self.deadline == 1 and self.pending[1] & 4:
            running = self.valid and self.enabled and not self.fault
            op = self.program[self.pc][0] if running and self.pc < len(self.program) else "TRAP"
            safe = not self.valid or self.safe or (running and op == "SAFE")
            if self.transfer is not None or not safe:
                met["cancel"] += 1
                met[f"cancel on {op}"] += 1
                self.staged, self.pending, self.deadline, self.timeout = self.pending[0], None, None, True
        program, pc = self.program if self.image else [], self.pc
        jump = program[pc] if pc < len(program) else ("TRAP",)
        crosses = self.second or self.halves()
        moves = jump[0] in ("FJMP", "FCALL", "CALL", "RET")
        if moves:                     # none of them waits, like JMP; 100 or 200 more marks that it ran
            patched = self.program = list(program)
            far = jump[0] != "CALL" and (self.second and self.back_first if jump[0] == "RET" else crosses)
            target = self.back if jump[0] == "RET" else jump[1]
            self.program[pc] = ("JMP", target + (100 if far else 200)) if far or jump[0] in ("CALL", "RET") else ("NOP",)
        super().step(cycle, pins)
        if moves and self.program is patched:      # not if a swap has just brought in another program
            self.program = program
            if self.pc >= 100:
                if jump[0] in ("CALL", "FCALL"):
                    self.back, self.back_first = pc + 1, not self.second
                if self.pc < 200:
                    self.second = not self.second
                    self.program = (self.spare[1] if self.second else self.image).operations()
                self.pc -= 100 if self.pc < 200 else 200
                met[f"{jump[0]} {'crosses' if far else 'stays'}"] += 1
            elif self.pc != pc:
                met[f"{jump[0]} carries on"] += 1

    def status(self, page):
        return super().status(page) | (self.second << 20 if page == 0 else 0)


class Bench(LiveBench):
    def __init__(self, dut, seed):
        super().__init__(dut, seed)
        self.channels = [Channel(), Channel()]

    def command_before_edge(self, op, ch, arg, bank):
        c = self.channels[ch]
        if op in LOADS and c.released and c.second and not c.pending and not c.hold:
            met[f"{Op(op).name} refused"] += 1
            return Result.RETRY_LOAD, 0
        answer = super().command_before_edge(op, ch, arg, bank)
        if op == Op.ABORT and c.released and c.staged is not None and not c.pending and bank != c.bank:
            answer = Result.OK, 0     # a complete image can be thrown away too
        if op == Op.BEGIN and answer[0] == Result.OK and c.halves() and c.valid and c.enabled and not c.fault \
                and c.pc < len(c.program) and c.program[c.pc][0] == "FJMP":
            met["BEGIN on the clock of FJMP"] += 1
        return answer

    def apply_command(self, op, ch, arg, bank, result):
        c = self.channels[ch]
        if op == Op.CONTROL and result == Result.OK and arg == 0:
            self.channels[ch] = Channel()
            return
        if result == Result.RETRY_LOAD:
            return
        super().apply_command(op, ch, arg, bank, result)
        if result == Result.OK:
            if op in (Op.COMMIT, Op.COMMIT_ENABLE):
                c.timeout = False
            elif op in (Op.BEGIN, Op.ABORT):
                c.spare = None
                c.staged = None
            elif op == Op.FINISH:
                c.spare = (c.staged.tag, c.staged)

    async def patient(self, op, ch, arg=0, bank=0):
        """Repeat a load command until the second half has gone; False if it never does."""
        for _ in range(12):
            if (await self.send(op, ch, arg, bank))[0] != Result.RETRY_LOAD:
                return True
            if self.channels[ch].fault or self.channels[ch].error:
                return False
        return False

    async def upload(self, image, ch, stop=None):
        packed, bank = packed_image(image, ch, 1 - self.channels[ch].bank), 1 - self.channels[ch].bank
        self.next_image = image
        for op, arg in [(Op.BEGIN, image.tag << 16 | packed["expected_crc"]),
                        *((Op.WORD, i << 16 | w) for i, w in enumerate(packed["words"])), (Op.FINISH, 0)][:stop]:
            if not await self.patient(op, ch, arg, bank):
                return False
        return True


def two_halves(rng, tag):
    """Random halves with several jumps, calls and returns each. The second half's own settings must not matter."""
    images = []
    for half in range(2):
        image = base.random_program(rng, tag)
        rows = image.source.split("\n")
        for _ in range(rng.randrange(2, 7)):
            at = rng.randrange(len(rows) - 1)
            kind = rng.choice(("FJMP", "FJMP", "CALL", "RET") if half else ("FJMP", "FCALL", "FCALL", "CALL", "RET"))
            rows[at] = f"L{at}: {kind}" + (f" {rng.randrange(8)}" if kind != "RET" else "")
        images.append(type(image)("\n".join(rows), tag, image.period, image.first_delay, image.width, image.lsb_first, 8))
    return images


async def scenario(dut, seed):
    await reset_chip(dut)
    rng, bench, tag = random.Random(seed), Bench(dut, seed), 1
    monitor = cocotb.start_soon(bench.run())
    for ch in (0, 1):
        await bench.send(Op.CONTROL, ch, 1)
    for _ in range(int(os.environ.get("PE_HALVES_SWAPS", "3"))):
        ch = rng.randrange(2)
        c = bench.channels[ch]
        tag += 1
        first, second = two_halves(rng, tag)
        if c.error or c.fault or not await bench.upload(first, ch):
            await bench.send(Op.CONTROL, ch, 0)
            await bench.send(Op.CONTROL, ch, 1)
            assert await bench.upload(first, ch)
        while True:
            keep, flush = rng.random() < 0.8, rng.randrange(4)
            limit = rng.randrange(1, 60) if keep else rng.choice((300, 6000))
            if not bench.channels[ch].valid:
                keep = False
            await bench.send(Op.COMMIT_ENABLE, ch, keep << 18 | flush << 16 | limit)
            while bench.channels[ch].pending:
                await base.host_traffic(bench, rng, ch, 1)
            await bench.send(Op.STATUS, ch, 1)
            if bench.channels[ch].error or bench.channels[ch].tag == tag:
                break
        for _ in range(3):
            if bench.channels[ch].error or bench.channels[ch].fault or not await bench.upload(second, ch):
                break
            await base.host_traffic(bench, rng, ch, rng.randrange(6, 14))
            await bench.send(Op.STATUS, ch, rng.randrange(2))
            await base.host_traffic(bench, rng, ch, 2)
            kind = rng.random()
            if kind < 0.4:              # start loading, and give up part of the way
                await bench.upload(second, ch, rng.randrange(1, 6))
                await bench.patient(Op.ABORT, ch, 0, 1 - bench.channels[ch].bank)
            elif kind < 0.6:
                await bench.patient(Op.ABORT, ch, 0, 1 - bench.channels[ch].bank)
    monitor.cancel()


@cocotb.test(timeout_time=2, timeout_unit="sec")
async def live_halves(dut):
    cocotb.start_soon(Clock(dut.clk, CLOCK_PS, unit="ps").start())
    for seed in range(SEED, SEED + ROUNDS):
        dut._log.info(f"seed {seed}")
        await scenario(dut, seed)
    dut._log.info("reached: " + ", ".join(f"{name} {count}" for name, count in sorted(met.items())))
