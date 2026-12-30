"""The same program swap, requested in the middle of an I2C write, without and with the guard.

python tests/chip/run.py out/unguarded demo_unguarded_swap
asks for the swap at 40 times spread over one write, each way, judges each run with an I2C
device model, and draws docs/unguarded-swap.svg from the pins of one of those times. It is slow,
about a minute a run and 80 runs, so the sweep can be split:

    SWAP_SHARD=0/2 python tests/chip/run.py out/u0 demo_unguarded_swap > u0.log     # and 1/2
    SWAP_ROWS=u0.log,u1.log python tests/chip/run.py out/u demo_unguarded_swap

Each part prints its results on one line starting "ROWS ". SWAP_ROWS takes logs holding such
lines, collects them instead of sweeping, and runs only the pictured time again.
SWAP_ONLY=2,30 runs just those of the 40 times (the quick test) and leaves docs/ alone.

"Unguarded" is an emulation: the chip is not changed. The running program is a copy of the I2C
program that declares SAFE after everything it does, so a swap takes it over wherever it is,
with the pins held and the new image already loaded. That is what "swap when the host thinks it
is idle" comes to on a design without the guard. "Guarded" runs the real program.
"""
from html import escape
import json
import os
from pathlib import Path

import cocotb
from cocotb.task import bridge, resume
from cocotb.triggers import First, ReadOnly, Timer

from surprise import ROOT, assemble, boot, chip, load, make_image, now, program, words

CHANNEL, SDA, SCL = 1, 4, 5
PERIOD = 27                                     # Standard mode at 20 MHz, see the program
ADDRESS, FIRST, SECOND = 0x42 << 1, [0x5A, 0xC3], [0x3C]
FRAME = 1125 * chip.CLOCK_PS / 1000             # ns, one host command over SPI, rounded up
COMMIT = 520 * chip.CLOCK_PS / 1000             # ns from starting a command to the chip taking it
POINTS = 40
ONLY = [int(n) for n in os.environ.get("SWAP_ONLY", "").split(",") if n]
ROWS = [name for name in os.environ.get("SWAP_ROWS", "").split(",") if name]
SHARD, SHARDS = map(int, os.environ.get("SWAP_SHARD", "0/1").split("/"))
# The I2C specification's Standard mode minimums, ns.
LIMITS = dict(low=4700, high=4000, start_setup=4700, start_hold=4000, stop_setup=4000, bus_free=4700)


def declares_safe_everywhere(text):
    """The I2C program with SAFE after each instruction that changes a pin or a queue."""
    out = []
    for line in text.splitlines():
        out.append(line)
        if line.split(";")[0].split(":")[-1].strip().startswith(("PIN ", "ODBIT", "PUSH", "POP")):
            out.append("SAFE")
    return "\n".join(out) + "\n"


class Device:
    """An I2C target at 0x42 that judges what it sees. It knows nothing of the chip's programs."""
    def __init__(self, pads):
        self.pads, self.seen, self.open, self.bad, self.changes = pads, [], None, [], []
        self.at = {}                            # time of the last fall or rise of each line
        pads.listeners.append(self.edge)

    def drive(self, level):
        self.pads.drive(SDA, level)
        self.changes.append((now(), level == 0))

    def timed(self, name, since, time):
        if since in self.at and time - self.at[since] < LIMITS[name]:
            self.bad.append((name, time, time - self.at[since]))

    def finish(self, how):
        if self.open is not None:
            # A STOP or repeated START follows one clock rise of its own.
            spare = len(self.open["bits"]) - (how != "nothing")
            self.open.update(end=how, cut=max(spare, 0))
            self.seen.append(self.open)
            self.open = None

    def edge(self, time, pin, level):
        if pin not in (SDA, SCL):
            return
        sda, scl = self.pads.level[SDA], self.pads.level[SCL]
        if pin == SDA and scl:
            self.drive(None)
            if level:
                self.timed("stop_setup", "scl rise", time)
                self.finish("stop")
                self.at["stop"] = time
            else:
                self.timed("start_setup", "scl rise", time)
                if self.open is None:
                    self.timed("bus_free", "stop", time)
                self.finish("start")
                self.open = dict(start=time, bits=[], bytes=[], acks=[], selected=False)
                self.at["start"] = time
        elif pin == SCL and level:
            self.timed("low", "scl fall", time)
            self.at["scl rise"] = time
            if self.at.get("sda rise") == time and self.open is not None:
                self.open["bits"].append(0)     # both released at once: allow that it is a STOP
                self.finish("stop")
            elif self.open is not None:
                self.open["bits"].append(sda)
        elif pin == SCL:
            self.timed("high", "scl rise", time)
            self.timed("start_hold", "start", time)
            self.at["scl fall"] = time
            if self.open is None:
                return
            bits = self.open["bits"]
            if len(bits) == 8:                  # acknowledge our address, and data written to us
                value = int("".join(map(str, bits)), 2)
                self.open["selected"] |= not self.open["bytes"] and value == ADDRESS
                if self.open["selected"]:
                    self.drive(0)
            elif len(bits) == 9:
                self.open["bytes"].append(int("".join(map(str, bits[:8])), 2))
                self.open["acks"].append(not bits[8])
                self.open["bits"] = []
                self.drive(None)
        elif level:
            self.at["sda rise"] = time

    def delivered(self, data):
        return any(t["end"] == "stop" and t["bytes"] == [ADDRESS] + data and all(t["acks"]) and not t["cut"]
                   for t in self.seen)


