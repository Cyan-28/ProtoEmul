"""One chip, one 60 MHz clock: a PC keeps reading a full-speed USB device on channel 0 while
channel 1 is a 10BASE-T node, is swapped to a CAN node, and is swapped back.

    USB_SPEED=full USB_CLOCK_HZ=60000000 ETH_CLOCK_HZ=60000000 python tests/chip/run.py out/showcase test_showcase

The chip has nothing made for CAN. The peers are the independent models the single-protocol tests
use: a USB host with a clock 0.25% off and 9 ns of jitter, an Ethernet encoder and decoder, and two CAN
controllers. The board is assumed to route channel 1's pins to an Ethernet or a CAN transceiver.
"""
import binascii
import random
from types import SimpleNamespace

import test_two_engines as two      # first: it sets the import paths
from surprise import Timer, bridge, cocotb, get, load, now, program
from cocotb.triggers import First
import can_frame
import line_config
from spi_client import SpiClient
from test_can import RATES, TXD, RXD1, Bus, Node
from test_ethernet import frame_bytes, record
from usb_firmware import UsbFirmware
from usb_host import UsbHost

chip, ethernet = two.chip, two.ethernet
RATE = 500
FRAMES = [(0x2A5, [0x00, 0xFF, 0x55, 0x01, 0x80, 0xF8, 0x07, 0x3C]), (0x123, [0xCA, 0xFE])]


class Wires(two.Wires):
    """Adds the CAN transceiver's receive pin, and hides CAN levels from the Ethernet recorder."""
    can, can_rx = False, 1

    def __init__(self, dut):
        super().__init__(dut)
        self.level, self.listeners = [1] * 8, []    # what test_can.Bus uses
        everything, wires = self.uio_oe, self

        class Enables:
            value = property(lambda _: 0 if wires.can else everything.value)
            value_change = property(lambda _: everything.value_change)
        self.uio_oe = Enables()

    def show(self):
        self.dut.uio_in.value = 0x1C | self.usb | self.can_rx << RXD1 | (self.eth & 12) << 4

    def drive(self, pin, level):
        if pin == RXD1:
            self.can_rx = level
            self.show()

    async def follow_txd(self):
        while True:
            await First(self.dut.uio_out.value_change, self.dut.uio_oe.value_change)
            await Timer(1, unit="ns")
            driven = int(self.dut.uio_oe.value) >> TXD & 1
            level = int(self.dut.uio_out.value) >> TXD & 1 if driven and self.can else 1
            if level != self.level[TXD]:
                self.level[TXD] = level
                for listener in self.listeners:
                    listener(now(), TXD, level)


class Pins(two.Pins):
    def drive(self, pair):
        if not hasattr(self, "wires"):
            self.wires = Wires(self.dut)
        super().drive(pair)


class Sharing(SpiClient):
    """Looks after USB between any two commands, so that a long upload does not hold it up."""
    between = staticmethod(lambda: None)

    def command(self, *args, **more):
        try:
            return super().command(*args, **more)
        finally:
            self.between()


