#!/usr/bin/env python3
"""Rasterise godot/assets/ui/icons/ico_*.svg into one atlas (ART-20, docs/07 s7). Standard library only.

  python tools/art/build_icon_atlas.py            # write icons_atlas.png + icons_atlas.json (+ contact sheet)
  python tools/art/build_icon_atlas.py --check    # exit 1 when the committed atlas pixels or index are stale

Source grammar (a strict SVG subset, viewBox 0 0 32 32): polygon, polyline, line, rect, circle, ellipse and path with
absolute M L H V Z. fill (default on, `none` off) and stroke (+ stroke-width, round joins and caps) are honoured; colour
is ignored: every icon is white coverage on transparent so the UI tints it with palette tokens. Cells are 64 px (scale 2),
sorted by id, row-major, 16 columns: 1024 x 512 for up to 128 icons. Rendering is 4x4 supersampled scanline fills, integer
only, so the pixels are identical on every platform (PNG bytes depend on the zlib build; --check compares pixels).
"""

from __future__ import annotations

import json
import math
import struct
import sys
import zlib
import xml.etree.ElementTree as ET
from pathlib import Path

REPO = Path(__file__).resolve().parent.parent.parent
ICON_DIR = REPO / "godot" / "assets" / "ui" / "icons"
OUT_PNG = REPO / "godot" / "assets" / "ui" / "icons_atlas.png"
OUT_JSON = REPO / "godot" / "assets" / "ui" / "icons_atlas.json"
SHEET = REPO / "tools" / "art" / "icons_contact_sheet.png"
PALETTE = REPO / "tools" / "blender" / "palette.json"
GRID = 32          # source grid, du
CELL = 64          # atlas cell, px
COLS = 16
ROWS = 8
SS = 4             # supersampling per axis
SAFE_DU = 3        # safe margin on the 32 grid (docs/07 s7)
CIRCLE_SEGS = 64
ID_PREFIX = "ico_"


class IconError(ValueError):
    pass


def _nums(text: str) -> list[float]:
    return [float(t) for t in text.replace(",", " ").split()]


def parse_path(d: str) -> tuple[list[list[tuple[float, float]]], list[bool]]:
    """Absolute M L H V Z only. Returns (subpaths, closed flags)."""
    toks: list[str] = []
    cur = ""
    for ch in d:
        if ch.isalpha():
            if cur.strip():
                toks.append(cur.strip())
            toks.append(ch)
            cur = ""
        else:
            cur += ch
    if cur.strip():
        toks.append(cur.strip())
    subs: list[list[tuple[float, float]]] = []
    closed: list[bool] = []
    x = y = 0.0
    cmd = ""
    i = 0
    while i < len(toks):
        t = toks[i]
        i += 1
        if t.isalpha():
            cmd = t
            if cmd == "Z":
                closed[-1] = True
            elif cmd not in "MLHV":
                raise IconError("unsupported path command " + cmd)
            continue
        n = _nums(t)
        if cmd in "ML":
            for k in range(0, len(n), 2):
                x, y = n[k], n[k + 1]
                if cmd == "M" and k == 0:
                    subs.append([])
                    closed.append(False)
                subs[-1].append((x, y))
        elif cmd == "H":
            x = n[0]
            subs[-1].append((x, y))
        elif cmd == "V":
            y = n[0]
            subs[-1].append((x, y))
    return subs, closed


def circle_pts(cx: float, cy: float, rx: float, ry: float) -> list[tuple[float, float]]:
    return [(cx + rx * math.cos(2 * math.pi * k / CIRCLE_SEGS), cy + ry * math.sin(2 * math.pi * k / CIRCLE_SEGS))
            for k in range(CIRCLE_SEGS)]


def shapes_of(svg_text: str) -> list[tuple[list[list[tuple[float, float]]], list[bool], bool, float]]:
    """-> [(subpaths, closed flags, fill, stroke width or 0)] in grid units."""
    root = ET.fromstring(svg_text)
    if root.get("viewBox") != "0 0 32 32":
        raise IconError("viewBox must be 0 0 32 32")
    out = []
    for el in root.iter():
        tag = el.tag.split("}")[-1]
        if tag == "svg":
            continue
        a = el.attrib
        fill = a.get("fill", "#000") != "none"
        sw = float(a.get("stroke-width", "1")) if a.get("stroke", "none") != "none" else 0.0
        if tag in ("polygon", "polyline"):
            n = _nums(a["points"])
            subs, closed = [list(zip(n[0::2], n[1::2]))], [tag == "polygon"]
        elif tag == "line":
            subs, closed = [[(float(a["x1"]), float(a["y1"])), (float(a["x2"]), float(a["y2"]))]], [False]
        elif tag == "rect":
            x, y, w, h = (float(a[k]) for k in ("x", "y", "width", "height"))
            subs, closed = [[(x, y), (x + w, y), (x + w, y + h), (x, y + h)]], [True]
        elif tag == "circle":
            r = float(a["r"])
            subs, closed = [circle_pts(float(a["cx"]), float(a["cy"]), r, r)], [True]
        elif tag == "ellipse":
            subs, closed = [circle_pts(float(a["cx"]), float(a["cy"]), float(a["rx"]), float(a["ry"]))], [True]
        elif tag == "path":
            subs, closed = parse_path(a["d"])
        else:
            raise IconError("unsupported element " + tag)
        out.append((subs, closed, fill, sw))
    return out


