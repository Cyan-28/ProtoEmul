"""The channel link at the chip's pins: a serial line and Ethernet joined inside the chip, 60 MHz.

The programs are the ordinary ones. The host loads them, turns the link on and then only watches.
"""
import os

os.environ["ETH_CLOCK_HZ"] = os.environ["USB_CLOCK_HZ"] = "60000000"
import random  # noqa: E402

import test_ethernet_duplex as wire  # noqa: E402
from test_ethernet_duplex import BROADCAST, Timer, bridge, chip, cocotb, frame, frame_bytes, message_of  # noqa: E402
from surprise import load, program  # noqa: E402

BIT = 60                                        # clocks: 1 Mbaud
SERIAL = 4                                      # channel 1's pin 0


async def start(dut, serial):
    client, bursts = await wire.boot(dut)
    dut.uio_in.value = 0xF8

    @bridge
    def second():
        load(client, 1, program(serial), 2, BIT, first=True, exact=True, first_delay=BIT // 2)
    await second()
    return client, bursts


async def spi_refused(client, channel, reading):
    """A linked queue looks empty, or full, to the host, and nothing the host tries changes it."""
    @bridge
    def attempt():
        for operation in ([lambda: client.get_byte(channel), lambda: client.get_bytes(channel, 4)] if reading else
                          [lambda: client.put_byte(channel, 0xEE), lambda: client.put_packet(channel, b"\xee\xee")]):
            try:
                operation()
            except Exception as error:
                assert "BLOCK" in str(error).upper(), error
            else:
                raise AssertionError("the host moved a byte of a linked queue")
    await attempt()


async def type_in(dut, data):
    """A computer sending on the serial line."""
    for byte in data:
        for level in [0, *((byte >> n) & 1 for n in range(8)), 1]:
            now = int(dut.uio_in.value)
            dut.uio_in.value = now & ~(1 << SERIAL) | level << SERIAL
            await Timer(1, unit="us")


async def listen(dut, heard):
    """A computer receiving on the serial line."""
    def level():
        return int(dut.uio_out.value) >> SERIAL & 1
    while True:
        while level():
            await Timer(50, unit="ns")
        await Timer(1500, unit="ns")
        value = 0
        for n in range(8):
            value |= level() << n
            await Timer(1, unit="us")
        assert level(), "stop bit missing"
        heard.append(value)


@cocotb.test(timeout_time=60, timeout_unit="ms")
async def serial_to_ethernet(dut):
    """Bytes typed on a serial line leave as Ethernet frames."""
    random.seed(1)
    client, bursts = await start(dut, "uart_rx_stream_8n1_proto")
    await bridge(client.link)(1)
    messages = [message_of(size) for size in (1, 45, 20)]
    await Timer(15, unit="us")
    for message in messages:
        await type_in(dut, message)
    await spi_refused(client, 0, reading=False)
    await spi_refused(client, 1, reading=True)
    await Timer(200, unit="us")
    got = [frame_bytes(b)[8:-4] for b in bursts if len(b) > 1]
    assert got == [BROADCAST + wire.ADDRESS + b"\x88\xb5" + m.ljust(46, b"\0") for m in messages], [f.hex() for f in got]
    # Off again: the host has its queues back.
    await bridge(client.link)(1, False)
    await type_in(dut, b"ok")
    await Timer(20, unit="us")
    assert await bridge(client.get_bytes)(1, 2) == b"ok"
    await wire.write_message(client, b"\2hi")
    await Timer(200, unit="us")
    assert frame_bytes([b for b in bursts if len(b) > 1][-1])[22:25] == b"\2hi"


@cocotb.test(timeout_time=60, timeout_unit="ms")
async def ethernet_to_serial(dut):
    """Messages in Ethernet frames come out of a serial line, much slower than they arrive."""
    random.seed(2)
    client, bursts = await start(dut, "uart_tx_8n1_proto")
    heard = []
    cocotb.start_soon(listen(dut, heard))

    @bridge
    def join():
        client.line_word(10, 1 | 1 << 3, 0)
    await join()
    messages = [message_of(size) for size in (3, 200, 255, 1, 90)]
    for number, message in enumerate(messages):
        await wire.transmit(dut, frame(message, size=300))
        if number == 1:                         # a damaged one leaves nothing behind
            await wire.transmit(dut, frame(message_of(50), size=300), flip=64 + 8 * 30)
    await spi_refused(client, 0, reading=True)
    await spi_refused(client, 1, reading=False)
    want = b"".join(messages)
    for _ in range(100):
        await Timer(100, unit="us")
        if len(heard) >= len(want):
            break
    await Timer(50, unit="us")
    assert bytes(heard) == want, (len(heard), len(want))
