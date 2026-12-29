"""Mistakes planted in the LIN programs, and the test that must notice each: python tests/chip/lin_mutations.py [NAME...]"""
import json
import os
from pathlib import Path
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[2]
R, C = "lin_responder", "lin_commander"
FAULTS = {
    "short_break_taken": ("ignores", R, "RXFER 11 ", "RXFER 9 "),
    "sync_unchecked": ("ignores", R, "SKEQ 0x55", "SKNE 0x00"),
    "takes_any_frame": ("ignores", R, "JNOT MATCH1, fail", "NOP"),
    "miscounts_bits": ("answers/lengths=short", R, "JBIT 8, 1, bit", "NOP"),
    "low_sample_late": ("clock_error/error=-0.02", R, "RXFER 10                ; start", "RXFER 11 ; start"),
    "stop_bit_unchecked": ("cut_off/pause=0", R, "JBIT 8, 0, lost", "NOP"),
    "break_in_frame_missed": ("cut_off/pause=0", R, "RXFER 2                 ; a byte", "RXFER 11 ; a byte"),
    "part_frames_kept": ("cut_off/pause=70", R, "lost:   DROPRX", "lost:   KEEPRX"),
    "late_host_unchecked": ("host_late", R, "JNOT RXEMPTY, lost", "NOP"),
    "no_readback": ("collision", R, "JPIN 0, 0, clash", "NOP"),
    "answer_thrown_away": ("collision", R, "clash:  REWIND", "clash:  KEEPTX"),
    "safe_inside_frame": ("swap/kind=foreign", R, "RXFER 40 ", "RXFER 1 "),
    "commander_break_short": ("commander_sends", C, "RXFER 14 ", "RXFER 12 "),
    "commander_no_delimiter": ("commander_sends", C, "RXFER 2 ", "RXFER 1 "),
    "commander_safe_early": ("commander_swap", C, "byte:   POP", "byte:   SAFE\n        POP"),
}
missed = []
for name in sys.argv[1:] or FAULTS:
    test, *fault = FAULTS[name]
    run = subprocess.run([sys.executable, "tests/chip/run.py", f"out/lin-{name}", "test_lin", test + "$"], cwd=ROOT,
                         env=dict(os.environ, LIN_FAULT=json.dumps(fault)), capture_output=True, text=True, errors="replace")
    why = [line.strip() for line in run.stdout.splitlines() if "Error:" in line or "Error (" in line]
    ran = "FAIL test_lin: 1 tests, 1 failed" in run.stdout
    noticed = run.returncode and ran and why
    print(("noticed " if noticed else "MISSED  ") + f"{name} by {test}: {why[0][:160] if why else run.stdout[-200:]}", flush=True)
    missed += [] if noticed else [name]
print("PASS every mistake was noticed" if not missed else f"FAIL missed: {missed}")
sys.exit(bool(missed))