class Mask:
    """Binary coverage mask at SS x the cell resolution."""

    def __init__(self) -> None:
        self.n = CELL * SS
        self.rows = [bytearray(self.n) for _ in range(self.n)]

    def paint(self, polys: list[list[tuple[float, float]]]) -> None:
        """Even-odd fill of all polygons together (grid units -> sub-pixels)."""
        k = self.n / GRID
        edges = []
        for p in polys:
            q = [(x * k, y * k) for x, y in p]
            for i in range(len(q)):
                (x0, y0), (x1, y1) = q[i], q[(i + 1) % len(q)]
                if y0 != y1:
                    edges.append((x0, y0, x1, y1) if y0 < y1 else (x1, y1, x0, y0))
        if not edges:
            return
        ymin = max(0, int(math.floor(min(e[1] for e in edges))))
        ymax = min(self.n - 1, int(math.ceil(max(e[3] for e in edges))))
        for row in range(ymin, ymax + 1):
            yc = row + 0.5
            xs = sorted(x0 + (yc - y0) * (x1 - x0) / (y1 - y0) for x0, y0, x1, y1 in edges if y0 <= yc < y1)
            for j in range(0, len(xs) - 1, 2):
                a = max(0, int(math.ceil(xs[j] - 0.5)))
                b = min(self.n, int(math.ceil(xs[j + 1] - 0.5)))
                if b > a:
                    self.rows[row][a:b] = b"\x01" * (b - a)

    def alpha(self) -> list[bytes]:
        """Box-downsample to CELL x CELL alpha bytes."""
        out = []
        for y in range(CELL):
            line = bytearray(CELL)
            for x in range(CELL):
                s = 0
                for dy in range(SS):
                    s += sum(self.rows[y * SS + dy][x * SS:(x + 1) * SS])
                line[x] = (s * 255 + SS * SS // 2) // (SS * SS)
            out.append(bytes(line))
        return out


def stroke_polys(sub: list[tuple[float, float]], closed: bool, w: float) -> list[list[tuple[float, float]]]:
    """Segment quads plus round joins/caps, each painted on its own (union)."""
    r = w / 2
    polys = []
    pts = sub + ([sub[0]] if closed and sub[0] != sub[-1] else [])
    for (x0, y0), (x1, y1) in zip(pts, pts[1:]):
        dx, dy = x1 - x0, y1 - y0
        ln = math.hypot(dx, dy)
        if ln == 0:
            continue
        nx, ny = -dy / ln * r, dx / ln * r
        polys.append([(x0 + nx, y0 + ny), (x1 + nx, y1 + ny), (x1 - nx, y1 - ny), (x0 - nx, y0 - ny)])
    for x, y in pts:
        polys.append(circle_pts(x, y, r, r))
    return polys


def render(svg_text: str) -> list[bytes]:
    m = Mask()
    for subs, closed, fill, sw in shapes_of(svg_text):
        if fill:
            m.paint([s for s in subs if len(s) >= 3])
        if sw > 0:
            for s, c in zip(subs, closed):
                for p in stroke_polys(s, c, sw):
                    m.paint([p])
    return m.alpha()


def icon_ids(icon_dir: Path = ICON_DIR) -> list[str]:
    return sorted(p.stem for p in icon_dir.glob(ID_PREFIX + "*.svg"))


def build(icon_dir: Path = ICON_DIR) -> tuple[dict, bytes]:
    """-> (index dict, RGBA bytes of the atlas)."""
    ids = icon_ids(icon_dir)
    if len(ids) > COLS * ROWS:
        raise IconError("more icons than atlas cells")
    w, h = COLS * CELL, ROWS * CELL
    rgba = bytearray(w * h * 4)
    index = {}
    for i, iid in enumerate(ids):
        cx, cy = (i % COLS) * CELL, (i // COLS) * CELL
        alpha = render((icon_dir / (iid + ".svg")).read_text(encoding="utf-8"))
        for y in range(CELL):
            base = ((cy + y) * w + cx) * 4
            for x in range(CELL):
                a = alpha[y][x]
                if a:
                    rgba[base + x * 4:base + x * 4 + 4] = bytes((255, 255, 255, a))
        index[iid] = {"cell": i, "x": cx, "y": cy}
    doc = {"_doc": "Generated by tools/art/build_icon_atlas.py (ART-20, docs/07 s7); do not edit. Icon ids ico_<name>, 64 px cells.",
           "size": [w, h], "cell": CELL, "cols": COLS, "icons": index}
    return doc, bytes(rgba)


def png_bytes(w: int, h: int, rgba: bytes) -> bytes:
    def chunk(tag: bytes, data: bytes) -> bytes:
        return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF)
    raw = b"".join(b"\x00" + rgba[y * w * 4:(y + 1) * w * 4] for y in range(h))
    return b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 6, 0, 0, 0)) + chunk(b"IDAT", zlib.compress(raw, 9)) + chunk(b"IEND", b"")


