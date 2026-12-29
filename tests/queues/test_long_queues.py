"""Random traffic on pe_long_queues against plain Python lists: python tests/queues/run.py OUT [FILTER]"""
import os
import random

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import FallingEdge, RisingEdge

SIZE = 256                      # the test builds the queues with AW=8
CLOCKS = int(os.environ.get("QUEUE_CLOCKS", "20000"))
INPUTS = ("tx_flush tx_push tx_hide tx_show tx_data tx_take tx_tentative tx_keep tx_rewind "
          "rx_flush rx_put rx_tentative rx_data rx_keep rx_drop rx_take").split()


async def start(dut, counted):
    cocotb.start_soon(Clock(dut.clk_i, 10, unit="ns").start())
    for name in INPUTS:
        getattr(dut, name + "_i").value = 0
    dut.counted_i.value, dut.reset_n_i.value = counted, 0
    for _ in range(3):
        await FallingEdge(dut.clk_i)
    dut.reset_n_i.value = 1


class Send:
    """What the host has sent. Bytes before `shown` may be read, those before `kept` are gone."""
    def __init__(self):
        self.data, self.shown, self.read, self.kept = [], 0, 0, 0

    def used(self):
        return len(self.data) - self.kept


@cocotb.test()
@cocotb.parametrize(counted=[0, 1], seed=[1, 2, 3, 4])
async def agrees_with_lists(dut, counted, seed):
    rng = random.Random(seed * 1000 + counted)
    await start(dut, counted)
    send = Send()
    to_host, group = [], []     # shown to the host; still tentative
    burst, hidden, spare = 0, False, 0
    seen = dict(sent=0, received=0, fullest_tx=0, fullest_rx=0, packets=0, refused=0, flushed=0, rewound=0)
    quiet_tx = quiet_rx = 0     # clocks since anything moved, for the promises about delay
    pace = 0.5
    for clock in range(CLOCKS):
        if clock % 2000 == 0:
            host_pace, pace, read_pace = rng.choice([0.02, 0.3, 1]), rng.choice([0.03, 0.4, 0.9]), rng.choice([0.02, 0.5, 1])
            flushes = rng.choice([0, 0.003, 0.003])
            stage = clock // 2000 % 5
            if stage == 1:          # fill both queues
                host_pace, pace, read_pace, flushes, spare = 1, 0.4, 0, 0, 0
        await FallingEdge(dut.clk_i)
        now = {name: 0 for name in INPUTS}
        # Outputs that depend only on the past.
        ready, any_, packet = (int(getattr(dut, f"tx_{n}_o").value) for n in ("ready", "any", "packet"))
        space, empty, waiting = int(dut.rx_space_o.value), int(dut.rx_empty_o.value), int(dut.rx_ready_o.value)
        unread = send.shown - send.read
        # TXDATA may trail the host's command, but must never promise a byte that is not there.
        if any_:
            assert unread > 0, clock
        if ready:
            assert unread > 0 and int(dut.tx_head_o.value) == send.data[send.read], clock
        if packet:
            assert unread > send.data[send.read], clock
        if quiet_tx > 30 and unread:
            assert any_ and ready and packet == (unread > send.data[send.read]), clock
        if quiet_tx > 30:
            assert int(dut.tx_used_o.value) == send.used() and int(dut.tx_start_o.value) == (send.used() <= SIZE - 8), clock
        assert empty == (not to_host), clock
        if waiting:
            assert waiting <= len(to_host) and int(dut.rx_head_o.value) == to_host[0], clock
        if quiet_rx > 30:
            assert waiting == min(4, len(to_host)) and int(dut.rx_count_o.value) == len(to_host), clock
            assert space or len(to_host) + len(group) >= SIZE - 8, clock
        quiet_tx, quiet_rx = quiet_tx + 1, quiet_rx + 1

        # Host send: commands of 1 to 4 bytes, taken whole or refused.
        if burst or (spare <= 0 and rng.random() < host_pace):
            if not burst:
                if int(dut.tx_start_o.value):
                    burst, hidden = rng.randint(1, 4), rng.random() < 0.5
                    now["first"] = 1
                else:
                    seen["refused"] += 1
                    spare = 8
            if burst:
                assert int(dut.tx_space_o.value), clock     # never refused halfway
                now.update(tx_push=1, tx_hide=hidden, tx_data=rng.choice([0, 1, 3, rng.randrange(256)]))
                burst -= 1
                spare = 0 if burst else rng.choice([1, 8, 8, 60 * (stage != 1)])
        else:
            spare -= 1
            if rng.random() < 0.02:
                now["tx_show"] = 1
        if rng.random() < flushes and not burst and not now["tx_push"]:
            now["tx_flush"], now["tx_show"] = 1, 0
        # The program does one thing a clock.
        draw = rng.random()
        if draw < pace:
            act = rng.choice(["take"] * (0 if stage == 1 else 8) + ["put"] * 8 + ["tkeep", "rewind", "rkeep", "drop"])
            if act == "take" and ready and not now["tx_flush"]:
                now.update(tx_take=1, tx_tentative=rng.random() < 0.7)
            elif act == "put" and space:
                now.update(rx_put=1, rx_tentative=rng.random() < 0.9, rx_data=rng.randrange(256))
            elif act == "tkeep":
                now["tx_keep"] = 1
            elif act == "rewind":
                now["tx_rewind"] = 1
            elif act == "rkeep":
                now["rx_keep"] = 1
            elif act == "drop":
                now["rx_drop"] = 1
        if rng.random() < flushes:
            now["rx_flush"] = 1
        if waiting and rng.random() < read_pace and not now["rx_flush"]:
            now["rx_take"] = 1
        now.pop("first", None)
        for name, value in now.items():
            getattr(dut, name + "_i").value = int(value)

        # The same events on the lists.
        if any(now[n] for n in ("tx_flush", "tx_push", "tx_show", "tx_take", "tx_keep", "tx_rewind")):
            quiet_tx = 0
        if any(now[n] for n in ("rx_flush", "rx_put", "rx_keep", "rx_drop", "rx_take")):
            quiet_rx = 0
        if now["tx_flush"]:
            send, seen["flushed"] = Send(), seen["flushed"] + 1
        else:
            if now["tx_push"]:
                send.data.append(now["tx_data"])
                if not now["tx_hide"]:
                    send.shown = len(send.data)
                seen["fullest_tx"] = max(seen["fullest_tx"], send.used())
            if now["tx_show"]:
                send.shown = len(send.data)
            if now["tx_rewind"]:
                seen["rewound"] += send.read > send.kept
                send.read = send.kept
            else:
                send.read += now["tx_take"]
                seen["sent"] += now["tx_take"]
                if now["tx_keep"] or (now["tx_take"] and not now["tx_tentative"]):
                    send.kept = send.read
        if now["rx_flush"]:
            to_host, group = [], []
        else:
            if now["rx_take"]:
                to_host.pop(0)
                seen["received"] += 1
            if now["rx_put"]:
                group.append(now["rx_data"])
            if now["rx_drop"]:
                group = []
            elif group and (now["rx_keep"] or (now["rx_put"] and not now["rx_tentative"])):
                to_host += ([len(group) & 255, len(group) >> 8] if counted else []) + group
                seen["packets"] += 1
                group = []
            seen["fullest_rx"] = max(seen["fullest_rx"], len(to_host) + len(group))
            assert len(to_host) + len(group) <= SIZE, clock
    dut._log.info("%s", seen)
    assert min(seen.values()) > 0 and seen["fullest_tx"] > SIZE - 8 and seen["fullest_rx"] > SIZE - 8, seen


@cocotb.test()
async def no_push_waits_for_the_memory(dut):
    """PUSHT cannot wait: with everything else busy, 200 in successive clocks all fit."""
    await start(dut, 0)
    for n in range(200):
        await FallingEdge(dut.clk_i)
        assert dut.rx_space_o.value == 1, n
        dut.rx_put_i.value, dut.rx_tentative_i.value, dut.rx_data_i.value = 1, 1, n
        dut.tx_push_i.value, dut.tx_data_i.value = n < 4, 100 + n % 4
    await FallingEdge(dut.clk_i)
    dut.rx_put_i.value, dut.rx_keep_i.value = 0, 1
    await FallingEdge(dut.clk_i)
    dut.rx_keep_i.value = 0
    for _ in range(12):
        await FallingEdge(dut.clk_i)
    assert int(dut.rx_count_o.value) == 200 and int(dut.tx_head_o.value) == 100
    # And the host can take four in successive clocks.
    for n in range(4):
        assert int(dut.rx_head_o.value) == n
        dut.rx_take_i.value = 1
        await RisingEdge(dut.clk_i)
        await FallingEdge(dut.clk_i)
