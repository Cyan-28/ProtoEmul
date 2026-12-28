"""10BASE-T frames and link pulses at the chip's pins, decoded from the wires.

Swaps in a second program with another source address while the chip is running.
"""
import binascii
from pathlib import Path
import sys

import cocotb
from cocotb.clock import Clock
from cocotb.task import bridge
from cocotb.triggers import First, Timer
from cocotb.utils import get_sim_time

ROOT = Path(__file__).resolve().parents[2]
sys.path[:0] = [str(ROOT / "tools/host"), str(ROOT / "tests/chip")]
import test_usb as chip  # noqa: E402
import line_config  # noqa: E402
from proto_asm import make_image  # noqa: E402

CLOCK_PS = 50_000
PERIOD = 100  # shortened from 5080 so that the test sees many link pulses
PROGRAM = (ROOT / "programs/ethernet_10base_t_tx.asm").read_text(encoding="utf-8")
OTHER = PROGRAM.replace("LPUT 0x01", "LPUT 0x77")
assert OTHER != PROGRAM


async def watch_swaps(dut, swaps):
    """Internal view: whether a frame was on the wire at each program change."""
    core = dut.user_project.core.core
    while True:
        await core.initialize_o.value_change
        if int(core.initialize_o.value) & 1:
            swaps.append(int(core.line_status_o.value) >> 1 & 1)


async def record(dut, bursts):
    """Each burst is a list of (level, nanoseconds) while the pair is driven."""
    while True:
        while not int(dut.uio_oe.value) & 3:
            await dut.uio_oe.value_change
            await Timer(1, unit="ns")
        burst = []
        while int(dut.uio_oe.value) & 3:
            pair, since = int(dut.uio_out.value) & 3, get_sim_time("ns")
            assert int(dut.uio_oe.value) & 3 == 3 and pair in (1, 2), "pair must stay differential"
            await First(dut.uio_out.value_change, dut.uio_oe.value_change)
            await Timer(1, unit="ns")
            now = get_sim_time("ns")
            if burst and burst[-1][0] == (pair == 1):
                burst[-1] = (pair == 1, burst[-1][1] + now - since)
            else:
                burst.append((pair == 1, now - since))
        bursts.append(burst)


def frame_bytes(burst):
    halves = []
    level, length = burst[-1]
    assert level and length >= 299, "frame must end with 300 ns high"
    # The last bit's second half may merge with the end marker.
    burst = burst[:-1] + [(True, length - 300)]
    for level, length in burst:
        count = round(length / 50)
        assert abs(length - 50 * count) < 3 and count <= 2, f"{length} ns is not Manchester"
        halves += [level] * count
    assert len(halves) % 16 == 0
    pairs = list(zip(halves[::2], halves[1::2]))
    assert all(a != b for a, b in pairs), "missing mid-bit transition"
    bits = [b for _, b in pairs]
    return bytes(sum(b << i for i, b in enumerate(bits[n:n + 8])) for n in range(0, len(bits), 8))


@cocotb.test(timeout_time=60, timeout_unit="ms")
async def sends_frames(dut):
    chip.CLOCK_PS = CLOCK_PS
    pins, client = await chip.boot(dut)
    bursts, expected = [], []
    cocotb.start_soon(record(dut, bursts))
    swaps = []
    cocotb.start_soon(watch_swaps(dut, swaps))

    @bridge
    def software():
        client.control(0)
        client.line_setup(line_config.ethernet_10base_t(20_000_000), channel=0)
        chip.load(client, 0, PROGRAM, 1, PERIOD)
        for number, (program, source) in enumerate([(None, 1), (None, 1), (OTHER, 1), (None, 0x77)]):
            if program:
                client.upload(make_image(program, 48, 0, 0, 2, PERIOD)[0])
            message = bytes([15 - number]) + bytes((17 * number + 29 * i) & 255 for i in range(15 - number))
            for byte in message[:-1]:
                client.put_byte(0, byte)
            if program:
                # Just after a link pulse there is time to finish the message and ask for
                # the swap before the frame starts. The next SAFE is then met while the
                # frame's CRC is still going out.
                seen = len(bursts)
                while len(bursts) == seen:
                    client.queues(0)
            client.put_byte(0, message[-1])
            if program:
                client.commit(0, 60000)
                assert not client.queues(0)["line_busy"], "asked for the swap too late"
                client.wait_active(0, 0, 2)
            while client.queues(0)["tx_used"]:
                pass
            expected.append(b"\xff" * 6 + bytes([2, 0, 0, 0, 0, source]) + b"\x88\xb5" + message.ljust(46, b"\0"))
        return client.basic_status(0), client.queues(0)

    status, queues = await software()
    await Timer(100, unit="us")
    frames = [frame_bytes(b) for b in bursts if len(b) > 1]
    pulses = [b for b in bursts if len(b) == 1]
    assert [f[:8] for f in frames] == [b"\x55" * 7 + b"\xd5"] * 4
    assert [f[8:-4] for f in frames] == expected
    for frame in frames:
        assert len(frame) == 72 and frame[-4:] == binascii.crc32(frame[8:-4]).to_bytes(4, "little")
    assert len(pulses) > 10 and all(level and abs(ns - 100) < 3 for [(level, ns)] in pulses)
    assert len(swaps) >= 2 and not any(swaps), f"swap during a frame: {swaps}"
    assert not status["sequencer_fault"] and not status["error"] and not queues["line_underrun"]
