"""DMX512-A sender against a receiver written from ANSI E1.11's timing table. The worked example of docs/new-protocol.md."""
import os

os.environ.setdefault("USB_CLOCK_HZ", "60000000")
from surprise import Timer, boot, bridge, chip, cocotb, fails, healthy, load, mutate, program, put, resume  # noqa: E402

WIRE = 0                                        # channel 0, pin 0
SETTINGS = dict(period=round(chip.CLOCK_HZ / 250_000), exact=True)
BREAK, MARK = 92_000, 12_000                    # shortest a sender may make, ns
BIT = 4_000
FRAME = [0x00, 0xFF, 0x00, 0x55, 0xAA, 0x01, 0x80, 0x7E]


class Receiver:
    """Rebuilds frames from the edges alone, so it shares no timing with the program."""

    def __init__(self, pads):
        self.pads, self.frames, self.bad, self.breaks, self.marks = pads, [], [], [], []
        self.low = self.high = 0
        self.free = 0                           # when the last slot's second stop bit ends
        self.after_break = False
        pads.listeners.append(self.edge)

    def edge(self, time, pin, level):
        if pin != WIRE:
            return
        if level:
            if time - self.low > 9.5 * BIT:     # longer than a start bit and eight zeros
                self.breaks.append(time - self.low)
                if time - self.low < BREAK:
                    self.bad.append(f"break {time - self.low:.0f} ns")
                self.frames.append([])
                self.after_break = True
            self.high = time
            return
        self.low = time
        if self.after_break:
            self.marks.append(time - self.high)
            if time - self.high < MARK:
                self.bad.append(f"mark {time - self.high:.0f} ns")
            self.after_break = False
        if time >= self.free - BIT / 50:        # 2% tolerance: a new slot, or a break
            self.free = time + 11 * BIT
            cocotb.start_soon(self.slot(time))
        elif time > self.free - 2 * BIT:
            self.bad.append("stop bits cut short")

    async def slot(self, start):
        await Timer(round(BIT / 2), unit="ns")
        bits = []
        for _ in range(11):
            bits.append(self.pads.level[WIRE])
            await Timer(BIT, unit="ns")
        if bits[9]:
            if bits[0] or not bits[10]:
                self.bad.append(f"framing {bits}")
            self.frames[-1].append(sum(bit << n for n, bit in enumerate(bits[1:9])))
        elif any(bits):
            self.bad.append(f"framing {bits}")

    def check(self, expected):
        assert not self.bad, self.bad[0]
        assert self.frames == expected, f"wrong slots: {self.frames}"


def settle(dut, us):
    @cocotb.task.resume
    async def wait():
        await Timer(us, unit="us")
    wait()


async def run(dut, text, frames):
    pads, client = await boot(dut)
    receiver = Receiver(pads)

    @bridge
    def host():
        load(client, 0, text, 1, first=True, **SETTINGS)
        for frame in frames:
            put(client, 0, frame)
            settle(dut, 150 + 44 * min(len(frame), 34) + 300)
        healthy(client, 0)
    await host()
    return receiver


@cocotb.test()
async def sends_frames(dut):
    """Two frames, one longer than the 32-byte queue."""
    frames = [FRAME, [0, *range(1, 41)]]
    receiver = await run(dut, program("dmx512_tx"), frames)
    receiver.check(frames)
    dut._log.info(f"break {min(receiver.breaks):.0f} ns, mark after break {min(receiver.marks):.0f} ns")


@cocotb.test()
@cocotb.parametrize(fault=["break", "mark", "stop"])
async def mistakes_are_noticed(dut, fault):
    old, new, reason = {"break": ("RXFER 30", "RXFER 20", "break 8"),
                        "mark": ("RXFER 4\n", "RXFER 1\n", "mark 8"),
                        "stop": ("XFER 11", "XFER 10", "stop bits")}[fault]
    receiver = await run(dut, mutate(program("dmx512_tx"), old, new), [FRAME])
    fails(receiver.check, reason, [FRAME])
