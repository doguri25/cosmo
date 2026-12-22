"""Split an exported web pack into a core pack and the add-on packs of tools/pack_groups.gd.

Usage: python3 tools/web/split_pack.py <pack.pck> <groups.json> <out dir>
       (writes <out dir>/<pack name>.pck for "core" and every add-on, and checks them)

The game starts on the core pack alone; an add-on (a planet's maps, a creature, a sector's sky, the
city, the ship) is fetched and mounted before the scene that needs it. A file that ends up in no pack,
or in one that is not mounted, does not fail in the game: scripts ask ResourceLoader.exists() and fall
back to showing less. So verify() must pass, or the build stops:
  - the packs together hold exactly the files of the exported one, byte for byte, none of them twice;
  - every imported file sits with its .import (or in core);
  - what a planet needs (the game's own data: every model with its far version, the maps of every
    region, the sky, the ambience) is in core or in the packs listed for that planet;
  - what a scene or model loads by itself is in core or in its own pack.
"""
from __future__ import annotations

import hashlib
import json
import pathlib
import re
import sys

sys.path.insert(0, str(pathlib.Path(__file__).parent))
import pck  # noqa: E402

CORE = "core"
# what the engine reads at start, before anything else can be mounted
ENGINE_FILES = ["project.binary", ".godot/uid_cache.bin", ".godot/global_script_class_cache.cfg"]
SIDECARS = (".import", ".remap")
_TARGET = re.compile(r'^path(?:\.\w+)?="res://([^"]+)"', re.M)


def targets(pack: pck.Pack, entry: pck.Entry) -> list:
    """The files an .import or .remap file sends its source to."""
    return _TARGET.findall(pack.read(entry).decode("utf-8", "replace"))


def assign(src: pck.Pack, files: dict) -> dict:
    """{path in the pack: pack name}, from {source file: pack name}."""
    out = {e.path: files.get(e.path, CORE) for e in src.entries}
    wanted: dict = {}
    for e in src.entries:
        if e.path.endswith(SIDECARS):
            name = files.get(e.path.rsplit(".", 1)[0], CORE)
            out[e.path] = name
            for t in targets(src, e):
                wanted.setdefault(t, set()).add(name)
    for t, names in wanted.items():
        if t in out:
            out[t] = names.pop() if len(names) == 1 else CORE   # data two sources share is there for both
    return out


def split(src: pck.Pack, groups: dict, out_dir) -> dict:
    """Writes the packs of `src` into `out_dir`; {pack name: Pack}."""
    out_dir = pathlib.Path(out_dir)
    out_dir.mkdir(parents=True, exist_ok=True)
    where = assign(src, groups["files"])
    parts: dict = {CORE: []}
    for e in src.entries:
        parts.setdefault(where[e.path], []).append(e.path)
    return {name: pck.write_pack(src, out_dir / f"{name}.pck", {}, keep=paths if name == CORE else sorted(paths))
            for name, paths in parts.items()}


def verify(src: pck.Pack, parts: dict, groups: dict) -> list:
    """What is wrong with the split of `src` into `parts` ({pack name: file}); [] when nothing is."""
    bad: list = []
    whole = {e.path: e for e in src.entries}
    home: dict = {}       # path in the pack -> pack name
    packs = {name: pck.read_pack(f) for name, f in parts.items()}
    for name, p in packs.items():
        for e in p.entries:
            if e.path in home:
                bad.append(f"{e.path} is in two packs: {home[e.path]} and {name}")
                continue
            home[e.path] = name
            if e.path not in whole:
                bad.append(f"{e.path} ({name}) is not in the exported pack")
            elif e.md5 != whole[e.path].md5 or e.size != whole[e.path].size:
                bad.append(f"{e.path} ({name}) differs from the exported pack")
            elif hashlib.md5(p.read(e)).digest() != e.md5:
                bad.append(f"{e.path} ({name}): its contents do not match its checksum")
    for path in whole:
        if path not in home:
            bad.append(f"{path} is missing from every pack")
    for f in ENGINE_FILES:
        if f in home and home[f] != CORE:
            bad.append(f"{f} must be in core, not in {home[f]}")
    for name, p in packs.items():
        for e in p.entries:
            if e.path.endswith(SIDECARS):
                for t in targets(p, e):
                    if home.get(t, name) not in (name, CORE):
                        bad.append(f"{e.path} ({name}) points at {t}, which is in {home[t]}")

    def pack_of(source: str) -> str | None:
        """Where a source file ended up: itself, or its .import / .remap."""
        for path in (source,) + tuple(source + s for s in SIDECARS):
            if path in home:
                return home[path]
        return None

    for source, name in groups["files"].items():
        got = pack_of(source)
        if got is None:
            bad.append(f"{source} (for {name}) was not exported")
    for planet, needs in groups["needs"].items():
        mounted = {CORE, *groups["planets"].get(planet, [])}
        for name in mounted - set(packs):
            bad.append(f"{planet} needs the pack {name}, which does not exist")
        for source in needs:
            got = pack_of(source)
            if got is None:
                bad.append(f"{planet} needs {source}, which was not exported")
            elif got not in mounted:
                bad.append(f"{planet} needs {source}, but {got} is not one of its packs")
    for source, deps in groups["deps"].items():
        mine = pack_of(source) or CORE
        for d in deps:
            got = pack_of(d)
            if got is not None and got not in (mine, CORE):
                bad.append(f"{source} ({mine}) loads {d}, which is in {got}")
    return bad


def main(argv: list) -> int:
    if len(argv) != 4:
        print(__doc__)
        return 2
    src = pck.read_pack(argv[1])
    groups = json.loads(pathlib.Path(argv[2]).read_text(encoding="utf-8"))
    parts = split(src, groups, argv[3])
    found = verify(src, {n: p.path for n, p in parts.items()}, groups)
    for name, p in sorted(parts.items(), key=lambda kv: -kv[1].total_size):
        print(f"{p.total_size / 1e6:8.2f} MB  {len(p.entries):5d} files  {name}")
    for f in found:
        print("FAIL", f)
    print("SPLIT OK" if not found else f"SPLIT FAILED ({len(found)})")
    return 1 if found else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