async def drivers(dut, device, log):
    """Who is pulling SDA low, from the chip's enable and the device model."""
    while True:
        await ReadOnly()
        ours = bool((int(dut.uio_oe.value) >> SDA) & 1 and not (int(dut.uio_out.value) >> SDA) & 1)
        theirs = device.pads.peer[SDA] == 0
        if not log or log[-1][1:] != (ours, theirs):
            log.append((now(), ours, theirs))
        await First(dut.uio_oe.value_change, dut.uio_out.value_change, dut.uio_in.value_change)


async def one_write(dut, unguarded, ask_at):
    """Write two bytes, asking for the swap ask_at ns after START (None: never); then write one more."""
    pads, client = await boot(dut)
    device, pulls, mark = Device(pads), [], {}
    cocotb.start_soon(drivers(dut, device, pulls))
    core = dut.user_project.core.core
    queue = core.tx_count_o                     # both send queues, six bits each
    real = program("i2c_write_proto")
    resident = declares_safe_everywhere(real) if unguarded else real

    @bridge
    def prepare():
        load(client, CHANNEL, resident, 1, PERIOD, exact=True, first=True)
        bank = int(not client.status(CHANNEL)["bank"])
        client.upload(make_image(real, 64, CHANNEL, bank, 2, PERIOD)[0])
        return bank
    bank = await prepare()

    async def watch():
        while True:
            await First(core.update_pending_o.value_change, core.initialize_o.value_change)
            await Timer(1, unit="ns")
            if int(core.initialize_o.value) >> CHANNEL & 1:
                mark.setdefault("takeover", now())
            elif int(core.update_pending_o.value) >> CHANNEL & 1:
                mark.setdefault("request", now())
    cocotb.start_soon(watch())

    @resume
    async def pause(ns):
        await Timer(round(ns), unit="ns")

    @resume
    async def first_start():
        while "start" not in device.at:
            await Timer(1, unit="us")
        return device.at["start"]

    @resume
    async def idle_looking():
        await ReadOnly()
        return int(queue.value) >> 6 * CHANNEL == 0

    def ask():
        pause(max(mark["due"] - now(), 1))
        mark["asked"], mark["queue_empty"] = True, idle_looking()
        client.commit(CHANNEL, 60000, enable=True, keep=True)

    def before_command():
        """Ask for the swap on time: no other command is begun that would still be running then."""
        if "due" in mark and "asked" not in mark and now() + FRAME > mark["due"]:
            ask()

    def swapped():
        if "asked" not in mark:
            return False
        status = client.status(CHANNEL)
        return status["bank"] == bool(bank) and not status["update_pending"]

    def write(data, watch_swap):
        """The host side of the program's protocol. False: given up."""
        before_command()
        client.send(CHANNEL, [ADDRESS])
        if watch_swap and ask_at is not None:
            mark["due"] = first_start() + ask_at - COMMIT
        for token in [[1, value] for value in data] + [[0]]:
            for _ in range(12):                # far longer than a byte takes
                before_command()
                if watch_swap and swapped():
                    return False
                before_command()
                if client.queues(CHANNEL)["rx_count"]:
                    break
            else:
                return False
            before_command()
            assert client.get_byte(CHANNEL) & 1 == 0, "the program saw no acknowledge"
            before_command()
            if watch_swap and swapped():
                return False
            before_command()
            client.put_bytes(CHANNEL, bytes(token))
        return True

    @bridge
    def software():
        mark["finished"] = write(FIRST, True)
        if ask_at is not None:
            if "asked" not in mark:             # the host was done before the time came
                ask()
            client.wait_active(CHANNEL, bank, 2, max_polls=200)
        pause(30_000)
        client.clear_tx(CHANNEL)                # the best a host can do to start afresh
        for _ in range(client.queues(CHANNEL)["rx_count"]):
            client.get_byte(CHANNEL)
        mark["second"] = now()
        write(SECOND, False)
    await software()
    await Timer(200, unit="us")
    start = device.seen[0]["start"] if device.seen else device.open["start"]
    end_level = list(pads.level)
    holding = pads.peer[SDA] == 0
    device.finish("nothing")
    first = device.seen[0]
    if holding and not end_level[SDA]:
        kind = "stuck"
    elif device.delivered(FIRST):
        kind = "ok"
    elif first["end"] == "stop":
        kind = "short"
    else:
        kind = "open"
    return dict(kind=kind, start=start, log=list(pads.log), pulls=pulls, seen=device.seen,
                bad=device.bad, holding=holding, level=end_level, next_ok=device.delivered(SECOND),
                first_ok=device.delivered(FIRST), cut=first["cut"], finished=mark["finished"],
                request=mark.get("request"), takeover=mark.get("takeover"),
                queue_empty=mark.get("queue_empty"), ended=now(),
                stop=next((t for t, p, v in pads.log if p == SDA and v and t > start
                           and level_at(pads.log, SCL, t)), None))


