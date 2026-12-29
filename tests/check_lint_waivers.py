"""The layout tool's lint waivers name exact source lines. Check they still point at the
reviewed code, because an edit above one of them fails the layout only after it starts."""
import re
import sys
from pathlib import Path

SRC = Path(__file__).resolve().parents[1] / "src"
REVIEWED = {
    ("LATCH", "pe_program_bank.v"): "always @* begin",
    ("LATCH", "pe_image_store.v"): "always @* if(!clk_i && write_i) value<=data_i;",
    ("MULTIDRIVEN", "pe_program_store_local.v"): "reg [1:0] active_bank_q, pending_q;",
}
text = (SRC / "cmos5l_intentional_storage.vlt").read_text(encoding="utf-8")
waivers = re.findall(r'^lint_off -rule (\w+) -file "\*/([^"]+)" -lines (\d+)\s*$', text, re.M)
found = {(rule, name): (SRC / name).read_text(encoding="utf-8").splitlines()[int(line) - 1].strip()
         for rule, name, line in waivers}
if text.count("\nlint_off") != len(REVIEWED) or found != REVIEWED:
    sys.exit(f"FAIL lint waivers point at {found}, expected {REVIEWED}")
print("PASS lint waivers point at the reviewed lines")
