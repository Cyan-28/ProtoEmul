"""Build docs/try-it.html, a page that runs the chip: python tools/build_demo.py [--page]

It needs yosys, and pip install ziglang. --page only repeats the last step, putting the parts together.
"""
import base64
import hashlib
import json
from pathlib import Path
import os
import re
import shutil
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "tools/host"))
import line_config
OUT = ROOT / "build/demo"
TOP = "tt_um_hsyad_protocol_emulator"


def sources():
    return [ROOT / "src" / f for f in re.findall(r'^    - "(.+?\.v)"$', (ROOT / "info.yaml").read_text(encoding="utf-8"), re.M)]


def fingerprint():
    """Of the Verilog in the page. demo/test_demo.mjs compares it, to catch a page older than the chip."""
    text = "".join(f.read_text(encoding="utf-8") for f in sources())
    return hashlib.sha256(text.encode()).hexdigest()[:16]


def compile_chip():
    yosys = shutil.which("yosys.exe") or shutil.which("yosys")
    files = " ".join(f.relative_to(ROOT).as_posix() for f in sources())
    script = (f"read_verilog -sv -DPE_SIM_FLOP_STORE {files}; hierarchy -top {TOP}; proc; flatten; opt_clean; "
              "write_cxxrtl -header -g0 build/demo/chip_rtl.cc")
    subprocess.run([yosys, "-q", "-p", script], cwd=ROOT, check=True)
    runtime = Path(yosys).resolve().parents[1] / "share/yosys/include/backends/cxxrtl/runtime"
    zig = os.environ.get("ZIG", "").split() or [sys.executable, "-m", "ziglang"]
    common = [*zig, "c++", "-target", "wasm32-wasi"]
    flags = ["-O2", "-std=c++17", "-fno-exceptions", "-DNDEBUG", "-w", f"-I{runtime}", f"-I{OUT}", "-c"]
    jobs = [subprocess.Popen([*common, *flags, source, "-o", f"build/demo/{name}.o"], cwd=ROOT)
            for name, source in (("chip", "demo/chip.cc"), ("rtl", "build/demo/chip_rtl.cc"))]
    if any([job.wait() for job in jobs]):
        sys.exit("the compiler failed")
    subprocess.run([*common, "-mexec-model=reactor", "-s", "build/demo/chip.o", "build/demo/rtl.o", "-o", "build/demo/chip.wasm"],
                   cwd=ROOT, check=True)
    (OUT / "fingerprint").write_text(fingerprint())


def filled(text):
    """The ping programs with the addresses that demo/chip.js gives the chip."""
    values = {f"MAC{n}": v for n, v in enumerate((2, 0, 0, 0, 0xC0, 0xDE))} | {f"IP{n}": v for n, v in enumerate((192, 168, 1, 77))}
    rows = [row.partition(";") for row in text.split("\n")]
    return "\n".join(re.sub(r"\b(MAC[0-5]|IP[0-3])\b", lambda m: str(values[m[0]]), code) + mark + words for code, mark, words in rows)


def main():
    OUT.mkdir(parents=True, exist_ok=True)
    if "--page" not in sys.argv:
        compile_chip()
    demo = ROOT / "demo"
    examples = json.loads((demo / "examples.json").read_text(encoding="utf-8"))
    for example in examples:
        example["text"] = filled((ROOT / example.pop("file")).read_text(encoding="utf-8"))
    page = (demo / "page.html").read_text(encoding="utf-8")
    parts = {"/*CHIP*/": re.sub(r"^export ", "", (demo / "chip.js").read_text(encoding="utf-8"), flags=re.M),
             "/*EXAMPLES*/[]": json.dumps(examples, ensure_ascii=False).replace("<", "\\u003c"),
             "/*ETHERNET*/[]": json.dumps(line_config.ethernet_10base_t(60_000_000)),
             "/*WASM*/": base64.b64encode((OUT / "chip.wasm").read_bytes()).decode(),
             "/*PAGE*/": (demo / "page.js").read_text(encoding="utf-8")}
    for mark, text in parts.items():
        assert page.count(mark) == 1, mark
        page = page.replace(mark, text)
    page = page.replace("</title>", f"</title>\n<meta name=\"chip\" content=\"{(OUT / 'fingerprint').read_text()}\">", 1)
    (ROOT / "docs/try-it.html").write_text(page, encoding="utf-8", newline="\n")
    print("docs/try-it.html", len(page) // 1024, "KB")


if __name__ == "__main__":
    main()
