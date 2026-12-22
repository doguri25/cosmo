"""python3 -m pytest tools/web/test_finish_web.py"""
import gzip
import hashlib
import json
import pathlib
import re
import sys

import pytest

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
GROUPS = {"files": {"b.png": "fauna.moth", "assets/terrain/pyro_h.bin": "planet.pyro"},
          "planets": {"pyro": ["planet.pyro", "fauna.moth"]}, "ship": [], "deps": {},
          "needs": {"pyro": ["b.png", "assets/terrain/pyro_h.bin"]}}
SW = 'const BUILD = "__EXO_VERSION__";\nconst SHELL = __EXO_SHELL__;\n'
# the engine loader's locateFile, as Godot 4.7 exports it: the worklets' paths are built from loadPath
ENGINE_JS = """// index.js
'locateFile': function (path) {
	if (!path.startsWith('godot.')) {
		return path;
	} else if (path.endsWith('.audio.worklet.js')) {
		return `${loadPath}.audio.worklet.js`;
	} else if (path.endsWith('.audio.position.worklet.js')) {
		return `${loadPath}.audio.position.worklet.js`;
	} else if (path.endsWith('.js')) {
		return `${loadPath}.js`;
	}
}
if(contextAttributes.explicitSwapControl&&!contextAttributes.renderViaOffscreenBackBuffer){contextAttributes.renderViaOffscreenBackBuffer=true}
MainLoop.scheduler=function MainLoop_scheduler_rAF(){MainLoop.requestAnimationFrame(MainLoop.runner)};MainLoop.method="rAF";
"""
WORKLETS = ("index.audio.worklet.js", "index.audio.position.worklet.js")


def setup(tmp_path):
    web = tmp_path / "web"
    web.mkdir()
    (web / "index.html").write_text(HTML, encoding="utf-8")
    (web / "index.js").write_text(ENGINE_JS)
    for n in WORKLETS:
        (web / n).write_text("// " + n)
    (web / "index.wasm").write_bytes(b"\0asm" + b"\0" * 100)
    tex = ".godot/imported/a.png-1.etc2.ctex"
    cache = tmp_path / "imported"
    cache.mkdir()
    (cache / "a.png-1.etc2.ctex").write_bytes(vram(1024, 1024))
    (cache / "a.png-1.s3tc.ctex").write_bytes(vram(1024, 1024, fmt=17))
    common = [("project.binary", b"cfg"), (".godot/uid_cache.bin", b"uids"), ("assets/terrain/pyro_h.bin", b"height" * 500)]
    pck.create_pack(web / "index.pck", common + [("a.png.import", b'[remap]\npath.s3tc="res://.godot/imported/a.png-1.s3tc.ctex"\n'),
                                                 (".godot/imported/a.png-1.s3tc.ctex", vram(1024, 1024, fmt=17))])
    pck.create_pack(web / "index.mobile.pck", common + [("a.png.import", b'[remap]\npath.etc2="res://' + tex.encode() + b'"\n'),
                                                        (tex, vram(1024, 1024))])
    # an add-on with a texture (one per kind of device) and one without (the same for both)
    for kind, name in (("s3tc", "index.pck"), ("etc2", "index.mobile.pck")):
        p = pck.read_pack(web / name)
        f = f"b.png-2.{kind}.ctex"
        data = vram(64, 64, fmt=17 if kind == "s3tc" else 30)
        (cache / f).write_bytes(data)
        pck.create_pack(web / name, [(e.path, p.read(e)) for e in p.entries] + [
            ("b.png.import", f'[remap]\npath.{kind}="res://.godot/imported/{f}"\n'.encode()), (f".godot/imported/{f}", data)])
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


def unzipped(web, entry, tmp_path):
    out = tmp_path / "unzipped.pck"
    out.write_bytes(gzip.decompress((web / entry["file"]).read_bytes()))
    return pck.read_pack(out)


