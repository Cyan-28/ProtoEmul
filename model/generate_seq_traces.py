"""Generate reproducible sequencer interface traces from the software model."""
import argparse
from collections import Counter
from dataclasses import asdict
import hashlib
import json
from pathlib import Path
import random

from seq_proto import Inputs, Sequencer, decode, pack_fields, INPUT_FIELDS, OUTPUT_FIELDS

SEEDS = (0x1A2B, 0x5EED42, 0xC0FFEE)
STEPS = 8192


def directed(depth):
    loop_checks=[Inputs(reset_n=False), Inputs(instruction=0xF1FF),
                 Inputs(instruction=0x3000,pop_accept=True,pop_data=0xA5)]
    for _ in range(255):
        loop_checks.extend([Inputs(instruction=0xF202,execution_allowed=False),
                            Inputs(instruction=0xF202,enable=False),
                            Inputs(instruction=0xF202,active_valid=False),
                            Inputs(instruction=0xF202)])
    loop_checks.extend([Inputs(instruction=0xF200),Inputs(instruction=0xF200),Inputs(instruction=0xF1FE),
                       Inputs(instruction=0xF102),Inputs(instruction=0xF200),
                       Inputs(initialize=True,enable=False,execution_allowed=False),
                       Inputs(instruction=0xF200),Inputs(reset_n=False)])
    pin_checks=[]
    for pin in range(4):
        for bit in range(32):
            for value in (0,1<<bit):
                word=0x0800|(bit<<2)|pin
                pin_checks.extend([Inputs(reset_n=False),Inputs(instruction=0xB000,receive_data=value),
                    Inputs(instruction=word,pin_accept=True,execution_allowed=False),
                    Inputs(instruction=word),Inputs(instruction=word,pin_accept=True)])
    sample_checks=[]
    for pin in range(4):
        for levels in range(16):
            sample_checks.extend([Inputs(reset_n=False),Inputs(instruction=0x4FFF),
                Inputs(instruction=0xB108+pin,input_levels=levels,input_ready=False),
                Inputs(instruction=0xB108+pin,input_levels=levels,execution_allowed=False),
                Inputs(instruction=0xB108+pin,input_levels=levels,enable=False),
                Inputs(instruction=0xB108+pin,input_levels=levels,active_valid=False),
                Inputs(instruction=0xB108+pin,input_levels=levels,runtime_active=True)])
    shift_checks=[]
    for pin in range(4):
        for levels in range(16):
            shift_checks.extend([Inputs(reset_n=False),Inputs(instruction=0xB000,receive_data=0xA55A3CC3),
                Inputs(instruction=0xB110+pin,input_levels=levels,input_ready=False),
                Inputs(instruction=0xB110+pin,input_levels=levels,execution_allowed=False),
                Inputs(instruction=0xB110+pin,input_levels=levels,enable=False),
                Inputs(instruction=0xB110+pin,input_levels=levels,active_valid=False),
                Inputs(instruction=0xB110+pin,input_levels=levels,runtime_active=True)])
    return pin_checks + sample_checks + shift_checks + loop_checks + [
        Inputs(reset_n=False),
        Inputs(instruction=0x4FFF), Inputs(instruction=0x601F), Inputs(instruction=0x6001),
        Inputs(instruction=0x3000), Inputs(instruction=0x3000, pop_accept=True, pop_data=0xA5),
        Inputs(instruction=0x6001), Inputs(instruction=0x5200),
        Inputs(instruction=0x4000, enable=False), Inputs(instruction=0x4000, execution_allowed=False),
        Inputs(instruction=0x2000, safe_accept=True, execution_allowed=False),
        Inputs(instruction=0x700A), Inputs(instruction=0x700A, launch_accept=True),
        Inputs(instruction=0x8000, runtime_active=True), Inputs(instruction=0x8000),
        Inputs(instruction=0x1111, pin_accept=True, active_valid=False),
        Inputs(instruction=0x9000 + depth - 1), Inputs(),
        Inputs(instruction=0x1111, pin_accept=True), Inputs(),
        Inputs(initialize=True, enable=False, execution_allowed=False, active_valid=False),
        Inputs(instruction=0xF000, execution_allowed=False), Inputs(instruction=0xF000),
        Inputs(instruction=0x4001), Inputs(reset_n=False),
        Inputs(instruction=0xB40C, period=2), Inputs(instruction=0xB40C, period=2),
        Inputs(instruction=0xB40C, period=2),
        Inputs(instruction=0xB104), Inputs(instruction=0xA00A, launch_accept=True),
        Inputs(instruction=0xB000, receive_data=0x8000), Inputs(instruction=0xE007),
        Inputs(instruction=0xD3E9), Inputs(instruction=0xC000, push_accept=True),
        Inputs(reset_n=False),
    ]


