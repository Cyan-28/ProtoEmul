"""dshot600_full.asm: throttle repeated without the host, and the motor's speed read after every frame.

The speed controller is the one of test_dshot_bidir.py.
"""
from test_dshot_bidir import VALUES, Controller, Timer, boot, bridge, cocotb, decoded, dshot, fails, healthy, mutate, now, program, send
from proto_asm import make_images

PROGRAM = program("dshot600_full")


def load(client, text, tag, first=False):
    if first:
        client.control(0)
    settings = dict(dshot.FULL_SETTINGS)
    bank = int(not client.status(0)["bank"])
    client.start(make_images(text, 56, 0, bank, tag, settings.pop("period"), **settings), max_tries=2000)


async def start(dut, plan, text=PROGRAM, arm=True):
    pads, client = await boot(dut)
    esc = Controller(pads, plan)
    await bridge(load)(client, text, 1, True)
    if arm:
        await send(client, 0)
        await Timer(400, unit="us")
    return pads, client, esc


@bridge
def take(client, got):
    if client.queues(0)["rx_count"] >= 14:
        got.append(dshot.decode_reply(client.get_bytes(0, 14)))


async def listen(client, got, us):
    """Read replies faster than they come. The program skips one if the last has not been read."""
    end = now() + us * 1000
    while now() < end:
        await Timer(15, unit="us")
        await take(client, got)


def throttles(esc):
    """The frames sent, with repeats folded: (throttle, how often)."""
    runs = []
    for _, throttle, _ in esc.frames:
        if runs and runs[-1][0] == throttle:
            runs[-1][1] += 1
        else:
            runs.append([throttle, 1])
    return runs


@cocotb.test(timeout_time=60, timeout_unit="ms")
async def repeats_and_reads_replies(dut):
    """Three throttles, each for 2 ms: frames go on without the host, and each has its reply."""
    pads, client, esc = await start(dut, [(0, 30), (-10, 30), (10, 45), (5, 20)])
    got = []
    await listen(client, got, 300)
    for throttle in (48, 1365, 2047):
        await send(client, throttle)
        await listen(client, got, 2000)
    esc.check()
    runs = throttles(esc)
    assert [r[0] for r in runs] == [0, 48, 1365, 2047] and all(r[1] >= 8 for r in runs[1:]), runs
    decoded(got)
    # Reading one over SPI takes this host about 130 us. The program leaves it 100 before it skips a reply.
    assert len(got) >= len(esc.frames) / 2, f"replies missed: {len(got)} of {len(esc.frames)}"
    assert not pads.fights, "two drivers on the wire"
    gaps = [round((b[0] - a[0]) / 1000) for a, b in zip(esc.frames, esc.frames[1:])]
    dut._log.info(f"{len(got)} replies to {len(esc.frames)} frames, {min(gaps)} to {max(gaps)} us apart")
    await bridge(healthy)(client, 0)


@cocotb.test(timeout_time=100, timeout_unit="ms")
async def host_gone_stops_the_motor(dut):
    """The throttle is sent 255 times, then stop is sent for ever, and only a stop arms again."""
    pads, client, esc = await start(dut, None)
    await send(client, 700)
    for _ in range(80):
        await Timer(1, unit="ms")
        if esc.frames[-1][1] == 0:
            break
    held = [f for f in esc.frames if f[1] == 700]
    assert len(held) == 255, f"held for {len(held)} frames"
    dut._log.info(f"stopped after {(held[-1][0] - held[0][0]) / 1e6:.1f} ms")
    await send(client, 701)                             # a host that comes back must not start the motor
    await Timer(1, unit="ms")
    assert esc.frames[-1][1] == 0 and not any(f[1] == 701 for f in esc.frames), "throttle taken while disarmed"
    await send(client, 0)
    await Timer(400, unit="us")
    await send(client, 702)
    await Timer(1, unit="ms")
    esc.check()
    assert [r[0] for r in throttles(esc)] == [0, 700, 0, 702], throttles(esc)
    await bridge(healthy)(client, 0)


@cocotb.test(timeout_time=60, timeout_unit="ms")
async def swaps_live(dut):
    """A swap waits for the end of a frame and its reply, and the new program starts disarmed."""
    pads, client, esc = await start(dut, [(0, 30)])
    got = []
    await listen(client, got, 300)
    await send(client, 900)
    await listen(client, got, 1000)
    await bridge(load)(client, PROGRAM, 2)
    await listen(client, got, 600)
    esc.check()
    assert [r[0] for r in throttles(esc)] == [0, 900, 0], throttles(esc)
    decoded(got)
    assert not pads.fights
    await bridge(healthy)(client, 0)


@cocotb.test(timeout_time=60, timeout_unit="ms")
@cocotb.parametrize(fault=["no_copy", "holds_wire", "counts_wrong", "always_armed"])
async def mistakes_are_noticed(dut, fault):
    old, new, reason = {
        "no_copy": ("        SWAP                    ; the frame again", "        NOP", "checksum"),
        "holds_wire": ("PIN 1, 1, 0             ;", "NOP                     ;", "drove the wire"),
        "counts_wrong": ("SETLOOP 16", "SETLOOP 15", "frame of 15"),
        "always_armed": ("fail:   PIN 3, 1, 2", "fail:   PIN 3, 3, 2", "without a stop")}[fault]
    pads, client, esc = await start(dut, [(0, 30)], mutate(PROGRAM, old, new), arm=False)

    def check():
        esc.check()
        assert not any(f[1] for f in esc.frames), "the motor started without a stop first"
    await send(client, 600 if fault == "always_armed" else 0)
    await Timer(1, unit="ms")
    fails(check, reason)
