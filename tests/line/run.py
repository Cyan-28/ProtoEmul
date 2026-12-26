"""Build and run the line engine tests: python tests/line/run.py OUT_DIR [RTL_DIR]"""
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
runner = get_runner("icarus")
runner.build(sources=[rtl / "pe_line_tx.v", rtl / "pe_line_rx.v", ROOT / "tests/line/tb_line.v"],
             hdl_toplevel="tb_line", build_dir=out, always=True, build_args=["-g2012", "-Wall"])
results = runner.test(hdl_toplevel="tb_line", test_module="test_line", build_dir=out, test_dir=out)
count, failed = get_results(results)
print(f"{'PASS' if count and not failed else 'FAIL'} line engine: {count} tests, {failed} failed")
sys.exit(0 if count and not failed else 1)
