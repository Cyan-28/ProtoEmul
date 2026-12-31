"""Loading a bank on the clock of FJMP, and replacing a long program by one with the same tag."""
import cocotb
from cocotb.task import bridge
from cocotb.triggers import FallingEdge, RisingEdge, Timer

from test_usb import boot
from proto_asm import make_images
from spi_client import CommandRejected
from spi_host import Op, Result
from test_long_programs import PROGRAM

JUMPER = """
main:   SAFE
        WAITPIN 3 1
        FJMP far
        JMP main

SECOND
        TRAP
far:    WAITPIN 3 0
        FJMP main
"""


@cocotb.test(timeout_time=100, timeout_unit="ms")
async def upload_meets_fjmp(dut):
    """start() promises that the old program keeps running until the new one takes over."""
    _, client = await boot(dut)
    dut.uio_in.value = 0

    @bridge
    def begin():
        client.control(0)
        client.start(make_images(JUMPER, 58, 0, 1, 1, 10))
    await begin()
    outcome, refused = {}, []
    send = client.command

    def watched(op, *rest):
        try:
            return send(op, *rest)
        except CommandRejected as refusal:
            refused.append((op, refusal.response.result))
            raise
    client.command = watched

    async def nudge(delay):
        """Raise pin 3 `delay` clocks after the last request bit of the third frame, BEGIN."""
        rises = frames = 0
        last = 1
        while True:
            await FallingEdge(dut.clk)
            pins = int(dut.ui_in.value)
            if last & 1 and not pins & 1:
                frames, rises = frames + 1, 0
            if not last & 2 and pins & 2 and not pins & 1:
                rises += 1
                if frames == 3 and rises == 64:
                    break
            last = pins
        for _ in range(delay):
            await FallingEdge(dut.clk)
        dut.uio_in.value = 8
        await Timer(100, unit="us")
        dut.uio_in.value = 0

    for number, delay in enumerate(range(8)):
        bank = number & 1

        @bridge
        def replace():
            try:
                client.start(make_images(JUMPER, 58, 0, bank, 10 + number, 10))
                return "ok"
            except CommandRejected as refusal:
                return str(refusal)
        task = cocotb.start_soon(nudge(delay))
        outcome[delay] = await replace()
        await task
        if outcome[delay] != "ok":
            again = await replace()
            outcome[delay] += f", second try {again}"
    dut._log.info(f"OUTCOME {outcome}")
    assert set(outcome.values()) == {"ok"}, outcome
    assert (Op.WORD, Result.RETRY_LOAD) in refused, "the crossing never met the load"


@cocotb.test(timeout_time=60, timeout_unit="ms")
async def restart_needs_a_new_tag(dut):
    """The other bank still holds the old first half, and equal tags would let FJMP cross into it."""
    _, client = await boot(dut)

    @bridge
    def software():
        def ask(value):
            client.put_byte(0, value)
            return client.get_byte(0)
        client.control(0)
        client.start(make_images(PROGRAM, 58, 0, 1, 5, 10))
        assert ask(0x41) == 0x42
        try:
            client.start(make_images(PROGRAM, 58, 0, 0, 5, 10))
            raise AssertionError("the same tag was accepted")
        except ValueError:
            pass
        assert ask(0x41) == 0x42, "the refused restart must not disturb the program"
        client.start(make_images(PROGRAM, 58, 0, 0, 6, 10)[:1])
        return ask(0x41), client.basic_status(0)
    got, status = await software()
    assert got == 0xEE, (hex(got), status)      # the program's own answer without its second half
