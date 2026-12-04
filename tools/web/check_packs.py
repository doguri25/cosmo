"""Check the two web packs after a build.

Usage: python3 tools/web/check_packs.py build/web [game/.godot/imported]

  - index.pck (desktop) holds only S3TC/BPTC textures, index.mobile.pck (phones) only ETC2/ASTC,
    and every texture remap in a pack points at a file in that pack.
  - Desktop textures are byte for byte the import cache: nothing reduced leaks into the desktop pack.
  - Mobile textures are the import cache too, except mipmapped ones with a side of at least
    mobile_pack.MIN_SIDE px, which are exactly one level smaller; none is then above
    MOBILE_MAX_SIDE px.
  - Every other file is the same in both packs (one build), the mobile pack fits its budget and the
    whole site fits GitHub Pages.
"""
from __future__ import annotations

import hashlib
import os
import pathlib
import re
import sys

sys.path.insert(0, str(pathlib.Path(__file__).parent))
import ctex  # noqa: E402
import mobile_pack  # noqa: E402
import pck  # noqa: E402

DESKTOP_PACK = "index.pck"
MOBILE_PACK = "index.mobile.pck"
FEATURES = {"desktop": {"s3tc", "bptc"}, "mobile": {"etc2", "astc"}}
MOBILE_BUDGET_MB = 180.0       # v4.3: 173.5 MB (design goal 150 MB, see docs/perf/v4.3-mobile.md)
SITE_LIMIT_MB = 1000.0         # GitHub Pages: published sites may be no larger than 1 GB
MOBILE_MAX_SIDE = 1024         # no mipmapped phone texture above this (one level below the 2048 sources)
_VRAM = re.compile(r"\.(s3tc|bptc|etc2|astc)\.ctex$")
_REMAP = re.compile(r'^path(?:\.(\w+))?="res://([^"]+)"', re.M)
MB = 1e6


def content_name(plain: str, digest: str) -> str:
    """v4.4 #6: the shipped name of a large file: index.pck -> index.<digest>.pck (finish_web.py)."""
    stem, ext = plain.rsplit(".", 1)
    return f"{stem}.{digest}.{ext}"


def find_file(web_dir, plain: str) -> pathlib.Path:
    """The file as exported (plain name) or as shipped (content name, finish_web.py)."""
    web_dir = pathlib.Path(web_dir)
    if (web_dir / plain).is_file():
        return web_dir / plain
    stem, ext = plain.rsplit(".", 1)
    found = sorted(p for p in web_dir.glob(f"{stem}.*.{ext}") if re.fullmatch(re.escape(stem) + r"\.[0-9a-f]{10}\." + re.escape(ext), p.name))
    return found[0] if len(found) == 1 else web_dir / plain


def _is_texture(path: str) -> bool:
    return path.startswith(".godot/imported/") and path.endswith((".ctex", ".ctexarray"))


def check(web_dir, imported_dir, mobile_budget_mb: float = MOBILE_BUDGET_MB, site_limit_mb: float = SITE_LIMIT_MB):
    web_dir, imported_dir = pathlib.Path(web_dir), pathlib.Path(imported_dir)
    bad: list = []
    packs = {}
    for kind, name in (("desktop", DESKTOP_PACK), ("mobile", MOBILE_PACK)):
        try:
            packs[kind] = pck.read_pack(find_file(web_dir, name))
        except (OSError, ValueError) as e:
            bad.append(f"{kind} pack {name}: {e}")
    if len(packs) < 2:
        return bad, {}
    reduced = 0
    largest_mobile = 0
    for kind, p in packs.items():
        names = {e.path for e in p.entries}
        other = FEATURES["mobile" if kind == "desktop" else "desktop"]
        for e in p.entries:
            m = _VRAM.search(e.path)
            if m and m.group(1) in other:
                bad.append(f"{kind} pack holds a {m.group(1)} texture: {e.path}")
            if e.path.endswith(".import"):
                for feature, target in _REMAP.findall(p.read(e).decode("utf-8", "replace")):
                    if feature and feature not in FEATURES[kind]:
                        bad.append(f"{kind} pack: {e.path} remaps to {feature}")
                    if target not in names:
                        bad.append(f"{kind} pack: {e.path} points at {target}, which is not in the pack")
            if not _is_texture(e.path):
                continue
            src = imported_dir / pathlib.PurePosixPath(e.path).name
            if not src.is_file():
                bad.append(f"{kind} pack: {e.path} is not in the import cache (stale build?)")
                continue
            data = src.read_bytes()
            want = data
            if kind == "mobile":
                meta = ctex.info(data)
                if meta.mipmaps and max(meta.width, meta.height) >= mobile_pack.MIN_SIDE:
                    want = ctex.drop_top_mip(data) or data
                    reduced += want is not data
                if meta.mipmaps:
                    side = max(meta.width, meta.height) >> (1 if want is not data else 0)
                    largest_mobile = max(largest_mobile, side)
                    if side > MOBILE_MAX_SIDE:
                        bad.append(f"mobile pack: {e.path} is still {side} px after one level; add a size limit to its import")
            if hashlib.md5(want).digest() != e.md5 or len(want) != e.size:
                what = "one level smaller than" if want is not data else "the same as"
                bad.append(f"{kind} pack: {e.path} is not {what} the import cache")
    d = {e.path: e for e in packs["desktop"].entries}
    m = {e.path: e for e in packs["mobile"].entries}
    if mobile_pack.MARKER not in m or mobile_pack.MARKER in d:
        bad.append("only the mobile pack must carry the reduction marker (run tools/web/mobile_pack.py once)")
    for path in sorted(set(d) | set(m)):
        if _is_texture(path) or path.endswith(".import") or path == mobile_pack.MARKER:
            continue
        if path not in d or path not in m:
            bad.append(f"{path} is only in the {'desktop' if path in d else 'mobile'} pack")
        elif d[path].md5 != m[path].md5:
            bad.append(f"{path} differs between the packs (not from the same build)")
    summary = {
        "desktop_mb": packs["desktop"].total_size / MB,
        "mobile_mb": packs["mobile"].total_size / MB,
        "reduced": reduced,
        "largest_mobile": largest_mobile,
        "site_mb": sum(f.stat().st_size for f in web_dir.rglob("*") if f.is_file()) / MB,
    }
    if summary["mobile_mb"] > mobile_budget_mb:
        bad.append(f"mobile pack is {summary['mobile_mb']:.1f} MB, over its {mobile_budget_mb:.0f} MB budget")
    if summary["site_mb"] > site_limit_mb:
        bad.append(f"the site is {summary['site_mb']:.1f} MB, over the GitHub Pages limit of {site_limit_mb:.0f} MB")
    return bad, summary


def main(argv: list) -> int:
    if len(argv) not in (2, 3):
        print(__doc__)
        return 2
    root = pathlib.Path(__file__).resolve().parents[2]
    imported = pathlib.Path(argv[2]) if len(argv) == 3 else root / "game" / ".godot" / "imported"
    found, summary = check(argv[1], imported)
    if summary:
        print(f"desktop {summary['desktop_mb']:.1f} MB, mobile {summary['mobile_mb']:.1f} MB "
              f"({summary['reduced']} textures one level smaller, largest {summary['largest_mobile']} px), site {summary['site_mb']:.1f} MB")
    for f in found:
        print("FAIL", f)
    print("PACKS OK" if not found else f"PACKS FAILED ({len(found)})")
    return 1 if found else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
