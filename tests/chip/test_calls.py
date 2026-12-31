"""CALL, FCALL and RET, and programs that fill every word of a bank, on the whole chip through its pins."""
import cocotb
from cocotb.task import bridge

from test_usb import boot
from proto_asm import assemble_halves, make_images

DEPTH = 56

# Each byte from the host chooses what happens; the answer shows the way that was taken.
# The routine "add" is in the second half and serves both halves.
SHARED = """
        SAFE
main:   POP
        SKNE 1
        JMP near
        SKNE 2
        JMP far
        SKNE 3
        JMP over
        SKNE 4
        JMP twice
        MOVI 0x0f
        JMP out
near:   MOVI 0x10
        CALL local
        JMP out                 ; 0x11
far:    MOVI 0x20
        FCALL add
        JMP out                 ; 0x22, or 0x20 without the second half
over:   FJMP work               ; 0x32
        MOVI 0x30
        JMP out
twice:  MOVI 0x40
        CALL local
        FCALL add
        CALL local
out:    PUSH                    ; 0x43
        SAFE
        JMP main
local:  ORI 1
        RET

SECOND
        TRAP                    ; the halves must not be confused: word 0 differs
work:   MOVI 0x30
        CALL add
        FJMP out
add:    ORI 2
        RET
"""


def filled(text, last):
    """The first half padded so that `last` is its 64th word."""
    used = len([w for w in text.splitlines() if w.split(";")[0].strip()])
    return text + "        TRAP\n" * (DEPTH - 1 - used) + last + "\n"


async def on_chip(dut, work):
    _, client = await boot(dut)
    await bridge(work)(client)


@cocotb.test(timeout_time=60, timeout_unit="ms")
@cocotb.parametrize(channel=[0, 1])
async def calls_and_returns(dut, channel):
    def software(client):
        def ask(value):
            client.put_byte(channel, value)
            return client.get_byte(channel)

        client.control(channel)
        first, second = make_images(SHARED, DEPTH, channel, 1, 5, 10)
        client.start([first])
        assert [ask(n) for n in (1, 2, 3, 4)] == [0x11, 0x20, 0x30, 0x41], "FCALL without a second half must carry on"
        client.upload(second)
        for _ in range(2):
            assert [ask(n) for n in (1, 2, 3, 4, 9)] == [0x11, 0x22, 0x32, 0x43, 0x0F]
        # Loading a replacement closes the way across, and the old program carries on without it.
        new = make_images(SHARED.replace("ORI 2", "ORI 4"), DEPTH, channel, 0, 6, 10)
        client.upload(new[0])
        assert [ask(n) for n in (1, 2, 4)] == [0x11, 0x20, 0x41]
        client.start([new[0]])
        client.upload(new[1])
        assert [ask(n) for n in (1, 2, 3, 4)] == [0x11, 0x24, 0x34, 0x45]
        status = client.basic_status(channel)
        assert status["active_valid"] and not status["sequencer_fault"] and not status["second_half"], status

    await on_chip(dut, software)


@cocotb.test(timeout_time=60, timeout_unit="ms")
async def every_word_is_used(dut):
    def software(client):
        for bank, last, faults in ((1, "        JMP main", False), (0, "        CALL main", False), (1, "        PUSH", True)):
            text = filled("        SAFE\nmain:   POP\n        PUSH\n        JMP last\n", "last:" + last.strip())
            assert assemble_halves(text, DEPTH)[0][1] == DEPTH
            client.control(0, released=False)
            client.control(0)
            active = client.basic_status(0)["bank"]
            client.start(make_images(text, DEPTH, 0, 1 - active, 10 + bank, 10))
            for value in (7, 8) if not faults else (7,):
                client.put_byte(0, value)
                assert client.get_byte(0) == value
            if faults:                                  # the 64th word ran, and then the program ran off its end
                assert client.get_byte(0) == 7
            assert client.basic_status(0)["sequencer_fault"] == faults, last

    await on_chip(dut, software)


@cocotb.test(timeout_time=60, timeout_unit="ms")
async def odd_returns(dut):
    """RET with no call starts again, and a call from the last word faults when it returns."""
    def software(client):
        client.control(0)
        client.start(make_images("        SAFE\n        POP\n        PUSH\n        RET\n", DEPTH, 0, 1, 1, 10))
        for value in (3, 4):
            client.put_byte(0, value)
            assert client.get_byte(0) == value
        text = filled("        SAFE\n        POP\n        JMP last\nsub:    PUSH\n        RET\n", "last:   CALL sub")
        client.start(make_images(text, DEPTH, 0, 0, 2, 10))
        client.put_byte(0, 9)
        assert client.get_byte(0) == 9
        assert client.basic_status(0)["sequencer_fault"]

    await on_chip(dut, software)