def read_png(path: Path) -> tuple[int, int, bytes]:
    """8-bit RGBA non-interlaced PNG written by png_bytes (filter 0) -> (w, h, rgba)."""
    data = path.read_bytes()
    pos, idat, w, h = 8, b"", 0, 0
    while pos < len(data):
        n, tag = struct.unpack(">I4s", data[pos:pos + 8])
        body = data[pos + 8:pos + 8 + n]
        if tag == b"IHDR":
            w, h = struct.unpack(">II", body[:8])
        elif tag == b"IDAT":
            idat += body
        pos += 12 + n
    raw = zlib.decompress(idat)
    stride = w * 4 + 1
    return w, h, b"".join(raw[y * stride + 1:(y + 1) * stride] for y in range(h))


def contact_sheet(rgba: bytes, w: int, h: int, count: int) -> tuple[int, int, bytes]:
    """The atlas on a ui_bg_1 plate at 1x, plus a 16 px (nearest-upscaled 2x) strip under it."""
    pal = json.loads(PALETTE.read_text(encoding="utf-8"))["ui"]
    bg = bytes(int(pal["ui_bg_1"][i:i + 2], 16) for i in (1, 3, 5))
    fg = bytes(int(pal["ui_text"][i:i + 2], 16) for i in (1, 3, 5))
    strip_h = 2 * 16 + 8
    sh = h + strip_h
    out = bytearray(bg + b"\xff") * (w * sh)
    for y in range(h):
        for x in range(w):
            a = rgba[(y * w + x) * 4 + 3]
            if a:
                o = (y * w + x) * 4
                out[o:o + 3] = bytes((bg[c] * (255 - a) + fg[c] * a) // 255 for c in range(3))
    for i in range(count):  # every icon at 16 px, 2x nearest, in rows of 32
        cx, cy = (i % COLS) * CELL, (i // COLS) * CELL
        px, py = (i % 32) * 32, h + 4
        if i >= 32:
            break
        for y in range(16):
            for x in range(16):
                a = box16(rgba, w, cx, cy, x, y)
                o = ((py + y * 2) * w + px + x * 2) * 4
                for dy in (0, 1):
                    for dx in (0, 1):
                        oo = o + (dy * w + dx) * 4
                        out[oo:oo + 3] = bytes((bg[c] * (255 - a) + fg[c] * a) // 255 for c in range(3))
    return w, sh, bytes(out)


def box16(rgba: bytes, w: int, cx: int, cy: int, x: int, y: int) -> int:
    """Alpha of the 16 px downsample (4x4 box over the 64 px cell) at (x, y)."""
    k = CELL // 16
    s = 0
    for dy in range(k):
        row = ((cy + y * k + dy) * w + cx + x * k) * 4 + 3
        s += sum(rgba[row:row + k * 4:4])
    return s // (k * k)


def main(argv: list[str]) -> int:
    doc, rgba = build()
    w, h = doc["size"]
    text = json.dumps(doc, indent=1) + "\n"
    if "--check" in argv:
        ok = OUT_JSON.is_file() and OUT_JSON.read_text(encoding="utf-8") == text and OUT_PNG.is_file()
        if ok:
            pw, ph, got = read_png(OUT_PNG)
            ok = (pw, ph) == (w, h) and got == rgba
        print("icons_atlas up to date" if ok else "icons_atlas is STALE: run tools/art/build_icon_atlas.py")
        return 0 if ok else 1
    OUT_PNG.write_bytes(png_bytes(w, h, rgba))
    OUT_JSON.write_text(text, encoding="utf-8", newline="\n")
    sw, sh, srgba = contact_sheet(rgba, w, h, len(doc["icons"]))
    SHEET.write_bytes(png_bytes(sw, sh, srgba))
    print("wrote %d icons into %dx%d atlas" % (len(doc["icons"]), w, h))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
