"""python tests/queues/run.py OUT_DIR [FILTER [SRC_DIR]]"""
import os
from pathlib import Path
import sys

from cocotb_tools.runner import get_results, get_runner

ROOT = Path(__file__).resolve().parents[2]
out, only = Path(sys.argv[1]).resolve(), sys.argv[2] if len(sys.argv) > 2 and sys.argv[2] != "-" else None
rtl = Path(sys.argv[3]).resolve() if len(sys.argv) > 3 else ROOT / "src"
sys.path.insert(0, str(Path(__file__).parent))
local = ROOT / ".local-tools/iverilog/ucrt64/bin"
if os.name == "nt" and local.is_dir():
    os.environ["PATH"] = f"{local};C:/msys64/ucrt64/bin;" + os.environ["PATH"]
runner = get_runner("icarus")
runner.build(sources=[rtl / f for f in ("pe_queue_memory.v", "pe_queue_front.v", "pe_long_queues.v")]
             + [Path(__file__).parent / "tb_long_queues.v"],
             hdl_toplevel="tb_long_queues", build_dir=out, always=True, build_args=["-g2012"],
             timescale=("1ns", "1ps"))
count, failed = get_results(runner.test(hdl_toplevel="tb_long_queues", test_module="test_long_queues", build_dir=out,
                                        test_dir=out, test_filter=only))
print(f"{'PASS' if count and not failed else 'FAIL'} long queues: {count} tests, {failed} failed")
sys.exit(0 if count and not failed else 1)