def test_finish_reduces_the_mobile_pack_and_writes_the_pwa_files(tmp_path):
    web, pwa, cache = setup(tmp_path)
    finish_web.finish(web, pwa, cache, GROUPS, base_version="4.3.0", mobile_budget_mb=50.0, shaders=tmp_path / "none")
    info = build_info(web)
    assert unzipped(web, info["packs"]["mobile"], tmp_path).get(mobile_pack.MARKER) is not None
    assert re.fullmatch(r"4\.3\.0-[0-9a-f]{10}", info["version"])
    assert set(info["packs"]) == {"desktop", "mobile"}
    for kind, stem in (("desktop", "index"), ("mobile", "index.mobile")):
        e = info["packs"][kind]
        assert re.fullmatch(re.escape(stem) + r"\.[0-9a-f]{10}\.pck\.gz", e["file"]) and e["gz"] == (web / e["file"]).stat().st_size
        assert e["size"] == len(gzip.decompress((web / e["file"]).read_bytes()))
    sw = (web / "sw.js").read_text()
    assert "__EXO_" not in sw and f'const BUILD = "{info["version"]}";' in sw
    shell = json.loads(re.search(r"const SHELL = (\[.*?\]);", sw).group(1))
    assert "index.html" in shell and "index.js" in shell and "manifest.webmanifest" in shell
    assert "icons/apple-touch-icon.png" in shell and "icons/favicon-32.png" in shell
    assert not any(n.endswith((".pck.gz", ".wasm.gz")) for n in shell)      # big files are cached when first used
    assert not any("512" in n or "192" in n for n in shell)            # install-time icons: the browser fetches them
    # the worker never touches the engine or the packs (the page stores them): no lists of them
    assert "index.pck" not in sw and "index.wasm" not in sw
    assert (web / "manifest.webmanifest").read_text() == '{"name": "x"}'
    for n in finish_web.ICONS:
        assert (web / "icons" / n).read_bytes() == (pwa / "icons" / n).read_bytes()


def test_engine_loader_url_names_the_build(tmp_path):
    # a plain <script> runs before the page can wait for the new worker: a new URL per release keeps
    # memory caches, the HTTP cache (max-age=600) and the old worker from handing out the old loader
    web, pwa, cache = setup(tmp_path)
    finish_web.finish(web, pwa, cache, GROUPS, base_version="4.3.0", mobile_budget_mb=50.0, shaders=tmp_path / "none")
    v = build_info(web)["version"]
    html = (web / "index.html").read_text(encoding="utf-8")
    assert f'<script src="index.js?v={v}"></script>' in html and 'src="index.js"' not in html
    finish_web.finish(web, pwa, cache, GROUPS, base_version="4.3.0", version="4.3.0-other", mobile_budget_mb=50.0, shaders=tmp_path / "none")
    html = (web / "index.html").read_text(encoding="utf-8")
    assert html.count("index.js?v=") == 1 and 'src="index.js?v=4.3.0-other"' in html


def test_finish_twice_changes_nothing(tmp_path):
    web, pwa, cache = setup(tmp_path)
    finish_web.finish(web, pwa, cache, GROUPS, base_version="4.3.0", mobile_budget_mb=50.0, shaders=tmp_path / "none")
    first = {p.relative_to(web): p.read_bytes() for p in web.rglob("*") if p.is_file()}
    finish_web.finish(web, pwa, cache, GROUPS, base_version="4.3.0", mobile_budget_mb=50.0, shaders=tmp_path / "none")
    assert {p.relative_to(web): p.read_bytes() for p in web.rglob("*") if p.is_file()} == first


def test_version_follows_the_content_and_can_be_forced(tmp_path):
    web, pwa, cache = setup(tmp_path)
    finish_web.finish(web, pwa, cache, GROUPS, base_version="4.3.0", mobile_budget_mb=50.0, shaders=tmp_path / "none")
    v1 = build_info(web)["version"]
    (web / "index.js").write_text(ENGINE_JS + "// changed engine")
    finish_web.finish(web, pwa, cache, GROUPS, base_version="4.3.0", mobile_budget_mb=50.0, shaders=tmp_path / "none")
    v2 = build_info(web)["version"]
    assert v2 != v1 and v2.startswith("4.3.0-")
    finish_web.finish(web, pwa, cache, GROUPS, base_version="4.3.0", version="4.3.0-test2", mobile_budget_mb=50.0, shaders=tmp_path / "none")
    assert build_info(web)["version"] == "4.3.0-test2"
    assert 'const BUILD = "4.3.0-test2";' in (web / "sw.js").read_text()


