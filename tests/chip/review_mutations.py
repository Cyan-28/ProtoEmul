"""Plant faults in isolated RTL copies and require the expected oracle failure.

Run with the same Python and simulator PATH as tests/chip/run.py.
"""
from pathlib import Path
import argparse
import shutil
import subprocess
import sys
import xml.etree.ElementTree as ET


ROOT = Path(__file__).resolve().parents[2]
CORE = "whole_chip_random"
WIRE = "random_packet_wire"

# Name, file, unique old/new fragments, test and intended assertion.
MUTATIONS = [
    ("pin_data", "prototype/pe_seq_proto.v",
     "4'b0 : instruction_i[7:4]", "4'b0 : (instruction_i[7:4] ^ 4'h8)", CORE, "pins seed="),
    ("timer_first_delay", "pe_transfer_engine.v",
     ".first_delay_i(first_delay_i)", ".first_delay_i(16'd1)", CORE, "pins seed="),
    ("tentative_rx_visible", "pe_channel_queues.v",
     ".push_tentative_i(program_rx_tentative_i)", ".push_tentative_i(1'b0)", CORE, "SPI seed="),
    ("illegal_no_fault", "prototype/pe_seq_proto.v",
     "&& !legal) fault_q<=1;", "&& !legal) fault_q<=0;", CORE, "SPI seed="),
    ("inverted_crc", "pe_line_tx.v",
     "crc_bit_i ^ crc_invert_i", "crc_bit_i ^ !crc_invert_i", WIRE, "packet pin sample"),
]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("out", type=Path, help="new directory inside the review worktree's build directory")
    parser.add_argument("mutations", nargs="*", choices=None, help="run only these named mutations")
    args = parser.parse_args()
    selected = set(args.mutations)
    unknown = selected - {name for name, *_ in MUTATIONS}
    if unknown:
        parser.error(f"unknown mutations {sorted(unknown)}")
    out = args.out.resolve()
    if not out.is_relative_to(ROOT / "build") or out == ROOT / "build":
        parser.error("output must be a new subdirectory of build")
    out.mkdir(parents=True, exist_ok=False)
    failed = []
    for name, path, old, new, test, signature in MUTATIONS:
        if selected and name not in selected:
            continue
        scratch = out / name
        rtl = scratch / "rtl"
        shutil.copytree(ROOT / "src", rtl)
        target = rtl / path
        source = target.read_text(encoding="utf-8")
        if source.count(old) != 1:
            raise RuntimeError(f"{name}: mutation site is no longer unique")
        target.write_text(source.replace(old, new), encoding="utf-8")

        cmd = [sys.executable, "-B", str(ROOT / "tests/chip/run.py"), str(scratch / "sim"),
               "test_random", test, str(rtl)]
        log = scratch / "run.log"
        with log.open("w", encoding="utf-8") as stream:
            run = subprocess.run(cmd, stdout=stream, stderr=subprocess.STDOUT, cwd=ROOT, check=False)
        xml = scratch / "sim/results.xml"
        cases = list(ET.parse(xml).iter("testcase")) if xml.is_file() else []
        failures = [case.find("failure") for case in cases if case.get("name") == test]
        message = log.read_text(encoding="utf-8", errors="replace")
        if run.returncode == 1 and len(failures) == 1 and failures[0] is not None and signature in message:
            print(f"CAUGHT {name}: {next(line.strip() for line in message.splitlines() if signature in line and 'AssertionError' in line)}",
                  flush=True)
        else:
            failed.append(name)
            print(f"UNVERIFIED {name}: exit={run.returncode}; inspect {log.relative_to(ROOT)}", flush=True)
    return bool(failed)


if __name__ == "__main__":
    sys.exit(main())
