"""Chip-pin tests of the extended core: python tests/chip/run.py OUT_DIR MODULE [FILTER [SRC_DIR]]"""
import os
from pathlib import Path
import re
import sys

from cocotb_tools.runner import get_results, get_runner

ROOT = Path(__file__).resolve().parents[2]
out, module = Path(sys.argv[1]).resolve(), sys.argv[2]
only = sys.argv[3] if len(sys.argv) > 3 and sys.argv[3] != "-" else None
rtl = Path(sys.argv[4]).resolve() if len(sys.argv) > 4 else ROOT / "src"
sys.path.insert(0, str(ROOT / "tests/chip"))
local = ROOT / ".local-tools/iverilog/ucrt64/bin"
if os.name == "nt" and local.is_dir():
    os.environ["PATH"] = f"{local};C:/msys64/ucrt64/bin;" + os.environ["PATH"]
files = re.findall(r'^    - "(.+?\.v)"$', (ROOT / "info.yaml").read_text(encoding="utf-8"), re.M)
runner = get_runner("icarus")
runner.build(sources=[rtl / f for f in files] + [ROOT / "test/tb.v"], hdl_toplevel="tb", build_dir=out,
             always=True, build_args=["-g2012", "-DPE_SIM_FLOP_STORE"], timescale=("1ns", "1ps"))
results = runner.test(hdl_toplevel="tb", test_module=module, build_dir=out, test_dir=out, test_filter=only,
                      extra_env={"PYTHONDONTWRITEBYTECODE": "1"})
count, failed = get_results(results)
print(f"{'PASS' if count and not failed else 'FAIL'} {module}: {count} tests, {failed} failed")
sys.exit(0 if count and not failed else 1)
