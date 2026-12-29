"""Each planted bug must fail the line tests: python tests/line/mutate.py OUT_DIR"""
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
import shutil
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[2]
OUT = Path(sys.argv[1]).resolve()
MUTANTS = {
    "tx_stuff_off_by_one": ("pe_line_tx.v", "(ones_q == stuff_i)", "(ones_q == stuff_i + 1'b1)"),
    "tx_crc_not_inverted": ("pe_line_tx.v", "(crc_bit_i ^ crc_invert_i)", "crc_bit_i"),
    "tx_skip_ignored": ("pe_line_tx.v", "wire crc_skip_now = (skip_q != 0);", "wire crc_skip_now = 1'b0;"),
    "tx_manchester_inverted": ("pe_line_tx.v", "(manchester ? !next_bit : next_bit)", "next_bit"),
    "tx_underrun_silent": ("pe_line_tx.v", "if (need_byte && !end_i) underrun_o <= 1;", ""),
    "tx_stale_crc": ("pe_line_tx.v", "assign crc_load_o = enable_i && starting;", "assign crc_load_o = 1'b0;"),
    "rx_no_recentre": ("pe_line_rx.v", "phase_q <= moved ? after_edge : ", "phase_q <= "),
    "rx_ignores_stuff_error": ("pe_line_rx.v", "if (value) stuff_error_q <= 1;", ""),
    "rx_ignores_crc": ("pe_line_rx.v", "count_q == 0 && crc_ok) ||", "count_q == 0) ||"),
    "rx_early_sync": ("pe_line_rx.v", " && seen_q >= 7", ""),
    "rx_extra_bit_refused": ("pe_line_rx.v", "(manchester_i && count_q == 1 && whole_ok_q)", "1'b0"),
    "rx_extra_bit_unchecked": ("pe_line_rx.v", "whole_ok_q <= count_q == 0 && crc_ok;", "whole_ok_q <= count_q == 0;"),
    "manchester_never_nudged": ("pe_manchester_rx.v", "(lock_q < SET) ? 2'd2 : 2'd1", "(lock_q < SET) ? 2'd2 : 2'd0"),
    "manchester_one_sample": ("pe_manchester_rx.v", "at_first ? first_q : second_q", "first_q"),
    "manchester_never_ends": ("pe_manchester_rx.v", "if (moved_before) begin", "if (1'b1) begin"),
}


def attempt(item):
    name, (file, old, new) = item
    rtl = OUT / name / "rtl"
    rtl.mkdir(parents=True)
    for source in ("line_tx", "line_rx", "manchester_rx", "line_unit", "input_sync"):
        shutil.copy(ROOT / f"src/pe_{source}.v", rtl)
    text = (rtl / file).read_text(encoding="utf-8")
    assert text.count(old) == 1, f"{name}: pattern found {text.count(old)} times"
    (rtl / file).write_text(text.replace(old, new), encoding="utf-8")
    run = subprocess.run([sys.executable, "-B", str(ROOT / "tests/line/run.py"), str(OUT / name / "sim"), str(rtl),
                          "test_manchester" if name.startswith("manchester") or "extra_bit" in name else "test_line"],
                         capture_output=True, text=True, timeout=300)
    # Only a test verdict counts; a build or tool error is not a detection.
    if "FAIL line engine:" in run.stdout:
        return name, "detected"
    return name, "SURVIVED" if "PASS line engine:" in run.stdout else "TOOL ERROR"


with ThreadPoolExecutor(3) as pool:
    results = list(pool.map(attempt, MUTANTS.items()))
for name, verdict in results:
    print(f"{verdict:10} {name}")
bad = [name for name, verdict in results if verdict != "detected"]
print(f"{'FAIL' if bad else 'PASS'} line mutants: {len(results) - len(bad)}/{len(results)} detected")
sys.exit(bool(bad))