def level_at(log, pin, time):
    return next((v for t, p, v in reversed(log) if p == pin and t <= time), 1)


SUMMARY = ("kind", "next_ok", "first_ok", "cut", "queue_empty")


def count(rows, test):
    return sum(map(test, rows))


def totals(rows):
    """What happened over all request times, for the log, the figure and the assertions."""
    result = {}
    for way in ("unguarded", "guarded"):
        some = [r[way] for r in rows]
        empty = [r for r in some if r["queue_empty"]]
        result[way] = dict(
            times=len(some), harmed=count(some, lambda r: not (r["first_ok"] and r["next_ok"])),
            stuck=count(some, lambda r: r["kind"] == "stuck"), open=count(some, lambda r: r["kind"] == "open"),
            short=count(some, lambda r: r["kind"] == "short"), ok=count(some, lambda r: r["kind"] == "ok"),
            cut=count(some, lambda r: r["cut"] > 0), next_lost=count(some, lambda r: not r["next_ok"]),
            queue_empty=len(empty), harmed_when_empty=count(empty, lambda r: not (r["first_ok"] and r["next_ok"])),
            timing=count(some, lambda r: r["bad"] > 0),
            worst_wait_us=max(r["wait_us"] for r in some))
    return result


def brief(run):
    return {**{k: run[k] for k in SUMMARY}, "bad": len(run["bad"]),
            "wait_us": (run["takeover"] - run["request"]) / 1000,
            "asked_us": (run["request"] - run["start"]) / 1000}


