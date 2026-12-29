"""The finished netlist with the delays of its own cells and wires: python tests/gate/timed.py OUT LAYOUT CELLS CORNER TESTS

LAYOUT  the `final` folder of a layout run, with nl/ and sdf/
CELLS   the library's Verilog folder
CORNER  slow, typ or fast
TESTS   a pattern for the names of the tests

What this adds to the other gate-level test: programs live in real latches with real delays, and every signal
takes its time. So it tries out what the timing analysis is told to assume about the latches (src/project.sdc).

What it does not do: Icarus Verilog has no setup and hold checks, so the timing analysis remains the check of
those. The queue memories' own needs are checked there too; here a memory takes what it is given at its clock
edge, and answers after the slowest delay in the file (the fastest in the fast corner). It also cannot make a cell's delay depend on another input, so each path gets the slowest of its delays,
or the fastest in the fast corner.
"""
import os
from pathlib import Path
import re
import sys

ROOT = Path(__file__).resolve().parents[2]


def cells(text):
    """The library's models, with one plain delay per path and without the checks Icarus cannot do."""
    text = re.sub(r"\bdelayed_(\w+)", r"\1", text)                          # names made by those checks
    text = re.sub(r"^\s*\$(setuphold|recrem|width|period|setup|hold)\b[^;]*;", "", text, flags=re.M)

    def module(found):
        body = found[0]
        ports = set(re.findall(r"\w+", " ".join(re.findall(r"^\s*(?:input|output)\b([^;]*);", body, re.M))))

        def wires(line):                                                    # drop wires that are ports by now
            names = [n for n in re.split(r"[,\s]+", line[1].strip()) if n not in ports]
            return f"wire {', '.join(names)};" if names else ""
        head, mark, timing = body.partition("specify")
        head = re.sub(r"^\s*wire\s+([\w,\s]+);", wires, head, flags=re.M)
        if not mark:
            return head
        paths = dict.fromkeys(re.findall(r"\([^()]*=>\s*(?:\([^()]*\)|[^()]*)\)\s*=\s*[^;]+;", timing))
        return head + "specify\n" + "\n".join(paths) + "\nendspecify\nendmodule"
    return re.sub(r"\bmodule\b.*?\bendmodule\b", module, text, flags=re.S)


def plain(name):
    """The simulator cannot find delays for names like \\a.b[1], so such names are spelled out in both files."""
    return "n_" + re.sub(r"\W", lambda c: f"_{ord(c[0]):x}_", name)


def renamed_netlist(text):
    return re.sub(r"\\(\S+)\s", lambda m: plain(m[1]) + " ", text)


def renamed_delays(text):
    return re.sub(r"(?:[\w$\[\]]|\\.)*\\.(?:[\w$\[\]]|\\.)*", lambda m: plain(m[0].replace("\\", "")), text)


def delays(text, pick):
    """One delay per path: the pick (max or min) of all those the file gives for different other inputs."""
    text = re.sub(r"^ \((?:VOLTAGE|PROCESS|TEMPERATURE).*\n", "", renamed_delays(text), flags=re.M)
    number = re.compile(r"\(([-\d.]*):([-\d.]*):([-\d.]*)\)")

    def one(found):                                                         # (low:middle:high), any of which may be missing
        values = [float(v) for v in found.groups() if v]
        return "(" + ":".join([f"{pick(values):.3f}"] * 3) + ")" if values else "()"
    text = number.sub(one, text)
    path = re.compile(r"(?:\(COND\s+[^\n]*?\s*)?\(IOPATH\s+(\([^)]*\)|\S+)\s+(\S+)((?:\s+\([-\d.:]*\))+)\s*\)(\s*\))?")

    def cell(body):
        best = {}
        for found in path.finditer(body):
            values = [float(v.split(":")[0]) if v else None for v in re.findall(r"\(([-\d.:]*)\)", found[3])]
            old = best.setdefault((found[1], found[2]), values)
            best[found[1], found[2]] = [b if a is None else a if b is None else pick(a, b) for a, b in zip(old, values)]
        done = set()

        def once(found):
            key, end = (found[1], found[2]), "" if found[0].startswith("(COND") else found[4] or ""
            if key in done:
                return end
            done.add(key)
            shown = " ".join("()" if v is None else f"({v:.3f}:{v:.3f}:{v:.3f})" for v in best[key])
            return f"(IOPATH {key[0]} {key[1]} {shown})" + end
        return path.sub(once, body)
    head, *rest = re.split(r"(?=^ \(CELL\s*$)", text, flags=re.M)
    text = head + "".join(cell(body) for body in rest)
    text = re.sub(r"^  \(TIMINGCHECK\b.*?^  \)\s*$", "", text, flags=re.M | re.S)
    assert "COND" not in text and text.count("(") == text.count(")"), "the delay file has a form this does not know"
    return text


