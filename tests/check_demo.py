"""Check docs/try-it.html, the page that runs the chip: python tests/check_demo.py   (needs node)

The page's assembler must agree with tools/assembler, and the chip inside it must load programs,
talk between its channels and swap one while the other sends. It must also be the present chip.
"""
import json
from pathlib import Path
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[1]
sys.path[:0] = [str(ROOT / "tools"), str(ROOT / "tools/assembler"), str(ROOT / "tools/host")]
import build_demo
import dev_image
from proto_asm import make_images

ODD = ["ADDI -1024", "ADDI 1023", "ADDI 1024", "ADDI -1025", "PXFER 3", "PXFER 62", "QUALIFY 0 1 0", "QUALIFY 3 1 127", "SETLOOP 0", "JMP 63",
       "JMP 56", "JMP 64", "JMP nowhere", "a: JMP a", "a: b: NOP", "1a: NOP", "a: NOP\na: NOP", "NOP 1", "PIN 1 1", "PIN 1, 1, 16", "JBIT 31 1 63",
       "JBIT 32 1 0", "JIF CHECKED 5", "JNOT stuffed 63", "JIF MAYBE 5", "jpin 3,1,40", "MOVI 0xFff", "MOVI 010", "MOVI -1", "MOVI +5", "MOVI 0b101",
       "NOP\nSECOND\nx: RET", "FJMP x\nSECOND\nx: RET", "JMP x\nSECOND\nx: RET", "x: NOP\nSECOND\nFCALL x", "x: NOP\nSECOND\nFJMP x", "x: FJMP x",
       "NOP\nSECOND\nNOP\nSECOND\nNOP", "SECOND\nNOP", "", "; only words", "\n".join(["NOP"] * 56), "\n".join(["NOP"] * 57), "BOGUS", "constructor",
       "XORI 2047", "XORI 2048", "ODBIT 3 31", "ODBIT 4 0", "FCALL 12", "CALL 12", "SKEQ 256", "LPUT 255", "end:\nNOP\nJMP end", "NOP ; end: x", "JMP end\nend:"]


def packed(text):
    try:
        images = [dev_image.pack(i) for i in make_images(text, 56, 1, 0, 77, 123, count=9, width=8, lsb_first=False, first_delay=55)]
    except ValueError:
        return None
    return [[i["words"], i["expected_crc"]] for i in images]


texts = [build_demo.filled(p.read_text(encoding="utf-8")) for p in sorted((ROOT / "programs").glob("*.asm"))] + ODD
expected = {"chip": build_demo.fingerprint(), "programs": [[t, packed(t)] for t in texts]}
out = ROOT / "build/demo"
out.mkdir(parents=True, exist_ok=True)
(out / "expected.json").write_text(json.dumps(expected), encoding="utf-8")
sys.exit(subprocess.run(["node", "demo/test_demo.mjs"], cwd=ROOT).returncode)
