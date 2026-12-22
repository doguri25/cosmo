"""Check the two web packs after a build: as Godot exported them, or as they ship (v4.8: a gzipped core
pack and add-ons per kind, tools/web/finish_web.py), unzipped and read as one.

Usage: python3 tools/web/check_packs.py build/web [game/.godot/imported]

  - index.pck (desktop) holds only S3TC/BPTC textures, index.mobile.pck (phones) only ETC2/ASTC,
    and every texture remap in a pack points at a file in that pack.
  - Desktop textures are byte for byte the import cache: nothing reduced leaks into the desktop pack.
  - Mobile textures are the import cache too, except mipmapped ones with a side of at least
    mobile_pack.MIN_SIDE px, which are exactly one level smaller; none is then above
    MOBILE_MAX_SIDE px.
  - Every other file is the same in both packs (one build), all mobile packs together fit their budget
    (unzipped) and the whole site fits GitHub Pages.
  - As shipped: every file index.html names is there under its content's name with the sizes it gives,
    nothing else as large lies around, a core pack fits its budget (what a player downloads before the
    title, with the engine), and every pack a planet needs is one that exists.
"""
from __future__ import annotations

import gzip
import hashlib
import json
import os
import pathlib
import re
import shutil
import sys
import tempfile

sys.path.insert(0, str(pathlib.Path(__file__).parent))
import ctex  # noqa: E402
import mobile_pack  # noqa: E402
import pck  # noqa: E402

DESKTOP_PACK = "index.pck"
MOBILE_PACK = "index.mobile.pck"
FEATURES = {"desktop": {"s3tc", "bptc"}, "mobile": {"etc2", "astc"}}
MOBILE_BUDGET_MB = 180.0       # all mobile packs, unzipped (v4.3: 173.5 MB, docs/perf/v4.3-mobile.md)
CORE_BUDGET_MB = {"mobile": 60.0, "desktop": 110.0}   # v4.8: a core pack as shipped (gzipped)
SITE_LIMIT_MB = 1000.0         # GitHub Pages: published sites may be no larger than 1 GB
MOBILE_MAX_SIDE = 1024         # no mipmapped phone texture above this (one level below the 2048 sources)
_VRAM = re.compile(r"\.(s3tc|bptc|etc2|astc)\.ctex$")
_REMAP = re.compile(r'^path(?:\.(\w+))?="res://([^"]+)"', re.M)
MB = 1e6


def content_name(plain: str, digest: str) -> str:
    """v4.4 #6: the shipped name of a large file: index.pck.gz -> index.<digest>.pck.gz (finish_web.py)."""
    gz = ".gz" if plain.endswith(".gz") else ""
    stem, ext = plain.removesuffix(gz).rsplit(".", 1)
    return f"{stem}.{digest}.{ext}{gz}"