def picture(runs, numbers):
    """Two panels on one time axis, both from recorded pins. Time is counted from START."""
    ink, soft, scl_ink, sda_ink, ours, theirs = "#1b1b1b", "#5f5f5f", "#555555", "#1f6fd0", "#1f6fd0", "#e8731a"
    left, wide, begin = 82, 800, -20_000
    end = runs[1]["ended"] - runs[1]["start"] - 150_000       # the guarded run is the longer story
    svg = ['<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 900 590" width="900" height="590" '
           'font-family="system-ui,Segoe UI,sans-serif" font-size="13" role="img">',
           "<title>One program swap asked for in the middle of an I2C write, without and with the guard</title>",
           '<rect width="900" height="590" fill="#ffffff"/>']

    def text(x, y, words_, color=ink, **more):
        extra = "".join(f' {k.replace("_", "-")}="{v}"' for k, v in more.items())
        svg.append(f'<text x="{x:.1f}" y="{y}" fill="{color}"{extra}>{escape(words_)}</text>')

    def at(t):
        return left + wide * (t - begin) / (end - begin)

    def marker(t, top, bottom, label, y, color, dash, anchor):
        svg.append(f'<path d="M{at(t):.1f} {top}V{bottom}" stroke="{color}" stroke-width="1.5" stroke-dasharray="{dash}"/>')
        text(at(t) + (4 if anchor == "start" else -4), y, label, color, text_anchor=anchor, font_weight=600)

    text(16, 24, "A new program is asked for in the middle of an I2C write", font_size=17, font_weight=600)
    text(16, 43, "The same write, the same request time. Both panels are drawn from pins recorded in simulation.", soft)
    a, b = runs
    results = [
        ("Without the guard (emulated): takes over at once",
         {"stuck": "Write cut off. SDA left held low by the device: bus stuck, the next write never starts.",
          "short": "Write ended early by a STOP: data lost.",
          "open": "Write abandoned with no STOP: data lost."}.get(a["kind"], "")),
        ("With the guard: waits for STOP", "Write completed, bus free, the next write goes through."),
    ]
    for n, (run, (title, verdict)) in enumerate(zip(runs, results)):
        top = 62 + 218 * n
        t0 = run["start"]
        text(16, top + 12, title, font_size=14, font_weight=600)
        for k, (pin, name, color) in enumerate(((SCL, "SCL", scl_ink), (SDA, "SDA", sda_ink))):
            high, low = top + 44 + 46 * k, top + 72 + 46 * k
            text(left - 10, low - 8, name, text_anchor="end", font_weight=600)
            level, path = level_at(run["log"], pin, t0 + begin), []
            path.append(f"M{left} {high if level else low}")
            for t, p, v in run["log"]:
                if p == pin and begin < t - t0 <= end:    # later than this nothing is shown
                    path.append(f"H{at(t - t0):.2f}V{high if v else low}")
            path.append(f"H{left + wide}")
            svg.append(f'<path d="{"".join(path)}" fill="none" stroke="{color}" stroke-width="1.5"/>')
        strip = top + 130
        text(left - 10, strip + 10, "SDA low by", soft, text_anchor="end", font_size=11)
        spans = run["pulls"] + [(t0 + end, False, False)]
        for who, color, dy in ((1, ours, 0), (2, theirs, 9)):
            for now_, then in zip(spans, spans[1:]):
                x0, x1 = max(now_[0] - t0, begin), min(then[0] - t0, end)
                if now_[who] and x1 > x0:
                    svg.append(f'<rect x="{at(x0):.2f}" y="{strip + dy}" width="{max(at(x1) - at(x0), 0.8):.2f}" height="7" fill="{color}"/>')
        asked, taken = run["request"] - t0, run["takeover"] - t0
        if taken - asked < 40_000:
            marker(asked, top + 22, top + 148, "swap asked, taken over", top + 30, "#c4232c", "none", "start")
        else:
            marker(asked, top + 22, top + 148, "swap asked", top + 30, "#c4232c", "4 3", "start")
            marker(taken, top + 22, top + 148, "takeover", top + 30, "#c4232c", "none", "start")
        if run["stop"] is not None and run["first_ok"]:
            text(at(run["stop"] - t0) - 3, top + 42, "STOP", soft, text_anchor="end")
            svg.append(f'<circle cx="{at(run["stop"] - t0):.1f}" cy="{top + 90}" r="4" fill="none" stroke="{ink}"/>')
        text(left, top + 170, verdict, "#9c1c23" if n == 0 else "#17692f", font_weight=600)
    for ms in range(0, int(end / 1e6 * 2) + 1):
        x = at(ms * 500_000)
        svg.append(f'<path d="M{x:.1f} 482v5" stroke="{soft}"/>')
        text(x, 501, f"{ms / 2:g} ms", soft, text_anchor="middle")
    svg.append(f'<path d="M{left} 482H{left + wide}" stroke="{soft}"/>')
    for x, color, label in ((560, ours, "chip pulls SDA low"), (722, theirs, "device pulls SDA low")):
        svg.append(f'<rect x="{x}" y="67" width="14" height="7" fill="{color}"/>')
        text(x + 20, 75, label, soft)
    u, g = numbers["unguarded"], numbers["guarded"]
    for k, line in enumerate((
            f"{u['times']} request times spread over the write: without the guard {u['harmed']} did harm "
            f"({u['stuck']} left the bus stuck, {u['open']} left no STOP,",
            f"{u['short']} ended the write early); with the guard {g['harmed']} did. This time was picked from them "
            "to show the worst kind of harm.",
            "Unguarded is an emulation: the same chip running a copy of the program that declares SAFE everywhere.",
            "Careful software, for example on an RP2040 PIO, can avoid this too. Here the hardware enforces it, with a deadline.")):
        text(16, 532 + 17 * k, line, ink if k < 2 else soft)
    return "\n".join(svg + ["</svg>", ""])


