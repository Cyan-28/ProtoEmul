"""The host's status wires at the chip's pins: bytes waiting, send queue empty, and fault, for each channel."""
import os

os.environ["USB_CLOCK_HZ"] = "60000000"
from surprise import Timer, boot, bridge, cocotb, load, now, program  # noqa: E402

BIT = 60                    # clocks: 1 Mbaud
TRAP = "SAFE\nTRAP\n"       # a program that runs into an instruction that does not exist


def wires(dut):
    """[received, empty, fault], each for (channel 0, channel 1)."""
    value = int(dut.uo_out.value)
    return [(value >> n & 1, value >> n + 1 & 1) for n in (2, 4, 6)]


async def until(dut, which, channel, level, microseconds):
    begin = now()
    while wires(dut)[which][channel] != level:
        await Timer(20, unit="ns")
        assert now() - begin < microseconds * 1000, (which, channel, level)
    return now() - begin


@cocotb.test(timeout_time=30, timeout_unit="ms")
async def wires_follow_the_queues(dut):
    pads, client = await boot(dut)
    assert wires(dut) == [(0, 0), (1, 1), (0, 0)]

    @bridge
    def prepare():
        load(client, 0, program("uart_tx_8n1_proto"), 1, BIT, first=True, exact=True)
        load(client, 1, program("uart_rx_stream_8n1_proto"), 2, BIT, first=True, exact=True, first_delay=BIT // 2)
    await prepare()
    pads.listeners.append(lambda time, pin, level: pin == 0 and pads.drive(4, level))     # a wire from 0 to 1
    await Timer(15, unit="us")
    assert wires(dut) == [(0, 0), (1, 1), (0, 0)]
    for data in (b"a", b"wires"):
        await bridge(client.put_packet)(0, data)
        got = b""
        while len(got) < len(data):                 # the host only reads when the wire says so
            await until(dut, 0, 1, 1, 30)
            got += bytes([await bridge(client.get_byte)(1)])
        assert got == data
        await until(dut, 0, 1, 0, 1)
        assert wires(dut) == [(0, 0), (1, 1), (0, 0)]
    await bridge(client.put_packet)(0, b"12345678")
    await until(dut, 1, 0, 0, 1)                    # not empty
    taken = await until(dut, 1, 0, 1, 90)
    assert taken > 40_000, "the last byte is taken only after the others have gone out"
    await until(dut, 0, 1, 1, 30)
    await Timer(30, unit="us")
    assert wires(dut) == [(0, 1), (1, 1), (0, 0)]
    assert await bridge(client.get_bytes)(1, 8) == b"12345678"

    # A fault shows on its own channel only, and goes when the host resets the channel.
    @bridge
    def spoil():
        try:
            load(client, 0, TRAP, 3, BIT, exact=True)
        except (RuntimeError, TimeoutError) as error:       # it can stop before the host has seen it start
            dut._log.info(f"load ended with {error!r}")
    await spoil()
    await until(dut, 2, 0, 1, 200)
    assert wires(dut)[2] == (1, 0)
    await bridge(client.control)(0, released=False)
    await Timer(1, unit="us")
    assert wires(dut) == [(0, 0), (1, 1), (0, 0)]
