"""Plant faults in copies of the RTL and require test_line_random.py to notice each one.

    python tests/chip/line_mutations.py build/NEW_DIR [names...] [--rtl DIR]
"""
from pathlib import Path
import argparse
import os
import shutil
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[2]
SEND, RECEIVE, RETRY = "random_sending", "random_receiving", "random_retries"
APART = "one_stops"             # in test_engine_isolation; the others are in test_line_random
UNIT, FIFO, QUEUES, TOP = ("pe_line_unit.v", "pe_packet_fifo.v", "pe_channel_queues.v",
                           "prototype/pe_programmable_proto.v")

# Name, file, the only place with this text, its replacement, test, part of the expected message.
MUTATIONS = [
    ("rewind_ignored", FIFO, "if (pop_rewind_i) read_q <= kept_q;", "if (1'b0) read_q <= kept_q;", RETRY, "expected"),
    ("popt_frees_space", FIFO, "used_o = write_q - kept_q", "used_o = write_q - read_q", RETRY, "lost its space"),
    ("swap_keeps_popt", QUEUES, "program_tx_rewind_i || activation_consumed_o", "program_tx_rewind_i", RETRY, "seed"),
    ("drop_ignored", FIFO, "if (push_drop_i) write_q <= shown_q;", "if (1'b0) write_q <= shown_q;", RECEIVE, ""),
    ("swap_keeps_pusht", QUEUES, ".push_drop_i(program_rx_drop_i || activation_consumed_o)",
     ".push_drop_i(program_rx_drop_i)", RECEIVE, ""),
    ("full_queue_not_noticed", QUEUES, "assign rx_lost_o = lost_q;", "assign rx_lost_o = 1'b0;", RECEIVE, ""),
    ("bad_packet_good", UNIT, "ok_q <= rx_ok;", "ok_q <= 1'b1;", RECEIVE, "packet accepted"),
    ("clear_tx_hits_rx", QUEUES, ".flush_i(flush_applied_o[1]),\n            .push_i(program_rx_push_i && program_allow_i), .push_tentative_i",
     ".flush_i(flush_applied_o[1] || host_tx_clear_i),\n            .push_i(program_rx_push_i && program_allow_i), .push_tentative_i", RECEIVE, ""),
    ("tail_after_gap", UNIT, "!spoiled_q && !tx_underrun", "!tx_underrun", SEND, ""),
    ("swap_during_packet", "pe_channel.v", ".quiescent_i(quiescent && !line_busy_i)", ".quiescent_i(quiescent)", SEND, "swap"),
    ("reset_keeps_packet", UNIT, "enabled_q && channel_live_i", "enabled_q", APART, "still driven"),
    ("switch_off_ignored", UNIT, "enabled_q && channel_live_i", "channel_live_i", APART, "still driven"),
    ("settings_reach_peer", TOP, "line_config_i && command_channel_i==g", "line_config_i", APART, ""),
    ("start_stalls_peer", TOP, ".enable_i(execution_enable_i[g])", ".enable_i(execution_enable_i[g] && !initialize_o[1-g])",
     SEND, "timing moved"),
]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("out", type=Path, help="new directory under build/")
    parser.add_argument("names", nargs="*")
    parser.add_argument("--rtl", type=Path, default=ROOT / "src")
    args = parser.parse_args()
    out = args.out.resolve()
    if not out.is_relative_to(ROOT / "build") or out.exists():
        parser.error("the output must be a new directory under build")
    if set(args.names) - {m[0] for m in MUTATIONS}:
        parser.error("unknown mutation")
    missed = []
    for name, path, old, new, test, message in MUTATIONS:
        if args.names and name not in args.names:
            continue
        rtl = out / name / "rtl"
        shutil.copytree(args.rtl, rtl)
        source = (rtl / path).read_text(encoding="utf-8")
        if source.count(old) != 1:
            raise RuntimeError(f"{name}: expected one place to change, found {source.count(old)}")
        (rtl / path).write_text(source.replace(old, new), encoding="utf-8")
        log = out / name / "run.log"
        with log.open("w", encoding="utf-8") as stream:
            run = subprocess.run([sys.executable, "-B", str(ROOT / "tests/chip/run.py"), str(out / name / "sim"),
                                  "test_engine_isolation" if test == APART else "test_line_random", test, str(rtl)], stdout=stream, stderr=subprocess.STDOUT, cwd=ROOT,
                                 env={"PE_RANDOM_ROUNDS": "6", **os.environ}, check=False)
        errors = [line.strip() for line in log.read_text(encoding="utf-8", errors="replace").splitlines()
                  if "AssertionError: " in line]
        caught = run.returncode == 1 and errors and message in errors[-1]
        if not caught:
            missed.append(name)
        print(f"{'CAUGHT' if caught else 'MISSED'} {name}: {errors[-1][:200] if errors else log}", flush=True)
    return bool(missed)


if __name__ == "__main__":
    sys.exit(main())