@cocotb.test(timeout_time=60_000, timeout_unit="ms")
async def sweep(dut):
    assert words("i2c_write_proto") == 32 and assemble(declares_safe_everywhere(program("i2c_write_proto")), 64)[1] == 44
    plain = await one_write(dut, False, None)
    assert plain["kind"] == "ok" and plain["next_ok"] and not plain["bad"], plain["seen"]
    # From the earliest time a request can arrive (the address byte takes one command) to STOP.
    low, high = 60_000, plain["stop"] - plain["start"]
    times = [low + (n + 0.5) * (high - low) / POINTS for n in range(POINTS)]
    cocotb.log.info(f"request times {low / 1000:.0f} to {high / 1000:.0f} us after START")
    rows = [row for name in ROWS for line in (ROOT / name).read_text(errors="replace").splitlines()
            if "ROWS [" in line for row in json.loads(line[line.index("ROWS [") + 5:])]
    for n in [] if ROWS else ONLY or range(SHARD, POINTS, SHARDS):
        row = {"n": n}
        for way, unguarded in (("unguarded", True), ("guarded", False)):
            row[way] = brief(await one_write(dut, unguarded, times[n]))
            assert abs(row[way]["asked_us"] - times[n] / 1000) < 3, (times[n], row)
        rows.append(row)
        cocotb.log.info(f"POINT {n} " + " | ".join(f"{way} {json.dumps(row[way])}" for way in ("unguarded", "guarded")))
    rows.sort(key=lambda row: row["n"])
    print("ROWS " + json.dumps(rows, separators=(",", ":")), flush=True)
    if ROWS:
        assert [row["n"] for row in rows] == list(range(POINTS)), "the parts do not make a whole sweep"
    numbers = totals(rows)
    for way, result in numbers.items():
        cocotb.log.info(f"RESULT {way}: {json.dumps(result)}")
    guarded, unguarded = numbers["guarded"], numbers["unguarded"]
    assert guarded["harmed"] == 0 and guarded["timing"] == 0, guarded
    assert unguarded["harmed"] > len(rows) // 2, unguarded
    if SHARDS > 1:
        return

    # The picture: of the worst kind of harm done while the host's queue looked idle, the middle time.
    for worst in ("stuck", "short", "open"):
        chosen = [r["n"] for r in rows if r["unguarded"]["kind"] == worst and r["unguarded"]["queue_empty"]]
        if chosen:
            break
    assert chosen, "no harm with an empty queue"
    at = times[chosen[len(chosen) // 2]]
    runs = [await one_write(dut, unguarded, at) for unguarded in (True, False)]
    bad, good = runs
    assert bad["kind"] == worst and not bad["first_ok"]
    if worst == "stuck":
        assert bad["holding"] and not bad["level"][SDA] and bad["level"][SCL] and not bad["next_ok"]
    assert good["first_ok"] and good["next_ok"] and good["level"][SDA] and good["level"][SCL] and not good["bad"]
    assert good["takeover"] > good["stop"] > good["request"]
    assert bad["takeover"] - bad["request"] < 20_000
    apart = [r["request"] - r["start"] for r in runs]
    assert abs(apart[0] - apart[1]) < 1_000, apart
    cocotb.log.info(f"FIGURE request {apart[0] / 1000:.1f} us after START; unguarded saw "
                    f"{[(t['end'], t['bytes'], t['cut']) for t in bad['seen']]}, bus {bad['level'][4:6]}; guarded saw "
                    f"{[(t['end'], t['bytes'], t['cut']) for t in good['seen']]}")
    art = Path("unguarded-swap.svg") if ONLY else ROOT / "docs/unguarded-swap.svg"
    art.write_text(picture(runs, numbers), encoding="utf-8", newline="\n")
