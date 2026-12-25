#!/usr/bin/env python3
"""Convert the pinned Tabler SVGs to the path strings in RBIconPaths.h.

Commands are absolute M, L, C and Z on the original 24-point grid. Outline
icons are stroked at 2 points with round caps and joins; others are filled.
Run without arguments after changing ICONS, or with --check to compare.
"""
import math
from pathlib import Path
import re
import sys
import xml.etree.ElementTree as ET

HERE = Path(__file__).resolve().parent
OUTPUT = HERE.parent / "RBIconPaths.h"
# App name, upstream file. A filled/ prefix selects the solid variant.
ICONS = """
library books|contents list|appearance letter-case|help help-circle|more dots
back chevron-left|forward chevron-right|scroll-up chevron-up|scroll-down chevron-down
play filled/player-play|pause filled/player-pause
skip-back rewind-backward-15|skip-forward rewind-forward-30
sleep moon|sleep-on filled/moon|follow current-location|follow-off current-location
bookmark bookmark|search search|check check|close x|headphones headphones
caption badge-cc|expand maximize|collapse minimize|settings adjustments-horizontal
download download|note pencil|highlight highlight|vocabulary vocabulary
parallel columns-2|backup archive|select cursor-text|media photo
continuous arrows-vertical|swap switch-horizontal|finish circle-check
guide book|sync refresh|catalog world
""".replace("\n", "|").split("|")
ICONS = [tuple(row.split()) for row in ICONS if row.strip()]
TOKEN = re.compile(r"[a-zA-Z]|[-+]?(?:\d*\.\d+|\d+)(?:[eE][-+]?\d+)?")
FLAGGED = re.compile(r"([aA])([^a-zA-Z]*)")
COUNT = dict(M=2, L=2, H=1, V=1, C=6, S=4, Q=4, T=2, A=7, Z=0)


def split_arc_flags(data):
    """Arc flags may be written without separators, as in 'a2 2 0 012 2'."""
    def fix(match):
        text, out = match.group(2), []
        number = re.compile(r"[\s,]*([-+]?(?:\d*\.\d+|\d+)(?:[eE][-+]?\d+)?)")
        flag = re.compile(r"[\s,]*([01])")
        position = index = 0
        while text[position:].strip(" ,\n\t"):
            found = (flag if index % 7 in (3, 4) else number).match(text, position)
            out.append(found.group(1))
            position, index = found.end(), index + 1
        return match.group(1) + " ".join(out)
    return FLAGGED.sub(fix, data)


def arc(x1, y1, rx, ry, rotation, large, sweep, x2, y2):
    if (x1, y1) == (x2, y2):
        return []
    if not rx or not ry:
        return [("L", [x2, y2])]
    phi = math.radians(rotation)
    cos, sin = math.cos(phi), math.sin(phi)
    dx, dy = (x1 - x2) / 2, (y1 - y2) / 2
    px, py = cos * dx + sin * dy, -sin * dx + cos * dy
    rx, ry = abs(rx), abs(ry)
    grow = math.sqrt(max(1, (px / rx) ** 2 + (py / ry) ** 2))
    rx, ry = rx * grow, ry * grow
    bottom = (rx * py) ** 2 + (ry * px) ** 2
    root = math.sqrt(max(0, ((rx * ry) ** 2 - bottom) / bottom)) * (1 if large != sweep else -1)
    cx, cy = root * rx * py / ry, -root * ry * px / rx
    mx, my = cos * cx - sin * cy + (x1 + x2) / 2, sin * cx + cos * cy + (y1 + y2) / 2
    start = math.atan2((py - cy) / ry, (px - cx) / rx)
    delta = math.atan2((-py - cy) / ry, (-px - cx) / rx) - start
    if sweep and delta < 0:
        delta += 2 * math.pi
    if not sweep and delta > 0:
        delta -= 2 * math.pi
    parts = max(1, math.ceil(abs(delta) / (math.pi / 2) - 1e-9))
    step = delta / parts
    k = 4 / 3 * math.tan(step / 4)
    curves = []
    for i in range(parts):
        a, b = start + i * step, start + (i + 1) * step
        points = [(math.cos(a) - k * math.sin(a), math.sin(a) + k * math.cos(a)),
                  (math.cos(b) + k * math.sin(b), math.sin(b) - k * math.cos(b)),
                  (math.cos(b), math.sin(b))]
        curves.append(("C", [v for u, w in points for v in
                             (cos * rx * u - sin * ry * w + mx, sin * rx * u + cos * ry * w + my)]))
    return curves


