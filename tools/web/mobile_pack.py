"""Make the phone pack lighter: every mipmapped texture whose larger side is at least MIN_SIDE px
drops its top mip level (2048 -> 1024, 1024 -> 512). Textures without mipmaps (UI images, portraits,
panoramas, data maps) are left alone, and so is every other file.

Usage: python3 tools/web/mobile_pack.py build/web/index.mobile.pck   (rewrites it in place)

The reduced texture is the importer's own level 1, byte for byte, so nothing is re-encoded and the
desktop pack and the project's import settings are never touched.
"""
from __future__ import annotations

import json
import os
import pathlib
import sys

sys.path.insert(0, str(pathlib.Path(__file__).parent))
import ctex  # noqa: E402
import pck  # noqa: E402

MIN_SIDE = 1024
MARKER = ".godot/exolens_mobile_pack.json"     # written into the pack; Godot never reads it


def eligible(path: str) -> bool:
    return path.startswith(".godot/imported/") and path.endswith((".ctex", ".ctexarray"))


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
    marker = json.dumps({"min_side": min_side, "reduced": len(report)}).encode()
    pck.write_pack(src, out_path, replace, add=[(MARKER, marker)])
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