def random_input(rng, model):
    words = (0, 0x0800 | rng.randrange(128), 0x1000 | rng.randrange(4096), 0x2000, 0x3000,
             0x4000 | rng.randrange(4096), 0x5000 | rng.randrange(4096),
             0x6000 | rng.randrange(32), 0x7000 | rng.randrange(64), 0x7040 | (rng.randrange(32)<<1),
             0x8000, 0x9000 | rng.randrange(model.depth), 0xA000 | rng.randrange(64),
             0xB000, 0xB108 | rng.randrange(4), 0xB110 | rng.randrange(4), 0xB100 | rng.randrange(8), 0xB400 | (rng.randrange(1,128)<<3) | rng.randrange(8),
             0xC000, 0xC001, 0xD000 | (rng.randrange(64)<<5) | rng.randrange(model.depth),
             0xE000 | rng.randrange(32), 0xF100 | rng.randrange(1,256),
             0xF200 | rng.randrange(model.depth), rng.randrange(65536))
    return Inputs(instruction=rng.choice(words), reset_n=rng.random() >= .01,
        initialize=rng.random() < (.4 if model.fault else .03),
        active_valid=rng.random() >= .1, enable=rng.random() >= .15,
        execution_allowed=rng.random() >= .2,
        safe_accept=rng.random() < .75, pop_accept=rng.random() < .75,
        pin_accept=rng.random() < .75, launch_accept=rng.random() < .75,
        runtime_active=rng.random() < .5, pop_data=rng.randrange(256), push_accept=rng.random()<.75,
        input_ready=rng.random()<.9, input_levels=rng.randrange(16), receive_data=rng.getrandbits(32))


def generate(folder, depth, seed):
    rng = random.Random(seed)
    model = Sequencer(depth)
    prefix = directed(depth)
    rows = [(depth << 32) | STEPS]
    coverage = Counter()
    for cycle in range(STEPS):
        inputs = prefix[cycle] if cycle < len(prefix) else random_input(rng, model)
        before, after = model.cycle(inputs)
        operation = decode(inputs.instruction, depth)[0]
        if before["retire"]:
            coverage["retired_" + operation] += 1
        if not inputs.reset_n:
            coverage["reset"] += 1
        if inputs.initialize:
            coverage["initialize"] += 1
        if not before["fault"] and after["fault"]:
            coverage["new_trap"] += 1
        if before["pc"] >= depth:
            coverage["pc_outside_bank"] += 1
        if any(before[name] for name in ("safe", "pop", "pin", "launch", "push")) and not before["retire"]:
            coverage["offered_but_stalled"] += 1
        if not inputs.execution_allowed:
            coverage["grant_veto"] += 1
        if not inputs.enable:
            coverage["disabled"] += 1
        rows.extend([pack_fields(asdict(inputs), INPUT_FIELDS),
                     pack_fields(before, OUTPUT_FIELDS), pack_fields(after, OUTPUT_FIELDS)])
    for required in ("NOP", "PIN", "SAFE", "POP", "MOVI", "ORI", "SHL", "XFER", "WAIT", "JMP",
                     "RXFER", "READRX", "WAITPIN", "QUALIFY", "PUSH", "TRYPUSH", "JBIT", "SHR", "PXFER", "SETLOOP", "LOOP", "ODBIT", "SAMPLE", "SAMPLESHIFT"):
        if coverage["retired_" + required] == 0:
            raise RuntimeError(f"vacuous trace: no {required} retirement")
    for required in ("reset", "initialize", "new_trap", "pc_outside_bank", "offered_but_stalled", "grant_veto", "disabled"):
        if coverage[required] == 0:
            raise RuntimeError(f"vacuous trace: no {required}")
    stem = f"{depth}_{seed:06x}"
    text = "".join(f"{row:024x}\n" for row in rows)
    # Hash and write identical bytes on Windows as well as Unix.
    trace_bytes = text.encode("ascii")
    (folder / (stem + ".mem")).write_bytes(trace_bytes)
    report = {"schema": 8, "depth": depth, "seed": seed, "steps": STEPS,
              "trace_sha256": hashlib.sha256(trace_bytes).hexdigest(),
              "model_sha256": hashlib.sha256(Path(__file__).with_name("seq_proto.py").read_bytes()).hexdigest(),
              "coverage": dict(sorted(coverage.items()))}
    (folder / (stem + ".json")).write_text(json.dumps(report, indent=2) + "\n", encoding="utf-8")
    print(f"Generated {stem}: {STEPS} cycles, all twenty-four operations retired")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--out-dir", type=Path, required=True)
    args = parser.parse_args()
    args.out_dir.mkdir(parents=True, exist_ok=True)
    for depth in (16, 32):
        for seed in SEEDS:
            generate(args.out_dir, depth, seed)
