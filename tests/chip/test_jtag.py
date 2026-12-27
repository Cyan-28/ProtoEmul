"""JTAG against a complete IEEE 1149.1 TAP controller with three data registers."""
from surprise import bridge, boot, cocotb, get, healthy, load, mutate, program, put, Timer

TDI, TCK, TDO, TMS = 4, 5, 6, 7
SETTINGS = dict(period=4, width=8, lsb_first=True)
IDCODE = 0x149511C3
IR_LENGTH = 5
# State: (next when TMS is 0, next when TMS is 1)
TAP = {
    "reset": ("idle", "reset"), "idle": ("idle", "select_dr"),
    "select_dr": ("capture_dr", "select_ir"), "capture_dr": ("shift_dr", "exit1_dr"),
    "shift_dr": ("shift_dr", "exit1_dr"), "exit1_dr": ("pause_dr", "update_dr"),
    "pause_dr": ("pause_dr", "exit2_dr"), "exit2_dr": ("shift_dr", "update_dr"),
    "update_dr": ("idle", "select_dr"),
    "select_ir": ("capture_ir", "reset"), "capture_ir": ("shift_ir", "exit1_ir"),
    "shift_ir": ("shift_ir", "exit1_ir"), "exit1_ir": ("pause_ir", "update_ir"),
    "pause_ir": ("pause_ir", "exit2_ir"), "exit2_ir": ("shift_ir", "update_ir"),
    "update_ir": ("idle", "select_dr"),
}
IDCODE_IR, USER_IR, BYPASS_IR = 0x01, 0x0A, 0x1F
LENGTH = {IDCODE_IR: 32, USER_IR: 37}


class Tap:
    def __init__(self, pads, delay=90):
        self.pads, self.delay, self.state = pads, delay, "idle"
        self.ir, self.user, self.shift, self.bits = BYPASS_IR, 0x0F0F0F0F0F, 0, []
        self.changed = {TDI: 0, TMS: 0}
        self.rose = self.fell = None
        self.seen = {}
        pads.listeners.append(self.edge)

    def note(self, name, value):
        self.seen[name] = min(self.seen.get(name, 1e12), value)

    def edge(self, time, pin, level):
        if pin in (TDI, TMS):
            self.changed[pin] = time
            if self.rose:
                self.note("hold", time - self.rose)
        elif pin == TCK and level:
            self.note("setup", time - max(self.changed.values()))
            if self.fell:
                self.note("low", time - self.fell)
                if self.rose:
                    self.note("cycle", time - self.rose)
            self.rose = time
            self.rising(self.pads.level[TMS], self.pads.level[TDI])
        elif pin == TCK:
            if self.rose:
                self.note("high", time - self.rose)
            self.fell = time
            self.falling()

    def length(self):
        return IR_LENGTH if self.state.endswith("ir") else LENGTH.get(self.ir, 1)

    def rising(self, tms, tdi):
        if self.state == "capture_ir":
            self.shift = 0b00001
        elif self.state == "capture_dr":
            self.shift = {IDCODE_IR: IDCODE, USER_IR: self.user}.get(self.ir, 0)
        elif self.state.startswith("shift"):
            self.shift = (self.shift >> 1) | (tdi << (self.length() - 1))
        self.state = TAP[self.state][tms]
        if self.state == "reset":
            self.ir = IDCODE_IR

    def falling(self):
        if self.state == "update_ir":
            self.ir = self.shift
        elif self.state == "update_dr" and self.ir == USER_IR:
            self.user = self.shift
        cocotb.start_soon(self.answer(self.shift & 1 if self.state.startswith("shift") else None))

    async def answer(self, level):
        await Timer(self.delay, unit="ns")
        self.pads.drive(TDO, level)


class Jtag:
    """Host software: turns scans into the program's two commands."""

    def __init__(self, client):
        self.client = client

    def steps(self, cycles):
        """cycles is a list of (tms, tdi); the TDO bits come back."""
        cycles = cycles + [(0, 0)] * (-len(cycles) % 4)
        out = []
        for i in range(0, len(cycles), 4):
            byte = 0
            for tms, tdi in cycles[i:i + 4]:
                byte = (byte << 2) | (tms << 1) | tdi
            put(self.client, 1, [0, byte])
            reply = get(self.client, 1, 1)[0]
            out += [(reply >> n) & 1 for n in (6, 4, 2, 0)]
        return out

    def scan(self, path, value, length):
        self.steps([(tms, 1) for tms in path])
        bulk = (length - 1) // 8
        result = 0
        if bulk:
            put(self.client, 1, [bulk] + [(value >> 8 * i) & 255 for i in range(bulk)])
            result = int.from_bytes(bytes(get(self.client, 1, bulk)), "little")
        rest = range(8 * bulk, length)
        bits = self.steps([(int(i == length - 1), (value >> i) & 1) for i in rest] + [(1, 0), (0, 0)])
        for i, bit in zip(rest, bits):
            result |= bit << i
        return result

    def ir(self, value):
        return self.scan((1, 1, 0, 0), value, IR_LENGTH)

    def dr(self, value, length):
        return self.scan((0, 1, 0, 0), value, length)

    def reset(self):
        self.steps([(1, 1)] * 5 + [(0, 1)] * 3)


@cocotb.test(timeout_time=60, timeout_unit="ms")
async def reads_idcode(dut):
    pads, client = await boot(dut)
    tap, jtag = Tap(pads), Jtag(client)

    @bridge
    def software():
        load(client, 1, program("jtag_controller"), 1, first=True, **SETTINGS)
        jtag.reset()
        codes = [jtag.dr(0xDEADBEEF, 32), jtag.ir(USER_IR), jtag.dr(0x15A5A3C3C9, 37), jtag.dr(0, 37)]
        jtag.ir(BYPASS_IR)
        codes.append(jtag.dr(0b1011001, 7))
        healthy(client, 1)
        return codes
    idcode, ir, old, user, bypass = await software()
    assert idcode == IDCODE, hex(idcode)
    assert ir == 0b00001 and old == 0x0F0F0F0F0F and user == 0x15A5A3C3C9, (ir, hex(old), hex(user))
    assert bypass == 0b0110010 and tap.user == 0 and tap.state == "idle"
    assert not pads.fights
    cocotb.log.info(f"measured ns: {tap.seen}")
    assert tap.seen["setup"] >= 50 and tap.seen["hold"] >= 50 and tap.seen["cycle"] >= 400


@cocotb.test(timeout_time=60, timeout_unit="ms")
async def mistakes_are_noticed(dut):
    pads, client = await boot(dut)
    tap, jtag = Tap(pads), Jtag(client)
    good = program("jtag_controller")

    @bridge
    def read(tag, text):
        load(client, 1, text, tag, first=tag == 1, **SETTINGS)
        jtag.reset()
        return jtag.dr(0, 32)
    # Never raising TMS leaves the TAP outside Shift-DR.
    assert await read(1, mutate(good, "PIN 8, 8, 8", "PIN 8, 0, 8")) != IDCODE
    # TDI swapped for TMS.
    assert await read(2, mutate(good, "JBIT 7, 0, tdi", "JBIT 6, 0, tdi")) != IDCODE
    # A device whose TDO is later than a half cycle allows.
    tap.delay = 300
    assert await read(3, good) != IDCODE
    tap.delay = 90
    assert await read(4, good) == IDCODE
