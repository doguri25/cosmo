"""Make the phone pack lighter: every mipmapped texture whose larger side is at least MIN_SIDE px
drops its top mip level (2048 -> 1024, 1024 -> 512). Textures without mipmaps (UI images, portraits,
panoramas, data maps) are left alone, and so is every other file.
A texture that is then no larger than the one made for low quality (`<name>_low.png` next to
`<name>.png`) ships once (v4.8 P): both names point at the low one's data.

Usage: python3 tools/web/mobile_pack.py build/web/index.mobile.pck   (rewrites it in place)

The reduced texture is the importer's own level 1, byte for byte, so nothing is re-encoded and the
desktop pack and the project's import settings are never touched.
"""
from __future__ import annotations

import json
import os
import pathlib
import re
import sys

sys.path.insert(0, str(pathlib.Path(__file__).parent))
import ctex  # noqa: E402
import pck  # noqa: E402

MIN_SIDE = 1024
_TARGET = re.compile(r'^path(?:\.\w+)?="res://([^"]+)"', re.M)
MARKER = ".godot/exolens_mobile_pack.json"     # written into the pack; Godot never reads it


WORDS = ("jobs.png",)     # v4.9: sheets of small words keep their size (jobs.png: 57 KB)


def eligible(path: str) -> bool:
    name = path.removeprefix(".godot/imported/")
    return name != path and name.endswith((".ctex", ".ctexarray")) and not name.startswith(tuple(w + "-" for w in WORDS))


def _imported(src: pck.Pack, source: str, by_path: dict) -> tuple | None:
    """(.import entry, imported texture entry) of a source image; None unless it has exactly one."""
    imp = by_path.get(source + ".import")
    found = _TARGET.findall(src.read(imp).decode("utf-8", "replace")) if imp else []
    return (imp, by_path[found[0]]) if len(found) == 1 and found[0] in by_path else None


def _twins(src: pck.Pack, smaller: dict) -> tuple:
    """Textures as small, once reduced, as their `_low` version: ({.import path: new text}, {dropped file: file used})."""
    by_path = {e.path: e for e in src.entries}
    imports, dropped = {}, {}
    for path in by_path:
        if not path.endswith("_low.png.import"):
            continue
        low = _imported(src, path[:-len(".import")], by_path)
        full = _imported(src, path[:-len("_low.png.import")] + ".png", by_path)
        if low is None or full is None or not (eligible(low[1].path) and eligible(full[1].path)):
            continue
        texture = lambda e: ctex.info(smaller.get(e.path) or src.read(e))  # noqa: E731
        if texture(low[1]) == texture(full[1]):
            imports[full[0].path] = src.read(full[0]).replace(full[1].path.encode(), low[1].path.encode())
            dropped[full[1].path] = low[1].path
    return imports, dropped


def shrink(src_path, out_path, min_side: int = MIN_SIDE) -> list:
    src = pck.read_pack(src_path)
    if src.get(MARKER):
        raise ValueError(f"{src_path} was already reduced")
    replace, report = {}, []
    for e in src.entries:
        if not eligible(e.path):
            continue
        data = src.read(e)
        meta = ctex.info(data)
        if meta.mipmaps == 0 or max(meta.width, meta.height) < min_side:
            continue
        smaller = ctex.drop_top_mip(data)
        if smaller is None:
            continue
        replace[e.path] = smaller
        report.append({"path": e.path, "from": [meta.width, meta.height], "to": [max(1, meta.width >> 1), max(1, meta.height >> 1)],
                       "bytes_before": len(data), "bytes_after": len(smaller)})
    imports, dropped = _twins(src, replace)
    for path, used in dropped.items():
        replace.pop(path, None)
        report[:] = [r for r in report if r["path"] != path]
        report.append({"path": path, "same_as": used, "bytes_before": src.get(path).size, "bytes_after": 0})
    marker = json.dumps({"min_side": min_side, "reduced": len([r for r in report if "to" in r]), "shared": dropped}).encode()
    pck.write_pack(src, out_path, {**replace, **imports}, add=[(MARKER, marker)], keep=[e.path for e in src.entries if e.path not in dropped])
    return report


def main(argv: list) -> int:
    if len(argv) != 2:
        print(__doc__)
        return 2
    path = pathlib.Path(argv[1])
    tmp = path.with_name(path.name + ".tmp")
    before = path.stat().st_size
    report = shrink(path, tmp)
    os.replace(tmp, path)
    after = path.stat().st_size
    saved = sum(r["bytes_before"] - r["bytes_after"] for r in report)
    print(f"{path.name}: {len(report)} textures one mip level smaller, {before / 1e6:.1f} -> {after / 1e6:.1f} MB (-{saved / 1e6:.1f} MB)")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
