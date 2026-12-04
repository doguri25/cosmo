"""Finish the web build after Godot's export (tools/build_web.sh runs it).

Usage: python3 tools/web/finish_web.py build/web

  1. index.mobile.pck: mipmapped textures of 1024 px and more lose their top level (mobile_pack.py).
  2. Build version: VERSION plus a hash of the shipped files. It names the service worker's cache, so a
     new release replaces the old cache on the next reload. EXO_BUILD_VERSION overrides it.
  3. index.html gets the version, the engine's and both packs' files and sizes (<script id="exo-build">),
     which the loading shell uses to pick a pack and show progress, and loads the engine as
     index.js?v=<version>.
  4. The PWA files from web/pwa/ (service worker, manifest, icons) are copied next to the game.
  5. check_packs.py must pass, or the build fails.
  6. v4.4 (#6): the engine and the packs ship under content names (index.<sha256:10>.wasm,
     index.<..>.pck, index.mobile.<..>.pck). A page only ever asks for the files its own index.html
     names, so no HTTP cache (GitHub Pages max-age=600) can hand it another build's engine or pack, and
     an unchanged file keeps its name (and its stored copy) from one release to the next.
     Run again on a finished build, it first gives the files their exported names back.
"""
from __future__ import annotations

import hashlib
import json
import os
import pathlib
import re
import shutil
import sys

sys.path.insert(0, str(pathlib.Path(__file__).parent))
import check_packs  # noqa: E402
import mobile_pack  # noqa: E402
import pck  # noqa: E402

ROOT = pathlib.Path(__file__).resolve().parents[2]
ICONS = ["icon-192.png", "icon-512.png", "icon-maskable-512.png", "apple-touch-icon.png", "favicon-32.png"]
ENGINE = ["index.js", "index.audio.worklet.js", "index.audio.position.worklet.js"]
PACKS = [check_packs.DESKTOP_PACK, check_packs.MOBILE_PACK]
LARGE = ["index.wasm"] + PACKS
_BUILD_TAG = re.compile(r'(<script id="exo-build" type="application/json">)(.*?)(</script>)', re.S)
_LOADER = re.compile(r'<script src="index\.js(?:\?v=[^"]*)?"></script>')


class BuildError(RuntimeError):
    pass


def shell_files() -> list:
    """Small files the service worker stores when it installs (the engine and the pack are stored on
    first use; the 192/512 px manifest icons are fetched by the browser when it installs the app)."""
    return ["index.html"] + ENGINE + ["manifest.webmanifest", "icons/apple-touch-icon.png", "icons/favicon-32.png"]


def _hash(web: pathlib.Path, html: str, pwa: pathlib.Path) -> str:
    h = hashlib.sha256()
    h.update(_LOADER.sub("", _BUILD_TAG.sub(r"\1\3", html)).encode("utf-8"))
    files = [web / n for n in ENGINE + LARGE] + [pwa / "sw.js", pwa / "manifest.webmanifest"] + [pwa / "icons" / n for n in ICONS]
    for f in files:
        h.update(f.name.encode())
        with open(f, "rb") as fh:
            for chunk in iter(lambda: fh.read(1 << 20), b""):
                h.update(chunk)
    return h.hexdigest()[:10]


def _digest(f: pathlib.Path) -> str:
    h = hashlib.sha256()
    with open(f, "rb") as fh:
        for chunk in iter(lambda: fh.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()[:10]


def finish(web, pwa, imported, base_version: str, version: str | None = None,
           mobile_budget_mb: float = check_packs.MOBILE_BUDGET_MB) -> dict:
    web, pwa = pathlib.Path(web), pathlib.Path(pwa)
    for plain in LARGE:   # a finished build: back to the exported names first (idempotent)
        f = check_packs.find_file(web, plain)
        if f.name != plain and f.is_file():
            os.replace(f, web / plain)
    mobile = web / check_packs.MOBILE_PACK
    if pck.read_pack(mobile).get(mobile_pack.MARKER) is None:
        tmp = mobile.with_name(mobile.name + ".tmp")
        mobile_pack.shrink(mobile, tmp)
        os.replace(tmp, mobile)
    index = web / "index.html"
    html = index.read_text(encoding="utf-8")
    if not _BUILD_TAG.search(html):
        raise BuildError('index.html has no <script id="exo-build"> (is game/web_shell.html up to date?)')
    version = version or f"{base_version}-{_hash(web, html, pwa)}"
    shipped = {plain: check_packs.content_name(plain, _digest(web / plain)) for plain in LARGE}
    entry = lambda plain: {"file": shipped[plain], "size": (web / plain).stat().st_size}  # noqa: E731
    info = {"version": version, "engine": entry("index.wasm"), "packs": {
        "desktop": entry(check_packs.DESKTOP_PACK),
        "mobile": entry(check_packs.MOBILE_PACK),
    }}
    html = _BUILD_TAG.sub(lambda m: m.group(1) + json.dumps(info, separators=(",", ":")) + m.group(3), html)
    # the engine loader runs before the page can wait for this build's worker: a URL per release
    if not _LOADER.search(html):
        raise BuildError('index.html has no <script src="index.js">')
    html = _LOADER.sub(f'<script src="index.js?v={version}"></script>', html)
    index.write_text(html, encoding="utf-8")
    sw = (pwa / "sw.js").read_text(encoding="utf-8")
    for key, value in (("__EXO_VERSION__", version), ("__EXO_SHELL__", json.dumps(shell_files()))):
        if key not in sw:
            raise BuildError(f"web/pwa/sw.js has no {key}")
        sw = sw.replace(key, value)
    (web / "sw.js").write_text(sw, encoding="utf-8")
    shutil.copyfile(pwa / "manifest.webmanifest", web / "manifest.webmanifest")
    (web / "icons").mkdir(exist_ok=True)
    for n in ICONS:
        shutil.copyfile(pwa / "icons" / n, web / "icons" / n)
    found, summary = check_packs.check(web, imported, mobile_budget_mb=mobile_budget_mb)
    if found:
        raise BuildError("pack checks failed:\n  " + "\n  ".join(found))
    for plain, name in shipped.items():   # last: the content names the build info gives
        os.replace(web / plain, web / name)
    return {"version": version, **summary}


def main(argv: list) -> int:
    if len(argv) != 2:
        print(__doc__)
        return 2
    base = (ROOT / "VERSION").read_text().strip()
    try:
        r = finish(argv[1], ROOT / "web" / "pwa", ROOT / "game" / ".godot" / "imported", base,
                   version=os.environ.get("EXO_BUILD_VERSION") or None)
    except BuildError as e:
        print(f"FAIL {e}")
        return 1
    print(f"web build {r['version']}: desktop pack {r['desktop_mb']:.1f} MB, mobile pack {r['mobile_mb']:.1f} MB "
          f"({r['reduced']} textures one level smaller), site {r['site_mb']:.1f} MB")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
