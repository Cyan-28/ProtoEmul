"""Show where a LibreLane run is short of wiring room, and how its routing went.

python tools/layout/crowding.py runs/wokwi
Counts the problem spots of the newest routing reports in a grid over the chip, top row first.
"""
import glob
import os
import re
import sys

BOX = re.compile(r"bbox\s*=\s*\(([-\d.]+),\s*([-\d.]+)\)\s*-\s*\(([-\d.]+),\s*([-\d.]+)\)(?:\s+on Layer (\S+))?")
WIDTH, HEIGHT, COLUMNS, ROWS = 1724, 711, 12, 5


def show(path):
    text = open(path, errors="replace").read()
    boxes = BOX.findall(text)
    if not boxes:
        return
    grid = [[0] * COLUMNS for _ in range(ROWS)]
    layers = {}
    for x0, y0, x1, y1, layer in boxes:
        x, y = (float(x0) + float(x1)) / 2, (float(y0) + float(y1)) / 2
        grid[max(0, min(ROWS - 1, int(y * ROWS / HEIGHT)))][max(0, min(COLUMNS - 1, int(x * COLUMNS / WIDTH)))] += 1
        layers[layer or "?"] = layers.get(layer or "?", 0) + 1
    print(f"{path[-70:]}: {len(boxes)} spots, {layers}")
    for row in reversed(grid):
        print("  " + " ".join(f"{n:5d}" for n in row))


def main(run):
    reports = [p for kind in ("*.drc", "*congestion*.rpt", "*.rpt") for p in glob.glob(os.path.join(run, "*rout*", "**", kind), recursive=True)]
    reports += glob.glob(os.path.join(run, "*globalrouting*", "*.rpt"))
    newest = sorted(set(reports), key=os.path.getmtime)
    for path in newest[-4:]:
        show(path)
    for log in sorted(glob.glob(os.path.join(run, "*detailedrouting*", "*.log")), key=os.path.getmtime)[-1:]:
        text = open(log, errors="replace").read()
        counts = re.findall(r"Number of viols\w*\s*=\s*(\d+)|Completing 100% with (\d+) violations", text)
        print("violations after each routing pass:", " ".join(a or b for a, b in counts)[-600:])
    for log in sorted(glob.glob(os.path.join(run, "*globalrouting*", "*.log")), key=os.path.getmtime)[-1:]:
        rows = [line.rstrip() for line in open(log, errors="replace") if re.match(r"\s*(Metal\d|TopMetal\d|Total)\s", line)]
        print("\n".join(["global routing use by layer:"] + rows[-7:]))


main(sys.argv[1])
