"""python3 -m pytest tools/web/test_finish_web.py"""
import json
import pathlib
import re
import sys

sys.path.insert(0, str(pathlib.Path(__file__).parent))
import finish_web  # noqa: E402
import mobile_pack  # noqa: E402
import pck  # noqa: E402
from test_mobile_pack import vram  # noqa: E402

HTML = """<!DOCTYPE html><html><head>
<link rel="manifest" href="manifest.webmanifest">
<script id="exo-build" type="application/json">{"version":"dev"}</script>
</head><body><script src="index.js"></script><script>window.GODOT_CONFIG = {"executable":"index","mainPack":"index.pck","fileSizes":{"index.pck":1,"index.wasm":2}};</script></body></html>
"""
SW = 'const BUILD = "__EXO_VERSION__";\nconst SHELL = __EXO_SHELL__;\nconst PACKS = __EXO_PACKS__;\nconst LARGE = __EXO_LARGE__;\n'


def setup(tmp_path):
    web = tmp_path / "web"
    web.mkdir()
    (web / "index.html").write_text(HTML, encoding="utf-8")
    for n in ("index.js", "index.audio.worklet.js", "index.audio.position.worklet.js"):
        (web / n).write_text("// " + n)
    (web / "index.wasm").write_bytes(b"\0asm" + b"\0" * 100)
    tex = ".godot/imported/a.png-1.etc2.ctex"
    cache = tmp_path / "imported"
    cache.mkdir()
    (cache / "a.png-1.etc2.ctex").write_bytes(vram(1024, 1024))
    (cache / "a.png-1.s3tc.ctex").write_bytes(vram(1024, 1024, fmt=17))
    common = [("project.binary", b"cfg")]
    pck.create_pack(web / "index.pck", common + [("a.png.import", b'[remap]\npath.s3tc="res://.godot/imported/a.png-1.s3tc.ctex"\n'),
                                                 (".godot/imported/a.png-1.s3tc.ctex", vram(1024, 1024, fmt=17))])
    pck.create_pack(web / "index.mobile.pck", common + [("a.png.import", b'[remap]\npath.etc2="res://' + tex.encode() + b'"\n'),
                                                        (tex, vram(1024, 1024))])
    pwa = tmp_path / "pwa"
    (pwa / "icons").mkdir(parents=True)
    (pwa / "sw.js").write_text(SW)
    (pwa / "manifest.webmanifest").write_text('{"name": "x"}')
    for n in finish_web.ICONS:
        (pwa / "icons" / n).write_bytes(b"\x89PNG fake " + n.encode())
    return web, pwa, cache


def build_info(web):
    html = (web / "index.html").read_text(encoding="utf-8")
    m = re.search(r'<script id="exo-build" type="application/json">(.*?)</script>', html, re.S)
    return json.loads(m.group(1))


def test_finish_reduces_the_mobile_pack_and_writes_the_pwa_files(tmp_path):
    web, pwa, cache = setup(tmp_path)
    finish_web.finish(web, pwa, cache, base_version="4.3.0", mobile_budget_mb=50.0)
    assert pck.read_pack(web / "index.mobile.pck").get(mobile_pack.MARKER) is not None
    info = build_info(web)
    assert re.fullmatch(r"4\.3\.0-[0-9a-f]{10}", info["version"])
    assert info["packs"] == {
        "desktop": {"file": "index.pck", "size": (web / "index.pck").stat().st_size},
        "mobile": {"file": "index.mobile.pck", "size": (web / "index.mobile.pck").stat().st_size},
    }
    sw = (web / "sw.js").read_text()
    assert "__EXO_" not in sw and f'const BUILD = "{info["version"]}";' in sw
    shell = json.loads(re.search(r"const SHELL = (\[.*?\]);", sw).group(1))
    assert "index.html" in shell and "index.js" in shell and "manifest.webmanifest" in shell
    assert "icons/apple-touch-icon.png" in shell and "icons/favicon-32.png" in shell
    assert not any(n.endswith((".pck", ".wasm")) for n in shell)      # big files are cached when first used
    assert not any("512" in n or "192" in n for n in shell)            # install-time icons: the browser fetches them
    assert json.loads(re.search(r"const PACKS = (\[.*?\]);", sw).group(1)) == ["index.pck", "index.mobile.pck"]
    assert json.loads(re.search(r"const LARGE = (\[.*?\]);", sw).group(1)) == ["index.wasm", "index.pck", "index.mobile.pck"]
    assert (web / "manifest.webmanifest").read_text() == '{"name": "x"}'
    for n in finish_web.ICONS:
        assert (web / "icons" / n).read_bytes() == (pwa / "icons" / n).read_bytes()


def test_engine_loader_url_names_the_build(tmp_path):
    # a plain <script> runs before the page can wait for the new worker: a new URL per release keeps
    # memory caches, the HTTP cache (max-age=600) and the old worker from handing out the old loader
    web, pwa, cache = setup(tmp_path)
    finish_web.finish(web, pwa, cache, base_version="4.3.0", mobile_budget_mb=50.0)
    v = build_info(web)["version"]
    html = (web / "index.html").read_text(encoding="utf-8")
    assert f'<script src="index.js?v={v}"></script>' in html and 'src="index.js"' not in html
    finish_web.finish(web, pwa, cache, base_version="4.3.0", version="4.3.0-other", mobile_budget_mb=50.0)
    html = (web / "index.html").read_text(encoding="utf-8")
    assert html.count("index.js?v=") == 1 and 'src="index.js?v=4.3.0-other"' in html


def test_finish_twice_changes_nothing(tmp_path):
    web, pwa, cache = setup(tmp_path)
    finish_web.finish(web, pwa, cache, base_version="4.3.0", mobile_budget_mb=50.0)
    first = {p.name: p.read_bytes() for p in web.iterdir() if p.is_file()}
    finish_web.finish(web, pwa, cache, base_version="4.3.0", mobile_budget_mb=50.0)
    assert {p.name: p.read_bytes() for p in web.iterdir() if p.is_file()} == first


def test_version_follows_the_content_and_can_be_forced(tmp_path):
    web, pwa, cache = setup(tmp_path)
    finish_web.finish(web, pwa, cache, base_version="4.3.0", mobile_budget_mb=50.0)
    v1 = build_info(web)["version"]
    (web / "index.js").write_text("// changed engine")
    finish_web.finish(web, pwa, cache, base_version="4.3.0", mobile_budget_mb=50.0)
    v2 = build_info(web)["version"]
    assert v2 != v1 and v2.startswith("4.3.0-")
    finish_web.finish(web, pwa, cache, base_version="4.3.0", version="4.3.0-test2", mobile_budget_mb=50.0)
    assert build_info(web)["version"] == "4.3.0-test2"
    assert 'const BUILD = "4.3.0-test2";' in (web / "sw.js").read_text()


def test_a_bad_pack_fails_the_build(tmp_path):
    web, pwa, cache = setup(tmp_path)
    (cache / "a.png-1.s3tc.ctex").write_bytes(vram(512, 512, fmt=17))      # desktop pack no longer matches the cache
    try:
        finish_web.finish(web, pwa, cache, base_version="4.3.0", mobile_budget_mb=50.0)
    except finish_web.BuildError as e:
        assert "desktop" in str(e)
    else:
        raise AssertionError("finish must fail when the pack checks fail")