@cocotb.test(timeout_time=60, timeout_unit="ms")
async def usb_while_ethernet_becomes_can_and_back(dut):
    random.seed(ethernet.SEED)
    assert chip.FULL and chip.CLOCK_HZ == two.CLOCK_HZ == 60_000_000, "see the command above"
    chip.CLOCK_PS, chip.Pins, chip.loopback = ethernet.CLOCK_PS, Pins, two.loopback
    pins, client = await chip.boot(dut)
    wires, bursts, swaps, reads = pins.wires, [], [], []
    cocotb.start_soon(wires.follow_txd())
    cocotb.start_soon(record(SimpleNamespace(uio_out=wires.uio_out, uio_oe=wires.uio_oe), bursts))
    bus = Bus(wires)
    nodes = [Node(bus, 1e6 / RATE * (1 + error), name) for error, name in ((0.001, "A"), (-0.001, "B"))]
    for node in nodes:
        cocotb.start_soon(node.run())
    channel1 = Sharing(client.exchange, depth=48)
    state = SimpleNamespace(run=True, ready=False, jobs=[])

    async def watch_swaps():
        core = dut.user_project.core.core
        while True:
            before = int(core.bank_o.value) >> 1 & 1
            await core.bank_o.value_change
            if int(core.bank_o.value) >> 1 & 1 != before:
                swaps.append(now())
    def ethernet_program(tag):
        channel1.line_setup(line_config.ethernet_10base_t(two.CLOCK_HZ), channel=1)
        channel1.line_word(8, ethernet.ADDRESS[4] << 8 | ethernet.ADDRESS[5], channel=1)
        channel1.line_word(9, 0xFFFF, channel=1)
        chip.load(channel1, 1, ethernet.PROGRAM, tag, ethernet.PERIOD)

    def can_program(tag):
        load(channel1, 1, program("can_tx"), tag, exact=True, width=8, lsb_first=False, **RATES[RATE]["tx"])
        channel1.line_word(10, 0, channel=1)        # the packet engine is not needed

    def can_send(identifier, data):
        bits = can_frame.line_bits(identifier, data)
        message = can_frame.message(bits)
        channel1.put_bytes(1, message)
        reply = get(channel1, 1, 3)
        left = channel1.queues(1)["tx_used"]
        channel1.clear_tx(1)
        return can_frame.outcome(bits, len(message) - 1, left, reply)[0]

    @bridge
    def software():
        client.control(0)
        client.control(1)
        client.line_setup(chip.LINE, channel=0)
        chip.load(client, 0, chip.PROGRAM, 1, chip.USB_PERIOD)
        ethernet_program(1)
        firmware = UsbFirmware(client, 0, {0x0100: chip.DEVICE, 0x0200: chip.CONFIG, 0x0302: chip.TEXT},
                               clock=chip.seconds)
        channel1.between = firmware.poll
        state.ready = True
        while state.run:
            firmware.poll()
            if state.jobs:
                job = state.jobs.pop(0)
                job.result, job.done = job.work(), True
        return [(client.basic_status(ch), client.queues(ch)) for ch in (0, 1)]

    async def do(work, *args):
        job = SimpleNamespace(work=lambda: work(*args), done=False)
        state.jobs.append(job)
        while not job.done:
            await Timer(20, unit="us")
            assert not task.done(), task.result()
        return job.result

    task = cocotb.start_soon(software())
    while not state.ready:
        await Timer(20, unit="us")
        assert not task.done(), task.result()
    cocotb.start_soon(watch_swaps())

    usb = UsbHost(pins, *chip.WORST, full_speed=True)

    async def pc():
        await usb.reset()
        await Timer(300, unit="us")
        while state.run_usb:
            for request, want in (("8006000100001200", chip.DEVICE), ("8006000200001200", chip.CONFIG),
                                  ("800602030904ff00", chip.TEXT)):
                begin = now()
                assert await usb.control_read(bytes.fromhex(request)) == want
                reads.append((begin, now()))
    state.run_usb = True
    pc_task = cocotb.start_soon(pc())

    async def ethernet_exchange(sizes):
        for size, reply_size in sizes:
            message, reply = ethernet.message_of(size), ethernet.message_of(reply_size)
            await ethernet.transmit(wires, ethernet.frame(message))
            assert await do(lambda: channel1.get_bytes(1, channel1.queues(1)["rx_count"])) == message
            await do(channel1.put_bytes, 1, reply)
            count = len(frames())
            for _ in range(200):
                await Timer(20, unit="us")
                if len(frames()) > count:
                    break
            got = frame_bytes(frames()[-1])
            body = b"\xff" * 6 + bytes.fromhex("020000000001") + b"\x88\xb5" + reply.ljust(46, b"\0")
            assert got[8:] == body + binascii.crc32(body).to_bytes(4, "little"), got.hex()

    def frames():
        return [b for b in bursts if len(b) > 1]        # a burst of one level is a link pulse

    await Timer(400, unit="us")
    phases = [("Ethernet", now())]
    await ethernet_exchange([(31, 12), (5, 31)])
    begin = now()
    wires.can = True                                    # the board turns to the CAN transceiver
    await do(can_program, 2)
    phases.append(("CAN", now()))
    loads = [now() - begin]
    for message in FRAMES:
        assert await do(can_send, *message) == "acknowledged"
    begin = now()
    await do(ethernet_program, 3)
    wires.can = False
    loads.append(now() - begin)
    phases.append(("Ethernet again", now()))
    await ethernet_exchange([(17, 9), (31, 31)])
    phases.append(("end", now()))
    state.run_usb = False
    await pc_task
    state.run = False
    for status, queues in await task:
        assert status["active_valid"] and not status["sequencer_fault"] and not status["error"], status
        assert not queues["line_underrun"], queues
    for node in nodes:
        assert node.received == FRAMES and not node.errors, (node.name, node.received, node.errors)
    # USB was being read at the moment of each swap, and never stopped for long.
    assert len(swaps) == 2, swaps
    for swap in swaps:
        assert any(a < swap < b for a, b in reads), f"no USB read in progress at {swap}"
    assert not swaps[0] > phases[1][1] and swaps[1] > phases[1][1], (swaps, phases)
    slowest = max(b - a for a, b in reads)
    assert slowest < 5e6, f"a USB read took {slowest / 1e6:.1f} ms"
    for (name, start), (_, stop) in zip(phases, phases[1:]):
        done = sum(start <= b < stop for _, b in reads)
        assert done, f"no USB read finished during {name}"
        dut._log.info(f"{name}: {(stop - start) / 1e6:.2f} ms, {done} USB reads finished")
    dut._log.info(f"swaps took {[round(t / 1e6, 2) for t in loads]} ms with their uploads; slowest USB read {slowest / 1e6:.2f} ms")