def commands(data):
    tokens, out = TOKEN.findall(split_arc_flags(data)), []
    x = y = sx = sy = 0.0
    control, previous, i, op = None, "", 0, ""
    while i < len(tokens):
        if tokens[i].isalpha():
            op = tokens[i]
            i += 1
        kind, relative = op.upper(), op.islower()
        count = COUNT[kind]
        v = [float(t) for t in tokens[i:i + count]]
        assert len(v) == count, data
        i += count
        if kind == "Z":
            out.append(("Z", []))
            x, y = sx, sy
        elif kind == "A":
            ex, ey = (v[5] + x, v[6] + y) if relative else (v[5], v[6])
            out += arc(x, y, v[0], v[1], v[2], bool(v[3]), bool(v[4]), ex, ey)
            x, y = ex, ey
        else:
            if kind == "H":
                v = [v[0] + (x if relative else 0), y]
            elif kind == "V":
                v = [x, v[0] + (y if relative else 0)]
            elif relative:
                v = [n + (y if j % 2 else x) for j, n in enumerate(v)]
            if kind == "S":
                first = [2 * x - control[0], 2 * y - control[1]] if previous in "CS" and control else [x, y]
                v = first + v
            assert kind not in "QT", "Quadratic curves are not used by this set"
            out.append(("M" if kind == "M" else "C" if kind in "CS" else "L", v))
            control = v[2:4] if kind in "CS" else None
            x, y = v[-2:]
            if kind == "M":
                sx, sy, op = x, y, "l" if relative else "L"
        previous = kind
    return out


def number(value):
    text = f"{value:.3f}".rstrip("0").rstrip(".")
    return "0" if text in ("-0", "") else text


def encode(paths):
    return "".join(op + " ".join(map(number, v)) for path in paths for op, v in commands(path))


def load(name):
    root = ET.parse(HERE / "tabler" / (name.replace("/", "-") + ".svg")).getroot()
    assert root.get("viewBox") == "0 0 24 24", name
    paths = [n.get("d") for n in root if n.get("stroke") != "none" or n.get("fill") != "none"]
    assert paths and all(n.tag.endswith("path") for n in root), name
    return paths


def render():
    rows = []
    for name, source in ICONS:
        paths, solid = load(source), []
        if source.startswith("filled/"):
            paths, solid = [], paths
        if name.startswith("follow"):
            # Following shows a solid center; not following shows an empty ring.
            center = [p for p in paths if re.match(r"M9 12a3 3", p)]
            assert len(center) == 1
            paths = [p for p in paths if p not in center]
            solid = center if name == "follow" else []
        rows.append(f'    {{"{name}","{encode(paths)}","{encode(solid)}"}},\n')
    return ("// Generated by icons/make-icons.py from Tabler Icons. Do not edit.\n"
            "// MIT License, Copyright (c) 2020-2026 Pawel Kuna. See icons/tabler/LICENSE.\n"
            "static const struct {const char *name,*stroke,*fill;} RBIconPaths[]={\n"
            + "".join(rows) + "};\n")


if __name__ == "__main__":
    text = render()
    if sys.argv[1:] == ["--check"]:
        sys.exit(0 if OUTPUT.read_text(encoding="utf-8") == text else "RBIconPaths.h is out of date")
    OUTPUT.write_text(text, encoding="utf-8")
