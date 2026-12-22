"""Finish the web build after Godot's export (tools/build_web.sh runs it).

Usage: python3 tools/web/finish_web.py build/web build/pack_groups.json

  1. index.mobile.pck: mipmapped textures of 1024 px and more lose their top level (mobile_pack.py).
  2. v4.8: each pack is split into a core pack and add-ons (split_pack.py) by the groups
     tools/pack_groups.gd worked out from the game's data. The split must pass its checks (nothing lost,
     every planet has all it needs), or the build fails.
  3. Everything large ships gzipped (GitHub Pages does not compress .pck, and cuts nothing off .wasm for
     every browser): the loader (web/src/files.ts) unzips it. The same bytes make the same file, so a
     pack that is the same for computers and phones (maps, sounds) ships once.
  4. v4.4 (#6): the engine and the packs ship under content names (index.<sha256:10>.wasm.gz,
     index.<..>.pck.gz, index.mobile.<..>.pck.gz, packs/<name>.<..>.pck.gz). A page only ever asks for
     the files its own index.html names, so no HTTP cache (GitHub Pages max-age=600) can hand it another
     build's engine or pack, and an unchanged file keeps its name (and its stored copy) from one release
     to the next. Run again on a finished build, it first puts the exported files back together.
  5. v4.5 (v4.4 #4): the two audio worklets too (index.audio.worklet.<..>.js,
     index.audio.position.worklet.<..>.js). Godot's loader builds their paths from its base name, so
     index.js (loaded as index.js?v=<version>) is rewritten to ask for this build's names.
  6. Build version: VERSION plus a hash of the shipped files. It names the service worker's cache, so a
     new release replaces the old cache on the next reload. EXO_BUILD_VERSION overrides it.
  7. index.html gets the version, the engine's and the packs' files and sizes, and which add-ons each
     planet needs (<script id="exo-build">), and loads the engine as index.js?v=<version>.
  8. The PWA files from web/pwa/ (service worker, manifest, icons) are copied next to the game.
  9. check_packs.py must pass on what ships, or the build fails.
"""
from __future__ import annotations

import concurrent.futures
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
import check_packs  # noqa: E402
import mobile_pack  # noqa: E402
import pck  # noqa: E402
import split_pack  # noqa: E402

ROOT = pathlib.Path(__file__).resolve().parents[2]
ICONS = ["icon-192.png", "icon-512.png", "icon-maskable-512.png", "apple-touch-icon.png", "favicon-32.png"]
WORKLETS = ["index.audio.worklet.js", "index.audio.position.worklet.js"]
ENGINE = ["index.js"] + WORKLETS
KINDS = {"desktop": check_packs.DESKTOP_PACK, "mobile": check_packs.MOBILE_PACK}
WASM = "index.wasm"
ADDONS = "packs"      # the add-on packs' folder in the site
_BUILD_TAG = re.compile(r'(<script id="exo-build" type="application/json">)(.*?)(</script>)', re.S)
_LOADER = re.compile(r'<script src="index\.js(?:\?v=[^"]*)?"></script>')
# the worklet paths in Godot's locateFile (index.js), plain or with a content name: `${loadPath}.audio.worklet.js`
_WORKLET_PATH = re.compile(r"`\$\{loadPath\}(\.audio(?:\.position)?\.worklet)(?:\.[0-9a-f]{10})?\.js`")


# v4.9 P2: Godot asks for "explicit swap control", which Emscripten's glue answers with a hidden back
# buffer it copies to a canvas that keeps its picture (preserveDrawingBuffer): two copies of the whole
# screen a frame and two questions the CPU waits on. Godot draws the whole screen anew in one task, so
# the canvas's own back buffer does.
_BACK_BUFFER = "if(contextAttributes.explicitSwapControl&&!contextAttributes.renderViaOffscreenBackBuffer){contextAttributes.renderViaOffscreenBackBuffer=true}"
SHADERS = ROOT / "web" / "shaders"      # <kind>.json.gz: tools/web/record_shaders.mjs


