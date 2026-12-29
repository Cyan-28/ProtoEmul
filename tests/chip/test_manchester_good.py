"""GOOD after a Manchester packet must stay true until LNEXT, however late the program looks.

docs/packet-instructions.md: GOOD is true when "that packet" (the one whose end the last LGET found) passed its checks.
"""
import cocotb
from cocotb.task import bridge
from cocotb.triggers import Timer

import test_ethernet_duplex as eth

LATE_TEST = """
main:   POP                     ; how many clocks to wait after the end
        SETLOOPA
        WAITPIN 2 1
        NOP                     ; see frames_after_wait
        LNEXT
rest:   LGET
        JNOT END rest
wait:   LOOP wait
        JIF GOOD yes
        MOVI 0
        JMP out
yes:    MOVI 1
out:    PUSH
        WAITPIN 2 0
        JMP main
"""
# Every byte is read in time (48 clocks a byte at 60 MHz, 32 at 40), but some work follows each one.
SLOW_BODY = """
main:   POP
        WAITPIN 2 1
        NOP                     ; see frames_after_wait
        LNEXT
rest:   LGET
        JIF END ends
        SETLOOP WORK
work:   LOOP work
        JMP rest
ends:   JIF GOOD yes
        MOVI 0
        JMP out
yes:    MOVI 1
out:    PUSH
        WAITPIN 2 0
        JMP main
"""


async def ask(dut, client, value):
    @bridge
    def put():
        client.put_byte(0, value)

    @bridge
    def get():
        return client.get_byte(0)
    await put()
    await eth.transmit(dut, eth.frame(eth.message_of(9)), jitter=0)
    await Timer(10, unit="us")
    return await get()


@cocotb.test(timeout_time=60, timeout_unit="ms")
async def good_lasts(dut):
    eth.PROGRAM = LATE_TEST
    client, _ = await eth.boot(dut)
    seen = {late: await ask(dut, client, late) for late in (1, 2, 3, 4, 5, 6, 8, 40)}
    dut._log.info(f"clocks after END: GOOD = {seen}")
    assert all(seen.values()), seen


@cocotb.test(timeout_time=60, timeout_unit="ms")
@cocotb.parametrize(work=[1, 14, 26])
async def work_after_each_byte(dut, work):
    eth.PROGRAM = SLOW_BODY.replace("WORK", str(work))
    client, _ = await eth.boot(dut)
    seen = [await ask(dut, client, 0) for _ in range(3)]
    assert seen == [1, 1, 1], f"{work} clocks of work after each byte: GOOD = {seen}"


@cocotb.test(timeout_time=60, timeout_unit="ms")
@cocotb.parametrize(gap=[0, 1])
async def frames_after_wait(dut, gap):
    """"A program should wait for the pin to move before LNEXT": do that, `gap` clocks later. No host traffic."""
    eth.PROGRAM = """
main:   WAITPIN 2 1
""" + "        NOP\n" * gap + """
        LNEXT
rest:   LGET
        JNOT END rest
        JIF GOOD yes
        MOVI 0
        JMP out
yes:    MOVI 1
out:    PUSH
        RXFER 8                 ; 27 us, longer than what may be left of this frame
        WAIT
        JMP main
"""
    client, _ = await eth.boot(dut)
    for number in range(24):
        await eth.transmit(dut, eth.frame(eth.message_of(9)), jitter=0)
        await Timer(60_000 + number * 5, unit="ns")     # 5 ns steps over a whole bit

    @bridge
    def results():
        count = client.queues(0)["rx_count"]
        return [client.get_byte(0) for _ in range(count)]
    seen = await results()
    dut._log.info(f"PHASES gap {gap}: {seen}")
    assert seen == [1] * 24, seen
