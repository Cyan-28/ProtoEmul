"""Clock-sampled execution model for the provisional pe_seq_proto interface.

The caller supplies the instruction, grants and runtime-busy observation. This
does not model the loader, FIFOs, timer, guard or physical UART. A cycle applies
reset before observation, then the rising edge, returning both observations.
"""
from dataclasses import dataclass


@dataclass(frozen=True)
class Inputs:
    instruction: int = 0
    reset_n: bool = True
    initialize: bool = False
    active_valid: bool = True
    enable: bool = True
    execution_allowed: bool = True
    safe_accept: bool = False
    pop_accept: bool = False
    pin_accept: bool = False
    launch_accept: bool = False
    runtime_active: bool = False
    pop_data: int = 0
    push_accept: bool = False
    input_ready: bool = True
    input_levels: int = 15
    receive_data: int = 0
    period: int = 32

    def __post_init__(self):
        for name, maximum in (("instruction", 65535), ("pop_data", 255), ("input_levels", 15),
                              ("receive_data", 0xFFFFFFFF), ("period", 65535)):
            value = getattr(self, name)
            if type(value) is not int or not 0 <= value <= maximum:
                raise ValueError(f"{name} must be an integer in 0..{maximum}")
        for name in ("reset_n", "initialize", "active_valid", "enable", "execution_allowed",
                     "safe_accept", "pop_accept", "pin_accept", "launch_accept", "runtime_active",
                     "push_accept", "input_ready"):
            if type(getattr(self, name)) is not bool:
                raise ValueError(f"{name} must be boolean")


def decode(word, depth):
    """Return an operation name and operand, or TRAP for any reserved encoding."""
    exact = {0x0000: "NOP", 0x2000: "SAFE", 0x3000: "POP", 0x8000: "WAIT",
             0xB000: "READRX", 0xC000: "PUSH", 0xC001: "TRYPUSH"}
    if word in exact:
        return exact[word], 0
    if 0x0800 <= word <= 0x087F:
        return "ODBIT", (word & 3, (word >> 2) & 31)
    if 0x1000 <= word <= 0x1FFF:
        return "PIN", word & 0xFFF
    if 0x4000 <= word <= 0x4FFF:
        return "MOVI", word - 0x4000
    if 0x5000 <= word <= 0x5FFF:
        return "ORI", word - 0x5000
    if 0x6000 <= word <= 0x601F:
        return "SHL", word - 0x6000
    if 0x7000 <= word <= 0x703F:
        return "XFER", word - 0x7000
    if 0x7040 <= word <= 0x707E and word % 2 == 0:
        return "PXFER", word - 0x7040
    if 0x9000 <= word < 0x9000 + depth:
        return "JMP", word - 0x9000
    if 0xA000 <= word <= 0xA03F:
        return "RXFER", word - 0xA000
    if 0xB100 <= word <= 0xB107:
        return "WAITPIN", (word & 3, (word >> 2) & 1)
    if 0xB108 <= word <= 0xB10B:
        return "SAMPLE", word & 3
    if 0xB110 <= word <= 0xB113:
        return "SAMPLESHIFT", word & 3
    if 0xB408 <= word <= 0xB7FF:
        return "QUALIFY", (word & 3, (word >> 2) & 1, (word >> 3) & 127)
    if 0xD000 <= word <= 0xD7FF and (word & 31) < depth:
        return "JBIT", ((word >> 6) & 31, (word >> 5) & 1, word & 31)
    if 0xE000 <= word <= 0xE01F:
        return "SHR", word - 0xE000
    if 0xF101 <= word <= 0xF1FF:
        return "SETLOOP", word - 0xF100
    if 0xF200 <= word < 0xF200 + depth:
        return "LOOP", word - 0xF200
    return "TRAP", 0


