"""Each planted bug must fail the chip tests: python tests/chip/mutate.py OUT_DIR [NAME...]"""
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
import shutil
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[2]
OUT = Path(sys.argv[1]).resolve()
USB, OWN = ("test_usb", "side=exact"), ("test_usb", "own_packet")
ETH = ("test_ethernet", "-")
MUTANTS = {
    "rewind_does_nothing": (USB, "pe_packet_fifo.v", "if (pop_rewind_i) read_q <= kept_q;", "if (1'b0) read_q <= kept_q;"),
    "tentative_pop_frees_space": (USB, "pe_packet_fifo.v", "(pop_accept_o && !pop_tentative_i)", "pop_accept_o"),
    "tentative_push_visible": (USB, "pe_packet_fifo.v", "(push_accept_o && !push_tentative_i)", "push_accept_o"),
    "drop_does_nothing": (USB, "pe_packet_fifo.v", "if (push_drop_i) write_q <= shown_q;", "if (1'b0) write_q <= shown_q;"),
    "packet_seen_one_byte_early": (USB, "pe_channel_queues.v", "tx_unread} > {1'b0, tx_head}", "tx_unread} >= {1'b0, tx_head}"),
    "overflow_not_flagged": (USB, "pe_channel_queues.v", "program_rx_push_i && program_running_i", "program_rx_push_i && program_allow_i"),
    "hears_own_packet": (OWN, "pe_line_unit.v", ".enable_i(run_q && !busy_o)", ".enable_i(run_q)"),
    "damage_reported_good": (USB, "pe_line_unit.v", "assign good_o = run_q && done_q && ok_q", "assign good_o = run_q && done_q"),
    "reset_never_reported": (USB, "pe_line_unit.v", "if (low_q[4]) long_low_o <= 1;", "if (1'b0) long_low_o <= 1;"),
    "crc_on_every_packet": (USB, "pe_line_unit.v", "ending_crc_q ? crc_bits : 6'd0", "crc_bits"),
    "match_ignores_high_byte": (USB, "prototype/pe_seq_proto.v", "accumulator_q[15:0]==match_i[15:0]", "accumulator_q[7:0]==match_i[7:0]"),
    "swap_during_packet": (ETH, "prototype/pe_seq_proto.v", "is_safe && !(EXTENDED!=0 && line_busy_i)", "is_safe"),
    "put_overwrites_waiting_byte": (ETH, "pe_line_unit.v", "!ending_q && (!held_q || tx_take)", "!ending_q"),
    "setloopa_off_by_one": (USB, "prototype/pe_seq_proto.v", "loop_remaining_q<=accumulator_q[7:0]", "loop_remaining_q<=accumulator_q[7:0]+1'b1"),
}


def attempt(item):
    name, ((module, only), file, old, new) = item
    rtl = OUT / name / "src"
    shutil.copytree(ROOT / "src", rtl)
    text = (rtl / file).read_text(encoding="utf-8")
    assert text.count(old) == 1, f"{name}: pattern found {text.count(old)} times"
    (rtl / file).write_text(text.replace(old, new), encoding="utf-8")
    run = subprocess.run([sys.executable, "-B", str(ROOT / "tests/chip/run.py"), str(OUT / name / "sim"), module, only, str(rtl)],
                         capture_output=True, text=True, timeout=900)
    # Only a test verdict counts; a build or tool error is not a detection.
    if f"FAIL {module}:" in run.stdout:
        return name, "detected"
    return name, "SURVIVED" if f"PASS {module}:" in run.stdout else "TOOL ERROR"


chosen = {n: m for n, m in MUTANTS.items() if len(sys.argv) < 3 or n in sys.argv[2:]}
with ThreadPoolExecutor(5) as pool:
    results = list(pool.map(attempt, chosen.items()))
for name, verdict in results:
    print(f"{verdict:10} {name}")
bad = [name for name, verdict in results if verdict != "detected"]
print(f"{'FAIL' if bad else 'PASS'} chip mutants: {len(results) - len(bad)}/{len(results)} detected")
sys.exit(bool(bad))
