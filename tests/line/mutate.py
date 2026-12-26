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
    "tx_crc_not_inverted": ("pe_line_tx.v", "(crc_q[0] ^ crc_invert_i)", "crc_q[0]"),
    "tx_skip_ignored": ("pe_line_tx.v", "wire crc_skip_now = (skip_q != 0);", "wire crc_skip_now = 1'b0;"),
    "tx_manchester_inverted": ("pe_line_tx.v", "(manchester ? !next_bit : next_bit)", "next_bit"),
    "tx_underrun_silent": ("pe_line_tx.v", "if (need_byte && !end_i) underrun_o <= 1;", ""),
    "tx_stale_crc": ("pe_line_tx.v", "crc_q <= crc_init_i;", ""),
    "rx_no_recentre": ("pe_line_rx.v", "phase_q <= moved ? {1'b1, {(NCO_WIDTH-1){1'b0}}} : ", "phase_q <= "),
    "rx_ignores_stuff_error": ("pe_line_rx.v", "if (value) stuff_error_q <= 1;", ""),
    "rx_ignores_crc": ("pe_line_rx.v", " && crc_q == crc_residue_i", ""),
    "rx_early_sync": ("pe_line_rx.v", " && seen_q >= 7", ""),
}


def attempt(item):
    name, (file, old, new) = item
    rtl = OUT / name / "rtl"
    rtl.mkdir(parents=True)
    for source in ("pe_line_tx.v", "pe_line_rx.v"):
        shutil.copy(ROOT / "src" / source, rtl)
    text = (rtl / file).read_text(encoding="utf-8")
    assert text.count(old) == 1, f"{name}: pattern found {text.count(old)} times"
    (rtl / file).write_text(text.replace(old, new), encoding="utf-8")
    run = subprocess.run([sys.executable, "-B", str(ROOT / "tests/line/run.py"), str(OUT / name / "sim"), str(rtl)],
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