class BuildError(RuntimeError):
    pass


# v4.9 P5: the engine's next frame waits while the GPU is some frames behind (web/src/gl/pace.ts)
_NEXT_FRAME = "function MainLoop_scheduler_rAF(){MainLoop.requestAnimationFrame(MainLoop.runner)}"
_PACED = "function MainLoop_scheduler_rAF(){(globalThis.__exolens_raf||MainLoop.requestAnimationFrame)(MainLoop.runner)}"


def paced_frames(js: str) -> str:
    if js.count(_NEXT_FRAME) == 1:
        return js.replace(_NEXT_FRAME, _PACED)
    if js.count(_PACED) == 1:
        return js   # (a finished build, finished again)
    raise BuildError("index.js does not ask for its next frame as expected (a new Godot?)")


def direct_canvas(js: str) -> str:
    if js.count(_BACK_BUFFER) == 1:
        return js.replace(_BACK_BUFFER, "/* v4.9: drawn straight to the canvas */")
    if "/* v4.9: drawn straight to the canvas */" in js:
        return js   # (a finished build, finished again)
    raise BuildError("index.js does not set up its hidden back buffer as expected (a new Godot?)")


def shell_files(worklets: list = WORKLETS) -> list:
    """Small files the service worker stores when it installs (the engine and the pack are stored on
    first use; the 192/512 px manifest icons are fetched by the browser when it installs the app).
    `worklets`: the audio worklets under the names this build ships them as."""
    return ["index.html", "index.js"] + list(worklets) + ["manifest.webmanifest", "icons/apple-touch-icon.png", "icons/favicon-32.png"]


def _worklet_path(name: str) -> str:
    """The path Godot's locateFile returns for a worklet file, from its base name "index"."""
    return "`${loadPath}" + name[len("index"):] + "`"


def _hash(web: pathlib.Path, html: str, pwa: pathlib.Path, shipped: list) -> str:
    h = hashlib.sha256()
    h.update(_LOADER.sub("", _BUILD_TAG.sub(r"\1\3", html)).encode("utf-8"))
    h.update("\n".join(sorted(shipped)).encode())       # content names: they say what is in the files
    for f in [web / n for n in ENGINE] + [pwa / "sw.js", pwa / "manifest.webmanifest"] + [pwa / "icons" / n for n in ICONS]:
        h.update(f.name.encode())
        h.update(f.read_bytes())
    return h.hexdigest()[:10]


def _gzip(src: pathlib.Path, web: pathlib.Path, plain: str) -> dict:
    """Ships `src` as <plain>.gz under its content name; what index.html says about it."""
    tmp = web / (plain + ".gz.tmp")
    tmp.parent.mkdir(exist_ok=True)
    with open(src, "rb") as fin, open(tmp, "wb") as raw, gzip.GzipFile("", "wb", 9, raw, mtime=0) as fout:   # no name, no time: the same bytes every time
        shutil.copyfileobj(fin, fout, 1 << 20)
    name = check_packs.content_name(plain + ".gz", check_packs.digest(tmp))
    entry = {"file": name, "size": src.stat().st_size, "gz": tmp.stat().st_size}
    os.replace(tmp, web / name)
    return entry


def _ship_shaders(web: pathlib.Path, shaders: pathlib.Path) -> dict:
    """The recorded shader sources, under content names like the packs."""
    out = {}
    for kind in KINDS:
        src = shaders / f"{kind}.json.gz"
        if not src.is_file():
            return {}
        data = src.read_bytes()
        plain = f"shaders/{kind}.json.gz"
        name = check_packs.content_name(plain, check_packs.digest(src))
        (web / name).parent.mkdir(exist_ok=True)
        (web / name).write_bytes(data)
        out[kind] = {"file": name, "size": len(gzip.decompress(data)), "gz": len(data)}
    return out


