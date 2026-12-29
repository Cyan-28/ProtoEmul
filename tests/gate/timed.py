"""The finished netlist with the delays of its own cells and wires: python tests/gate/timed.py OUT LAYOUT CELLS CORNER TESTS

LAYOUT  the `final` folder of a layout run, with nl/ and sdf/
CELLS   the library's Verilog folder
CORNER  slow, typ or fast
TESTS   a pattern for the names of the tests

What this adds to the other gate-level test: programs live in real latches with real delays, and every signal
takes its time. So it tries out what the timing analysis is told to assume about the latches (src/project.sdc).

What it does not do: Icarus Verilog has no setup and hold checks, so the timing analysis remains the check of
those. It also cannot make a cell's delay depend on another input, so each path gets the slowest of its delays,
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


def delays(text, pick):
    """One delay per path: the pick (max or min) of all those the file gives for different other inputs."""
    number = re.compile(r"\(([-\d.]*):([-\d.]*):([-\d.]*)\)")

    def unwrap(cell):
        plain, best = [], {}
        depth_cond = re.compile(r"^\s*\(COND .*?(\(IOPATH .*\))\)\s*$")
        for line in cell.split("\n"):
            inner = depth_cond.match(line)
            line = inner[1] if inner else line
            path = re.match(r"\s*\(IOPATH (\([^)]*\)|\S+) (\S+) (.*)\)\s*$", line)
            if not path:
                plain.append(line)
                continue
            values = [[float(v) if v else None for v in n] for n in number.findall(path[3])]
            if path.group(1, 2) not in best:
                best[path.group(1, 2)] = values
                plain.append(path.group(1, 2))
            else:
                best[path.group(1, 2)] = [[pick(a, b) if None not in (a, b) else (a if b is None else b) for a, b in zip(x, y)]
                                          for x, y in zip(best[path.group(1, 2)], values)]
        out = []
        for line in plain:
            if isinstance(line, tuple):
                shown = " ".join("(" + ":".join("" if v is None else f"{v:.3f}" for v in n) + ")" for n in best[line])
                line = f"    (IOPATH {line[0]} {line[1]} {shown})"
            out.append(line)
        return "\n".join(out)
    head, *rest = re.split(r"(?=^ \(CELL)", text, flags=re.M)
    text = head + "".join(unwrap(cell) for cell in rest)
    return re.sub(r"^\s*\(TIMINGCHECK\b.*?^\s*\)\s*$", "", text, flags=re.M | re.S)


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
    (out / "delays.sdf").write_text(delays(sdf.read_text(), min if corner == "fast" else max))
    (out / "annotate.v").write_text(
        f'`timescale 1ns/1ps\nmodule annotate;\n  initial $sdf_annotate("{(out / "delays.sdf").as_posix()}", tb.user_project);\nendmodule\n')
    (netlist,) = (layout / "nl").glob("*.v")
    os.environ.setdefault("CLOCK_NS", "16.668")
    sys.path[:0] = [str(ROOT / "test"), str(ROOT / "tests/chip")]
    os.environ["PYTHONPATH"] = os.pathsep.join(sys.path[:2] + [os.environ.get("PYTHONPATH", "")])
    runner = get_runner("icarus")
    runner.build(sources=[*models, netlist, ROOT / "test/tb.v", out / "annotate.v"], hdl_toplevel="tb", build_dir=out, always=True,
                 build_args=["-g2012", "-gspecify", "-ginterconnect", "-s", "annotate"], timescale=("1ns", "1ps"))
    results = runner.test(hdl_toplevel="tb", test_module=["test", "test_packets_gate"], build_dir=out, test_dir=out,
                          test_filter=tests, plusargs=["-sdf-info"])
    count, failed = get_results(results)
    print(f"{'PASS' if count and not failed else 'FAIL'} {corner} {tests}: {count} tests, {failed} failed")
    return not count or failed != 0


if __name__ == "__main__":
    sys.exit(main())