def test_a_bad_pack_fails_the_build(tmp_path):
    web, pwa, cache = setup(tmp_path)
    (cache / "a.png-1.s3tc.ctex").write_bytes(vram(512, 512, fmt=17))      # desktop pack no longer matches the cache
    try:
        finish_web.finish(web, pwa, cache, GROUPS, base_version="4.3.0", mobile_budget_mb=50.0, shaders=tmp_path / "none")
    except finish_web.BuildError as e:
        assert "desktop" in str(e)
    else:
        raise AssertionError("finish must fail when the pack checks fail")


def _sha10(f):
    import hashlib
    return hashlib.sha256(f.read_bytes()).hexdigest()[:10]


def test_large_files_ship_under_content_names(tmp_path):
    # v4.4 #6: the page asks only for the files its index.html names, so a stale HTTP cache (GitHub
    # Pages max-age=600) cannot mix builds, and an unchanged file keeps its name (and its stored copy)
    web, pwa, cache = setup(tmp_path)
    finish_web.finish(web, pwa, cache, GROUPS, base_version="4.4.0", mobile_budget_mb=50.0, shaders=tmp_path / "none")
    info = build_info(web)
    for plain in ("index.wasm", "index.pck", "index.mobile.pck"):
        assert not (web / plain).exists(), f"{plain} still ships under its plain name"
    files = [info["engine"]["file"], info["packs"]["desktop"]["file"], info["packs"]["mobile"]["file"]]
    assert re.fullmatch(r"index\.[0-9a-f]{10}\.wasm\.gz", files[0])
    for f in files:
        assert (web / f).is_file() and f.split(".")[-3] == _sha10(web / f), f"{f} is named after its content"
    assert info["engine"]["gz"] == (web / files[0]).stat().st_size
    assert gzip.decompress((web / files[0]).read_bytes()) == b"\0asm" + b"\0" * 100
    # a new release with the same engine and packs (only index.js changed): same names
    (web / "index.js").write_text(ENGINE_JS + "// changed loader")
    finish_web.finish(web, pwa, cache, GROUPS, base_version="4.4.0", mobile_budget_mb=50.0, shaders=tmp_path / "none")
    info2 = build_info(web)
    assert info2["version"] != info["version"]
    assert [info2["engine"]["file"], info2["packs"]["desktop"]["file"], info2["packs"]["mobile"]["file"]] == files
    assert sorted(p.name for p in web.glob("index*.pck*")) == sorted(files[1:]), "one file per pack"
    # a changed engine gets a new name
    (web / files[0]).write_bytes(gzip.compress(b"\0asm" + b"\1" * 100))
    finish_web.finish(web, pwa, cache, GROUPS, base_version="4.4.0", mobile_budget_mb=50.0, shaders=tmp_path / "none")
    info3 = build_info(web)
    assert info3["engine"]["file"] != files[0] and (web / info3["engine"]["file"]).is_file()
    assert len(list(web.glob("index*.wasm*"))) == 1


def test_audio_worklets_ship_under_content_names(tmp_path):
    # v4.5 (v4.4 #4): the engine loader (index.js?v=<version>) names this build's worklets, so no HTTP
    # cache (max-age=600) can hand a new engine an old worklet
    web, pwa, cache = setup(tmp_path)
    finish_web.finish(web, pwa, cache, GROUPS, base_version="4.5.0", mobile_budget_mb=50.0, shaders=tmp_path / "none")
    js = (web / "index.js").read_text()
    shell = json.loads(re.search(r"const SHELL = (\[.*?\]);", (web / "sw.js").read_text()).group(1))
    shipped = []
    for plain in WORKLETS:
        name = finish_web.check_packs.content_name(plain, _sha10_text("// " + plain))
        shipped.append(name)
        assert (web / name).is_file() and not (web / plain).exists(), f"{plain} ships as {name}"
        assert "`${loadPath}" + name[len("index"):] + "`" in js, f"the engine loader asks for {name}"
        assert "`${loadPath}" + plain[len("index"):] + "`" not in js
        assert name in shell and plain not in shell, "the worker stores the shipped worklet"
    assert "`${loadPath}.js`" in js, "the loader's other paths are left alone"
    # a changed worklet gets a new name, and only one file per worklet ships
    (web / shipped[0]).write_text("// a new worklet")
    finish_web.finish(web, pwa, cache, GROUPS, base_version="4.5.0", mobile_budget_mb=50.0, shaders=tmp_path / "none")
    name = finish_web.check_packs.content_name(WORKLETS[0], _sha10_text("// a new worklet"))
    assert name != shipped[0] and (web / name).is_file()
    assert len(list(web.glob("index.audio.worklet.*.js"))) == 1
    assert "`${loadPath}" + name[len("index"):] + "`" in (web / "index.js").read_text()
    assert (web / shipped[1]).is_file(), "an unchanged worklet keeps its name"