def _restore(web: pathlib.Path) -> None:
    """A finished build: back to the files Godot exported (idempotent)."""
    for plain in WORKLETS:
        f = check_packs.find_file(web, plain)
        if f.name != plain and f.is_file():
            os.replace(f, web / plain)
    info = check_packs.build_info(web)
    if not info or (web / WASM).is_file():
        return
    with gzip.open(web / info["engine"]["file"]) as src, open(web / WASM, "wb") as dst:
        shutil.copyfileobj(src, dst, 1 << 20)
    with tempfile.TemporaryDirectory(prefix="exolens-packs-") as work:
        for kind, plain in KINDS.items():
            whole = check_packs.open_shipped(web, info, kind, work)
            pck.create_pack(web / plain, [(e.path, whole.read(e)) for e in whole.entries], godot=whole.godot)
    (web / info["engine"]["file"]).unlink()
    for f in info.get("shaders", {}).values():
        (web / f["file"]).unlink(missing_ok=True)
    for kind in KINDS:
        for f in check_packs.pack_files(info, kind).values():
            (web / f["file"]).unlink(missing_ok=True)


def _ship(web: pathlib.Path, groups: dict) -> dict:
    """Splits and zips the exported files; what index.html says about them."""
    with tempfile.TemporaryDirectory(prefix="exolens-split-") as work, concurrent.futures.ThreadPoolExecutor(4) as pool:
        jobs = {(None, "engine"): pool.submit(_gzip, web / WASM, web, WASM)}
        seen: dict = {}        # content of an add-on -> its job: one file for both kinds of device
        for kind, plain in KINDS.items():
            src = pck.read_pack(web / plain)
            parts = split_pack.split(src, groups, pathlib.Path(work) / kind)
            found = split_pack.verify(src, {n: p.path for n, p in parts.items()}, groups)
            if found:
                raise BuildError(f"the split of the {kind} pack failed:\n  " + "\n  ".join(found))
            for name, p in parts.items():
                key = (name, check_packs.digest(p.path))
                if key not in seen:
                    # (a kind's own folder while zipping: two threads never write the same file)
                    seen[key] = pool.submit(_gzip, p.path, web, plain if name == split_pack.CORE else f"{ADDONS}/{name}.pck" if kind == "desktop" else f"{ADDONS}/{name}.mobile.pck")
                jobs[(kind, name)] = seen[key]
        done = {k: j.result() for k, j in jobs.items()}
    for plain in [WASM, *KINDS.values()]:
        (web / plain).unlink()
    return {"engine": done[(None, "engine")],
            "packs": {kind: {**done[(kind, split_pack.CORE)], "addons": {n: f for (k, n), f in sorted(done.items(), key=lambda kv: str(kv[0])) if k == kind and n != split_pack.CORE}}
                      for kind in KINDS},
            "planets": groups["planets"], "ship": groups["ship"]}


