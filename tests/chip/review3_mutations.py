"""Plant faults in copies of the RTL and require the third review's tests to notice each one.

    python tests/chip/review3_mutations.py build/NEW_DIR [names...] [--rtl DIR]

--rtl names a copy with the findings of docs/review-findings-3.md repaired. Without it the
unplanted fault of finding 1 can be noticed first.
"""
from pathlib import Path
import argparse
import os
import shutil
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[2]
LIVE, SWAP, LATE = "live_channels", "swap_during_bursts", "late_bytes_and_ends"
HOST, SEQ, UNIT = "prototype/pe_spi_host.v", "prototype/pe_seq_proto.v", "pe_line_unit.v"

# Name, file, the only place with this text, its replacement, test, part of the expected message.
MUTATIONS = [
    ("write_overfills", HOST, "tx_count_i[ch*FW +: FW]} > {30'b0", "tx_count_i[ch*FW +: FW]} >= {30'b0", LIVE, "SPI seed="),
    ("read_empties_both", HOST, "if (opcode[3]) rx_pop_o[ch]=1;", "if (opcode[3]) rx_pop_o=3;", LIVE, "seed="),
    ("pops_can_be_undone", SEQ, "pop_tentative_o=(instruction_i==16'h3001)",
     "pop_tentative_o=(instruction_i==16'h3001 || instruction_i==16'h3002)", LIVE, "seed="),
    ("wait_ignores_timer", SEQ, "(level_match || !runtime_active_i)", "level_match", LIVE, "seed="),
    ("effect_keeps_safe", "pe_safe_drain.v", "|| accepted_effect || unsafe_i)", ")", LIVE, "seed="),
    ("stop_keeps_count", "pe_transfer_engine.v", ".stop_i(initialize_i || stop_q), .count_i(count_i)",
     ".stop_i(initialize_i), .count_i(count_i)", LIVE, "seed="),
    ("write_after_flush", HOST, "left_q<=flushed ? 2'd0 : byte_select", "left_q<=byte_select", SWAP, "SPI seed="),
    ("late_byte_kept", UNIT, "begin held_q <= 0; spoiled_q", "begin spoiled_q", LATE, "delays"),
    ("late_end_ignored", UNIT, "spoiled_q <= !ending_q;", "spoiled_q <= 1;", LATE, "delays"),
]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("out", type=Path, help="new directory under build/")
    parser.add_argument("names", nargs="*")
    parser.add_argument("--rtl", type=Path, default=ROOT / "src")
    args = parser.parse_intermixed_args()
    out, missed = args.out.resolve(), []
    assert out.is_relative_to(ROOT / "build") and not out.exists(), "OUT must be a new folder under build/"
    assert set(args.names) <= {row[0] for row in MUTATIONS}, "unknown name"
    for name, path, old, new, test, message in MUTATIONS:
        if args.names and name not in args.names:
            continue
        rtl = out / name / "rtl"
        shutil.copytree(args.rtl, rtl)
        text = (rtl / path).read_text(encoding="utf-8")
        assert text.count(old) == 1, f"{name}: found {text.count(old)} times"
        (rtl / path).write_text(text.replace(old, new), encoding="utf-8")
        run = subprocess.run([sys.executable, "-B", str(ROOT / "tests/chip/run.py"), str(out / name / "sim"),
                              "test_review3_random", test, str(rtl)], cwd=ROOT, text=True, capture_output=True,
                             env={"PE_REVIEW3_SEED": "11", **os.environ, "PE_REVIEW3_ROUNDS": "3"})
        lines = [line.strip() for line in run.stdout.splitlines() if "AssertionError" in line and message in line]
        if run.returncode != 1 or not lines:
            missed.append(name)
        print(f"{'noticed' if name not in missed else 'MISSED'} {name}: {lines[0][:150] if lines else run.stdout[-300:]}", flush=True)
    return bool(missed)


if __name__ == "__main__":
    sys.exit(main())
