"""Build and run the line engine tests: python tests/line/run.py OUT_DIR [RTL_DIR [TEST_MODULE]]"""
import os
from pathlib import Path
import sys

from cocotb_tools.runner import get_results, get_runner

ROOT = Path(__file__).resolve().parents[2]
out = Path(sys.argv[1]).resolve()
rtl = Path(sys.argv[2]).resolve() if len(sys.argv) > 2 else ROOT / "src"
sys.path.insert(0, str(ROOT / "tests/line"))
local = ROOT / ".local-tools/iverilog/ucrt64/bin"
if os.name == "nt" and local.is_dir():
    os.environ["PATH"] = f"{local};C:/msys64/ucrt64/bin;" + os.environ["PATH"]
total = bad = 0
for top, test, parts in (("tb_line", "test_line", ("pe_line_tx", "pe_line_rx")),
                         ("tb_unit", "test_manchester", ("pe_line_tx", "pe_line_rx", "pe_manchester_rx", "pe_line_unit",
                                                         "pe_input_sync"))):
    if len(sys.argv) > 3 and sys.argv[3] != test:
        continue
    runner = get_runner("icarus")
    runner.build(sources=[rtl / f"{part}.v" for part in parts] + [ROOT / f"tests/line/{top}.v"],
                 hdl_toplevel=top, build_dir=out / top, always=True, build_args=["-g2012", "-Wall"])
    results = runner.test(hdl_toplevel=top, test_module=test, build_dir=out / top, test_dir=out / top)
    count, failed = get_results(results)
    total, bad = total + count, bad + failed + (count == 0)
print(f"{'PASS' if total and not bad else 'FAIL'} line engine: {total} tests, {bad} failed")
sys.exit(0 if total and not bad else 1)