MEMORY = "RM_IHPSG13_1P_4096x8_c3_bm_bist"


def memory(text, pick):
    """Takes the queue memories' cells out of the delay file. Returns the rest, and their delay from clock to data."""
    head, *rest = re.split(r"(?=^ \(CELL\s*$)", text, flags=re.M)
    ours = [body for body in rest if f'"{MEMORY}"' in body]
    if not ours:
        return text, None
    # The last cell also holds the file's closing bracket.
    end = "\n)\n" if f'"{MEMORY}"' in rest[-1] else ""
    found = [float(v) for body in ours for line in re.findall(r"\(IOPATH[^\n]*A_DOUT[^\n]*", body)
             for triple in re.findall(r"\(([-\d.]*:[-\d.]*:[-\d.]*)\)", line) for v in triple.split(":") if v]
    assert len(ours) == 2 and found, "the two memories or their delays are missing"
    return head + "".join(body for body in rest if body not in ours) + end, pick(found)


def memory_model(text, delay):
    """IHP's model with that delay on its output."""
    text = text.replace(".A_DOUT(A_DOUT)", ".A_DOUT(early)", 1)
    return text.replace("`ifdef FUNCTIONAL", f"    wire [7:0] early;\n    assign #({delay:.3f}) A_DOUT = early;\n`ifdef FUNCTIONAL", 1)


def main():
    out, layout, library = (Path(p).resolve() for p in sys.argv[1:4])
    corner, tests = sys.argv[4], sys.argv[5]
    from cocotb_tools.runner import get_results, get_runner
    out.mkdir(parents=True, exist_ok=True)
    models = []
    for path in sorted(library.glob("*_udp.v")) + sorted(library.glob("*_stdcell.v")):
        models.append(out / path.name)
        models[-1].write_text(cells(path.read_text()) if "stdcell" in path.name else path.read_text())
    (sdf,) = (layout / "sdf").glob(f"nom_{corner}_*/*.sdf")
    pick = min if corner == "fast" else max
    text, wait = memory(sdf.read_text(), pick)
    (out / "delays.sdf").write_text(delays(text, pick))
    if wait is not None:
        print(f"MEMORY answers {wait:.2f} ns after its clock")
        folder = ROOT / "test/sram_model"
        (out / "memory.v").write_text("`define FUNCTIONAL\n" + memory_model((folder / f"{MEMORY}.v").read_text(), wait) + "\n`undef FUNCTIONAL\n")
        models += [out / "memory.v", folder / "RM_IHPSG13_1P_core_behavioral_bm_bist.v"]
    (out / "annotate.v").write_text(
        f'`timescale 1ns/1ps\nmodule annotate;\n  initial $sdf_annotate("{(out / "delays.sdf").as_posix()}", tb.user_project);\nendmodule\n')
    (source,) = (layout / "nl").glob("*.v")
    netlist = out / "netlist.v"
    netlist.write_text(renamed_netlist(source.read_text()))
    os.environ.setdefault("CLOCK_NS", "16.668")
    sys.path[:0] = [str(ROOT / "test"), str(ROOT / "tests/chip")]
    os.environ["PYTHONPATH"] = os.pathsep.join(sys.path[:2] + [os.environ.get("PYTHONPATH", "")])
    runner = get_runner("icarus")
    runner.build(sources=[*models, netlist, ROOT / "tests/gate/tb_timed.v", out / "annotate.v"], hdl_toplevel="tb", build_dir=out, always=True,
                 build_args=["-g2012", "-gspecify", "-ginterconnect", "-s", "annotate"], timescale=("1ns", "1ps"))
    results = runner.test(hdl_toplevel="tb", test_module=["test", "test_packets_gate"], build_dir=out, test_dir=out,
                          test_filter=tests, plusargs=["-sdf-info"])
    count, failed = get_results(results)
    print(f"{'PASS' if count and not failed else 'FAIL'} {corner} {tests}: {count} tests, {failed} failed")
    return not count or failed != 0


if __name__ == "__main__":
    sys.exit(main())
