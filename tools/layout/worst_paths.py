"""Print where the slowest and most hold-critical paths of a LibreLane run start and end.

python tools/layout/worst_paths.py runs/wokwi
"""
import glob
import os
import re
import sys


def paths(text):
    """(slack, start, end) of each path in an OpenSTA report."""
    for part in re.split(r"(?m)^\s*Startpoint: ", text)[1:]:
        start = part.split()[0]
        end = re.search(r"Endpoint: (\S+)", part)
        slack = re.search(r"(-?\d+\.\d+)\s+slack", part)
        if end and slack:
            yield float(slack[1]), start, end[1], part


def clock_delay(part):
    """What the capturing clock path of one report adds: its delay buffers and their share of the time."""
    capture = part[part.find("data arrival time"):]
    rows = re.findall(r"(-?\d+\.\d+)\s+[v^]\s+(\S+)/(\S+)\s+\(\S+\)", capture)
    times = [float(t) for t, pin, _ in rows if "delaybuf" in pin]
    if rows and times:
        print(f"  capture clock: first pin {rows[0][0]}, last pin {rows[-1][0]}, "
              f"{len(times) // 2} delay buffers taking {times[-1] - times[0]:.2f}")


def slow_signals(text, limit=20):
    """The pins listed under "max slew" in an OpenSTA check report."""
    found = re.search(r"(?ms)^max slew\s*$(.*?)(?=^max |\Z)", text)
    rows = [" ".join(line.split()) for line in found[1].splitlines() if "VIOLATED" in line] if found else []
    print(f"max slew: {len(rows)} pins too slow")
    for row in rows[:limit]:
        print("  " + row[-90:])


def main(run):
    steps = sorted(glob.glob(os.path.join(run, "[0-9]*-openroad-stapostpnr")))
    if not steps:
        return print("no timing step")
    for corner, name, count in (("nom_slow", "max", 9), ("nom_slow", "min", 4), ("nom_fast", "min", 6)):
        for report in glob.glob(os.path.join(steps[-1], corner + "*", name + ".rpt")):
            found = sorted(set(paths(open(report, errors="replace").read())))
            print(f"{corner} {name}: {len(found)} paths listed")
            for slack, start, end, _ in found[:count]:
                print(f"  {slack:.3f} {start[-60:]} -> {end[-60:]}")
            if found:
                clock_delay(found[0][3])
            if found and name == "max":
                # The slowest one, cell by cell: arrival time and pin.
                rows = re.findall(r"(-?\d+\.\d+)\s+[v^]\s+(\S+)\s+\((\S+)\)", found[0][3])
                print("  " + "; ".join(f"{t} {pin[-32:]} {cell.replace('sg13cmos5l_', '')}" for t, pin, cell in rows[-14:]))
    for report in glob.glob(os.path.join(steps[-1], "nom_slow*", "checks.rpt")):
        slow_signals(open(report, errors="replace").read())


main(sys.argv[1])