def test_an_engine_loader_without_the_worklet_paths_fails_the_build(tmp_path):
    # a new Godot that builds the paths another way would ship worklets nobody asks for (no sound)
    web, pwa, cache = setup(tmp_path)
    (web / "index.js").write_text("// a loader with other paths")
    try:
        finish_web.finish(web, pwa, cache, GROUPS, base_version="4.5.0", mobile_budget_mb=50.0, shaders=tmp_path / "none")
    except finish_web.BuildError as e:
        assert "worklet" in str(e)
    else:
        raise AssertionError("finish must fail when index.js does not name the worklets")


def _sha10_text(t):
    import hashlib
    return hashlib.sha256(t.encode()).hexdigest()[:10]


def test_add_ons_ship_apart_from_the_core_pack(tmp_path):
    # v4.8: the game starts on the core pack; what a planet needs is listed for the loader
    web, pwa, cache = setup(tmp_path)
    finish_web.finish(web, pwa, cache, GROUPS, base_version="4.8.0", mobile_budget_mb=50.0, shaders=tmp_path / "none")
    info = build_info(web)
    assert info["planets"] == GROUPS["planets"] and info["ship"] == []
    d, m = info["packs"]["desktop"], info["packs"]["mobile"]
    assert set(d["addons"]) == set(m["addons"]) == {"planet.pyro", "fauna.moth"}
    assert d["addons"]["planet.pyro"] == m["addons"]["planet.pyro"], "the same for every device: one file"
    assert d["addons"]["fauna.moth"]["file"] != m["addons"]["fauna.moth"]["file"], "textures differ"
    for e in list(d["addons"].values()) + list(m["addons"].values()):
        assert re.fullmatch(r"packs/[a-z.]+\.[0-9a-f]{10}\.pck\.gz", e["file"]) and (web / e["file"]).stat().st_size == e["gz"]
    assert {e.path for e in unzipped(web, m["addons"]["planet.pyro"], tmp_path).entries} == {"assets/terrain/pyro_h.bin"}
    assert unzipped(web, m, tmp_path).get("assets/terrain/pyro_h.bin") is None
    assert len(list((web / "packs").iterdir())) == 3


def test_a_planet_without_all_it_needs_fails_the_build(tmp_path):
    web, pwa, cache = setup(tmp_path)
    short = {**GROUPS, "planets": {"pyro": ["planet.pyro"]}}
    try:
        finish_web.finish(web, pwa, cache, short, base_version="4.8.0", mobile_budget_mb=50.0, shaders=tmp_path / "none")
    except finish_web.BuildError as e:
        assert "pyro needs b.png" in str(e)
    else:
        raise AssertionError("finish must fail when a planet's packs lack something it needs")


def test_the_shipped_files_are_checked_against_the_page(tmp_path):
    web, pwa, cache = setup(tmp_path)
    finish_web.finish(web, pwa, cache, GROUPS, base_version="4.8.0", mobile_budget_mb=50.0, shaders=tmp_path / "none")
    check = lambda **kw: finish_web.check_packs.check(web, cache, **{"mobile_budget_mb": 50.0, **kw})  # noqa: E731
    found, summary = check()
    assert found == [] and summary["mobile_core_gz_mb"] > 0
    assert any("budget" in f for f in check(core_budget_mb={"mobile": 0.0001, "desktop": 9.0})[0])
    (web / "index.0123456789.pck").write_bytes(b"left over")
    assert any("no page asks for it" in f for f in check()[0])
    (web / "index.0123456789.pck").unlink()
    moth = web / build_info(web)["packs"]["mobile"]["addons"]["fauna.moth"]["file"]
    data = moth.read_bytes()
    moth.write_bytes(data[:-1] + b"x")
    assert any("not named after its content" in f for f in check()[0])
    moth.unlink()
    assert any("missing" in f for f in check()[0])