class Sequencer:
    def __init__(self, depth=16):
        if depth not in (16, 32):
            raise ValueError("depth must be 16 or 32")
        self.depth = depth
        self.reset()

    def reset(self):
        """Also usable to represent an asynchronous reset pulse between cycles."""
        self.pc = 0
        self.accumulator = 0
        self.loop_remaining = 0
        self.fault = False
        self.push_overflow = False
        self.qualify_ticks = 0
        self.qualify_periods = 0

    def observe(self, inputs):
        operation, operand = decode(inputs.instruction, self.depth)
        in_range = self.pc < self.depth
        live = (inputs.reset_n and inputs.active_valid and inputs.enable
                and not inputs.initialize and not self.fault)
        actionable = live and in_range and operation != "TRAP"
        accepted = {"SAFE": inputs.safe_accept, "POP": inputs.pop_accept,
                    "PIN": inputs.pin_accept, "ODBIT": inputs.pin_accept, "XFER": inputs.launch_accept, "RXFER": inputs.launch_accept, "PXFER": inputs.launch_accept,
                    "PUSH": inputs.push_accept, "WAIT": not inputs.runtime_active,
                    "READRX": not inputs.runtime_active, "SAMPLE": inputs.input_ready,
                    "SAMPLESHIFT": inputs.input_ready}.get(operation, True)
        if operation in ("WAITPIN", "QUALIFY"):
            accepted = inputs.input_ready and ((inputs.input_levels >> operand[0]) & 1) == operand[1]
            if operation == "QUALIFY":
                accepted = accepted and inputs.period != 0 and self.qualify_periods >= operand[2]
        bit_pin = 1 << (inputs.instruction & 3)
        is_odbit = operation == "ODBIT"
        return {"pc": self.pc, "address": self.pc if in_range else 0,
                "accumulator": self.accumulator, "fault": self.fault,
                "retire": actionable and inputs.execution_allowed and accepted,
                "safe": actionable and operation == "SAFE", "pop": actionable and operation == "POP",
                "pin": actionable and operation in ("PIN", "ODBIT"), "launch": actionable and operation in ("XFER", "RXFER", "PXFER"),
                "paired": inputs.instruction >> 12 == 7 and bool(inputs.instruction & 64),
                "push": actionable and operation in ("PUSH", "TRYPUSH"), "receive_only": inputs.instruction >> 12 == 10,
                "push_drop": actionable and inputs.execution_allowed and operation == "TRYPUSH" and not inputs.push_accept,
                "push_overflow": self.push_overflow,
                "mask": bit_pin if is_odbit else (inputs.instruction >> 8) & 15,
                "data": 0 if is_odbit else (inputs.instruction >> 4) & 15,
                "oe": (0 if (self.accumulator >> operand[1]) & 1 else bit_pin) if is_odbit else inputs.instruction & 15,
                "count": inputs.instruction & 63}

    def cycle(self, inputs):
        if not inputs.reset_n:
            self.reset()
        before = self.observe(inputs)
        operation, operand = decode(inputs.instruction, self.depth)
        qualifying = (inputs.reset_n and inputs.active_valid and inputs.enable and not inputs.initialize
                      and not self.fault and self.pc < self.depth and operation == "QUALIFY"
                      and inputs.input_ready and inputs.period != 0
                      and ((inputs.input_levels >> (inputs.instruction & 3)) & 1) == ((inputs.instruction >> 2) & 1))
        if not qualifying or before["retire"]:
            self.qualify_ticks = self.qualify_periods = 0
        elif self.qualify_periods < operand[2]:
            if self.qualify_ticks >= inputs.period - 1:
                self.qualify_ticks = 0
                self.qualify_periods += 1
            else:
                self.qualify_ticks += 1
        if inputs.initialize or not inputs.reset_n:
            self.reset()
        elif (inputs.active_valid and inputs.enable and inputs.execution_allowed and not self.fault
              and (self.pc >= self.depth or operation == "TRAP")):
            self.fault = True
        elif before["retire"]:
            if before["push_drop"]:
                self.push_overflow = True
            self.pc = operand if operation == "JMP" else self.pc + 1
            if operation == "JBIT" and ((self.accumulator >> operand[0]) & 1) == operand[1]:
                self.pc = operand[2]
            if operation == "POP":
                self.accumulator = inputs.pop_data
            elif operation == "MOVI":
                self.accumulator = operand
            elif operation == "ORI":
                self.accumulator |= operand
            elif operation == "SHL":
                self.accumulator = (self.accumulator << operand) & 0xFFFFFFFF
            elif operation == "SHR":
                self.accumulator >>= operand
            elif operation == "READRX":
                self.accumulator = inputs.receive_data
            elif operation == "SAMPLE":
                self.accumulator = (inputs.input_levels >> operand) & 1
            elif operation == "SAMPLESHIFT":
                self.accumulator = ((self.accumulator << 1) | ((inputs.input_levels >> operand) & 1)) & 0xFFFFFFFF
            elif operation == "SETLOOP":
                self.loop_remaining = operand
            elif operation == "LOOP":
                if self.loop_remaining > 1:
                    self.pc = operand
                self.loop_remaining = max(0, self.loop_remaining - 1)
        return before, self.observe(inputs)


# Explicit trace layout shared with the SV adapter; no RTL is parsed by the model.
INPUT_FIELDS = [("reset_n", 1), ("initialize", 1), ("active_valid", 1), ("enable", 1),
                ("execution_allowed", 1), ("safe_accept", 1), ("pop_accept", 1),
                ("pin_accept", 1), ("launch_accept", 1), ("runtime_active", 1),
                ("pop_data", 8), ("instruction", 16), ("push_accept", 1), ("input_ready", 1),
                ("input_levels", 4), ("receive_data", 32), ("period", 16)]
OUTPUT_FIELDS = [("pc", 6), ("address", 5), ("accumulator", 32), ("fault", 1),
                 ("retire", 1), ("safe", 1), ("pop", 1), ("pin", 1), ("launch", 1),
                 ("mask", 4), ("data", 4), ("oe", 4), ("count", 6), ("push", 1), ("receive_only", 1),
                 ("push_drop", 1), ("push_overflow", 1), ("paired", 1)]


def pack_fields(values, fields):
    result = 0
    for name, width in fields:
        value = int(values[name])
        if not 0 <= value < 1 << width:
            raise ValueError(f"trace field {name} does not fit {width} bits")
        result = (result << width) | value
    return result