def finish(web, pwa, imported, groups: dict, base_version: str, version: str | None = None,
           mobile_budget_mb: float = check_packs.MOBILE_BUDGET_MB, core_budget_mb: dict = check_packs.CORE_BUDGET_MB, shaders=SHADERS) -> dict:
    web, pwa = pathlib.Path(web), pathlib.Path(pwa)
    _restore(web)
    loader = web / "index.js"
    js = _WORKLET_PATH.sub(lambda m: "`${loadPath}" + m.group(1) + ".js`", loader.read_text(encoding="utf-8"))
    for plain in WORKLETS:
        if js.count(_worklet_path(plain)) != 1:
            raise BuildError(f"index.js does not build the path of {plain} as {_worklet_path(plain)} (a new Godot?)")
    js = paced_frames(direct_canvas(js))
    loader.write_text(js, encoding="utf-8")
    index = web / "index.html"
    html = index.read_text(encoding="utf-8")
    if not _BUILD_TAG.search(html):
        raise BuildError('index.html has no <script id="exo-build"> (is game/web_shell.html up to date?)')
    if not _LOADER.search(html):
        raise BuildError('index.html has no <script src="index.js">')
    mobile = web / check_packs.MOBILE_PACK
    if pck.read_pack(mobile).get(mobile_pack.MARKER) is None:
        tmp = mobile.with_name(mobile.name + ".tmp")
        mobile_pack.shrink(mobile, tmp)
        os.replace(tmp, mobile)
    ships = _ship(web, groups)
    recorded = _ship_shaders(web, pathlib.Path(shaders))
    if recorded:
        ships["shaders"] = recorded
    names = [ships["engine"]["file"]] + [f["file"] for f in recorded.values()] + [f["file"] for kind in KINDS for f in check_packs.pack_files(ships, kind).values()]
    version = version or f"{base_version}-{_hash(web, html, pwa, names)}"
    info = {"version": version, **ships}
    html = _BUILD_TAG.sub(lambda m: m.group(1) + json.dumps(info, separators=(",", ":")) + m.group(3), html)
    # the engine loader runs before the page can wait for this build's worker: a URL per release
    html = _LOADER.sub(f'<script src="index.js?v={version}"></script>', html)
    index.write_text(html, encoding="utf-8")
    worklets = {plain: check_packs.content_name(plain, check_packs.digest(web / plain)) for plain in WORKLETS}
    sw = (pwa / "sw.js").read_text(encoding="utf-8")
    for key, value in (("__EXO_VERSION__", version), ("__EXO_SHELL__", json.dumps(shell_files(list(worklets.values()))))):
        if key not in sw:
            raise BuildError(f"web/pwa/sw.js has no {key}")
        sw = sw.replace(key, value)
    (web / "sw.js").write_text(sw, encoding="utf-8")
    shutil.copyfile(pwa / "manifest.webmanifest", web / "manifest.webmanifest")
    (web / "icons").mkdir(exist_ok=True)
    for n in ICONS:
        shutil.copyfile(pwa / "icons" / n, web / "icons" / n)
    for plain, name in worklets.items():   # last: the content names index.js asks for
        os.replace(web / plain, web / name)
        js = js.replace(_worklet_path(plain), _worklet_path(name))
    loader.write_text(js, encoding="utf-8")
    found, summary = check_packs.check(web, imported, mobile_budget_mb=mobile_budget_mb, core_budget_mb=core_budget_mb)
    if found:
        raise BuildError("pack checks failed:\n  " + "\n  ".join(found))
    return {"version": version, "info": info, **summary}


def main(argv: list) -> int:
    if len(argv) != 3:
        print(__doc__)
        return 2
    base = (ROOT / "VERSION").read_text().strip()
    groups = json.loads(pathlib.Path(argv[2]).read_text(encoding="utf-8"))
    try:
        r = finish(argv[1], ROOT / "web" / "pwa", ROOT / "game" / ".godot" / "imported", groups, base,
                   version=os.environ.get("EXO_BUILD_VERSION") or None)
    except BuildError as e:
        print(f"FAIL {e}")
        return 1
    print(f"web build {r['version']}: desktop packs {r['desktop_mb']:.1f} MB, mobile packs {r['mobile_mb']:.1f} MB "
          f"({r['reduced']} textures one level smaller), site {r['site_mb']:.1f} MB")
    for kind in KINDS:
        files = check_packs.pack_files(r["info"], kind)
        landing = [files[n]["gz"] for n in set(r["info"]["planets"].get("novaterra", []) + r["info"]["ship"])]
        print(f"  {kind}: engine {r['engine_gz_mb']:.1f} + core {r[f'{kind}_core_gz_mb']:.1f} MB to the title, "
              f"+ {sum(landing) / 1e6:.1f} MB to the first landing, {r[f'{kind}_gz_mb']:.1f} MB for every planet")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