# v4.9 P2: the engine draws straight to the canvas: no hidden back buffer to copy each frame
def test_the_engine_draws_straight_to_the_canvas(tmp_path):
    web, pwa, cache = setup(tmp_path)
    finish_web.finish(web, pwa, cache, GROUPS, base_version="4.9.0", mobile_budget_mb=50.0, shaders=tmp_path / "none")
    assert "renderViaOffscreenBackBuffer=true" not in (web / "index.js").read_text()
    for other in (ENGINE_JS.replace("explicitSwapControl", "somethingElse"), ENGINE_JS + ENGINE_JS):
        try:
            finish_web.direct_canvas(other)
        except finish_web.BuildError as e:
            assert "back buffer" in str(e)
        else:
            raise AssertionError("another Godot must not pass unseen")


# v4.9 P5: the engine asks the shell for its next frame, which waits for a GPU that is behind
def test_the_engine_asks_the_shell_for_its_next_frame(tmp_path):
    web, pwa, cache = setup(tmp_path)
    finish_web.finish(web, pwa, cache, GROUPS, base_version="4.9.0", mobile_budget_mb=50.0, shaders=tmp_path / "none")
    done = (web / "index.js").read_text()
    assert "(globalThis.__exolens_raf||MainLoop.requestAnimationFrame)(MainLoop.runner)" in done
    assert finish_web.paced_frames(done) == done
    try:
        finish_web.paced_frames(ENGINE_JS.replace("MainLoop_scheduler_rAF", "somethingElse"))
    except finish_web.BuildError as e:
        assert "next frame" in str(e)
    else:
        raise AssertionError("another Godot must not pass unseen")


# v4.9 P1: the recorded shader sources ship like the packs, named after their content
def test_recorded_shaders_ship_under_content_names(tmp_path):
    web, pwa, cache = setup(tmp_path)
    rec = tmp_path / "shaders"
    rec.mkdir()
    for kind in ("desktop", "mobile"):
        (rec / f"{kind}.json.gz").write_bytes(gzip.compress(b'{"format":1,"kind":"' + kind.encode() + b'"}', mtime=0))
    finish_web.finish(web, pwa, cache, GROUPS, base_version="4.9.0", mobile_budget_mb=50.0, shaders=rec)
    info = build_info(web)
    for kind in ("desktop", "mobile"):
        f = info["shaders"][kind]
        assert re.fullmatch(rf"shaders/{kind}\.[0-9a-f]{{10}}\.json\.gz", f["file"]), f["file"]
        raw = gzip.decompress((web / f["file"]).read_bytes())
        assert f["size"] == len(raw) and f["gz"] == (web / f["file"]).stat().st_size and kind.encode() in raw
    # another recording: the old files go
    (rec / "mobile.json.gz").write_bytes(gzip.compress(b'{"format":1}', mtime=0))
    finish_web.finish(web, pwa, cache, GROUPS, base_version="4.9.0", mobile_budget_mb=50.0, shaders=rec)
    assert len(list((web / "shaders").iterdir())) == 2
    # a build without a recording says nothing about one
    finish_web.finish(web, pwa, cache, GROUPS, base_version="4.9.0", mobile_budget_mb=50.0, shaders=tmp_path / "none")
    assert "shaders" not in build_info(web) and not list((web / "shaders").iterdir())


@pytest.mark.parametrize("kind", ["mobile", "desktop"])
def test_the_recorded_shaders_are_those_of_this_game(kind):
    """v4.9: a shader that changed after the recording is made while somebody plays (a pause of 0.1-1 s)."""
    root = pathlib.Path(__file__).resolve().parents[2]
    game = root / "game"
    h = hashlib.sha256()
    names = sorted(p.relative_to(game).as_posix() for p in game.rglob("*.gdshader*") if p.suffix in (".gdshader", ".gdshaderinc") and not p.relative_to(game).as_posix().startswith("tests/"))
    for n in names:
        h.update(f"{n}\0{(game / n).read_text(encoding='utf-8')}\0".encode())
    d = json.loads(gzip.decompress((root / "web/shaders" / f"{kind}.json.gz").read_bytes()))
    assert d.get("sources") == h.hexdigest()[:16], f"record again: node tools/web/record_shaders.mjs {kind} visit (and the other parts), then without a part"
    assert 150 <= d["first"] <= len(d["programs"])