def digest(path) -> str:
    """The content part of a shipped name."""
    h = hashlib.sha256()
    with open(path, "rb") as fh:
        for chunk in iter(lambda: fh.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()[:10]


def find_file(web_dir, plain: str) -> pathlib.Path:
    """The file as exported (plain name) or as shipped (content name, finish_web.py)."""
    web_dir = pathlib.Path(web_dir)
    if (web_dir / plain).is_file():
        return web_dir / plain
    found = sorted(p for p in web_dir.iterdir() if p.is_file() and re.fullmatch(re.escape(content_name(plain, "@")).replace("@", "[0-9a-f]{10}"), p.name))
    return found[0] if len(found) == 1 else web_dir / plain


_BUILD_TAG = re.compile(r'<script id="exo-build" type="application/json">(.*?)</script>', re.S)


def build_info(web_dir) -> dict | None:
    """What index.html says this build ships; None before finish_web.py has filled it in."""
    index = pathlib.Path(web_dir) / "index.html"
    m = _BUILD_TAG.search(index.read_text(encoding="utf-8")) if index.is_file() else None
    info = json.loads(m.group(1)) if m else {}
    return info if "engine" in info and "packs" in info else None


class Shipped:
    """A core pack and its add-ons, read as the one pack Godot exported."""

    def __init__(self, parts: list):
        self.parts = parts
        self.godot = parts[0].godot
        self._home = {e.path: p for p in parts for e in p.entries}
        self.entries = [e for p in parts for e in p.entries]

    def get(self, path: str) -> pck.Entry | None:
        return self._home[path].get(path) if path in self._home else None

    def read(self, entry: pck.Entry) -> bytes:
        return self._home[entry.path].read(entry)

    @property
    def total_size(self) -> int:
        return sum(p.total_size for p in self.parts)


def pack_files(info: dict, kind: str) -> dict:
    """{pack name: {file, size, gz}} of one kind of device, "core" first."""
    pack = info["packs"][kind]
    return {"core": {k: pack[k] for k in ("file", "size", "gz")}, **pack["addons"]}


def open_shipped(web_dir, info: dict, kind: str, work) -> Shipped:
    """Unzips a kind's packs into `work` and reads them as one."""
    parts = []
    for name, f in pack_files(info, kind).items():
        out = pathlib.Path(work) / f"{kind}.{name}.pck"
        with gzip.open(pathlib.Path(web_dir) / f["file"]) as src, open(out, "wb") as dst:
            shutil.copyfileobj(src, dst, 1 << 20)
        if out.stat().st_size != f["size"]:
            raise ValueError(f"{f['file']} unzips to {out.stat().st_size} bytes, index.html says {f['size']}")
        parts.append(pck.read_pack(out))
    return Shipped(parts)


def check_names(web_dir, info: dict) -> list:
    """The shipped files against index.html: names, sizes, nothing missing, nothing left over."""
    web_dir = pathlib.Path(web_dir)
    bad: list = []
    named = {info["engine"]["file"]: info["engine"]}
    for kind in info["packs"]:
        named.update({f["file"]: f for f in pack_files(info, kind).values()})
        for owner, packs in [*info["planets"].items(), ("the warp", info["ship"])]:
            for name in packs:
                if name not in info["packs"][kind]["addons"]:
                    bad.append(f"{owner} needs the {kind} pack {name}, which does not exist")
    for name, f in named.items():
        path = web_dir / name
        if not path.is_file():
            bad.append(f"{name} is missing")
        elif path.stat().st_size != f["gz"]:
            bad.append(f"{name} is {path.stat().st_size} bytes, index.html says {f['gz']}")
        elif digest(path) not in name:
            bad.append(f"{name} is not named after its content")
    for path in web_dir.rglob("*"):
        if re.search(r"\.(pck|wasm)(\.gz)?$", path.name) and path.relative_to(web_dir).as_posix() not in named:
            bad.append(f"{path.relative_to(web_dir)} ships, but no page asks for it")
    return bad


def _is_texture(path: str) -> bool:
    return path.startswith(".godot/imported/") and path.endswith((".ctex", ".ctexarray"))


def check(web_dir, imported_dir, mobile_budget_mb: float = MOBILE_BUDGET_MB, site_limit_mb: float = SITE_LIMIT_MB,
          core_budget_mb: dict = CORE_BUDGET_MB):
    with tempfile.TemporaryDirectory(prefix="exolens-packs-") as work:
        return _check(pathlib.Path(web_dir), pathlib.Path(imported_dir), work, mobile_budget_mb, site_limit_mb, core_budget_mb)


def _check(web_dir, imported_dir, work, mobile_budget_mb, site_limit_mb, core_budget_mb):
    bad: list = []
    packs = {}
    info = build_info(web_dir)
    if info:
        bad += check_names(web_dir, info)
    for kind, name in (("desktop", DESKTOP_PACK), ("mobile", MOBILE_PACK)):
        try:
            packs[kind] = open_shipped(web_dir, info, kind, work) if info else pck.read_pack(web_dir / name)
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
                if mobile_pack.eligible(e.path) and meta.mipmaps and max(meta.width, meta.height) >= mobile_pack.MIN_SIDE:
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
    if info:
        summary["engine_gz_mb"] = info["engine"]["gz"] / MB
        for kind in packs:
            files = pack_files(info, kind)
            summary[f"{kind}_core_gz_mb"] = files["core"]["gz"] / MB
            summary[f"{kind}_gz_mb"] = sum(f["gz"] for f in files.values()) / MB
            if summary[f"{kind}_core_gz_mb"] > core_budget_mb[kind]:
                bad.append(f"the {kind} core pack ships as {summary[f'{kind}_core_gz_mb']:.1f} MB, over its {core_budget_mb[kind]:.0f} MB budget")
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
        if "engine_gz_mb" in summary:
            print(f"as shipped: engine {summary['engine_gz_mb']:.1f} MB; " + "; ".join(
                f"{k} core {summary[f'{k}_core_gz_mb']:.1f} of {summary[f'{k}_gz_mb']:.1f} MB" for k in ("desktop", "mobile")))
    for f in found:
        print("FAIL", f)
    print("PACKS OK" if not found else f"PACKS FAILED ({len(found)})")
    return 1 if found else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
