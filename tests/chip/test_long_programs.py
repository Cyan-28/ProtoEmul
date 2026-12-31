"""Programs of two halves: when FJMP crosses, when it does not, and what the host may load."""
import cocotb
from cocotb.task import bridge

from test_usb import boot
from proto_asm import make_images
from spi_client import CommandRejected
from spi_host import Op, Result

# Answers every byte from the host: b + 1 from the second half, 0xee without it.
# "S" keeps the program in its second half until the next byte.
PROGRAM = """
        SAFE
main:   POP
        FJMP far
        MOVI 0xee
        PUSH
        SAFE
        JMP main
back:   SAFE
        JMP main

SECOND
        TRAP                    ; the halves must not be confused: word 0 differs
far:    SKNE 0x53
        POP
        SKNE 0x01
        MOVI 0x02
        SKNE 0x41
        MOVI 0x42
        PUSH
        FJMP back
"""
OTHER = PROGRAM.replace("0x42", "0x62").replace("0xee", "0xdd")


@cocotb.test(timeout_time=60, timeout_unit="ms")
@cocotb.parametrize(channel=[0, 1])
async def halves(dut, channel):
    _, client = await boot(dut)

    @bridge
    def software():
        def ask(value):
            client.put_byte(channel, value)
            return client.get_byte(channel)

        def images(text, tag, bank):
            return make_images(text, 56, channel, bank, tag, 10)

        def refused(result, source):
            try:
                client.upload(source)
            except CommandRejected as refusal:
                assert refusal.request.operation == Op.BEGIN and refusal.response.result == result, refusal
            else:
                raise AssertionError("the upload was accepted")

        client.control(channel)
        first, second = images(PROGRAM, 5, 1)
        client.start([first])
        assert ask(0x41) == 0xEE, "jumped into a half that was never loaded"
        client.upload(images(PROGRAM, 6, 1)[1])
        assert ask(0x41) == 0xEE, "jumped into a half with another tag"
        client.upload(second)
        assert ask(0x41) == 0x42 and ask(0x01) == 0x02
        assert not client.basic_status(channel)["second_half"]

        # While the second half runs, the host is asked to try again, and nothing changes.
        client.put_byte(channel, 0x53)
        status = client.basic_status(channel)
        assert status["second_half"] and status["pc"] == 2, status
        refused(Result.RETRY_LOAD, second)
        try:
            client.command(Op.ABORT, channel, bank=second["bank"])
        except CommandRejected as refusal:
            assert refusal.response.result == Result.RETRY_LOAD
        else:
            raise AssertionError("the running half was thrown away")
        client.put_byte(channel, 0x41)
        assert client.get_byte(channel) == 0x42
        assert ask(0x41) == 0x42, "a refused load must leave the half usable"

        # Replace the program. The old one falls back to its first half as loading starts.
        new_first, new_second = images(OTHER, 7, 0)
        client.command(Op.BEGIN, channel, 7 << 16, bank=0)
        assert ask(0x41) == 0xEE, "jumped into a half that is being replaced"
        client.start([new_first])
        assert ask(0x41) == 0xDD
        client.upload(new_second)
        assert ask(0x41) == 0x62
        status = client.basic_status(channel)
        assert status["active_valid"] and not status["sequencer_fault"] and not status["error"], status

        # A channel reset in the second half starts cleanly in the first.
        client.put_byte(channel, 0x53)
        assert client.basic_status(channel)["second_half"]
        client.control(channel, released=False)
        assert not client.basic_status(channel)["second_half"]
        client.control(channel)
        client.start(images(PROGRAM, 8, 1))
        assert ask(0x41) == 0x42

    await software()
