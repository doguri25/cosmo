"""python3 -m pytest tools/web/test_check_packs.py"""
import pathlib
import sys

sys.path.insert(0, str(pathlib.Path(__file__).parent))
import check_packs  # noqa: E402
import mobile_pack  # noqa: E402
import pck  # noqa: E402
from test_mobile_pack import vram  # noqa: E402

BIG = "lander_albedo.png-5c69"        # 2048 px, mipmapped: one level smaller on phones
UI = "portrait.png-77aa"              # no mipmaps: never reduced


def imp(name, feature):
    return f'[remap]\n\nimporter="texture"\ntype="CompressedTexture2D"\npath.{feature}="res://.godot/imported/{name}.{feature}.ctex"\n'.encode()


def build(tmp_path, desktop_extra=(), mobile_extra=(), desktop_override=None, mobile_override=None, shared_mobile=b"code"):
    cache = tmp_path / "imported"
    cache.mkdir()
    textures = {f"{BIG}.s3tc.ctex": vram(2048, 2048, fmt=17), f"{BIG}.etc2.ctex": vram(2048, 2048, fmt=30),
                f"{UI}.ctex": vram(1280, 720, mipmapped=False, fmt=5)}
    for n, data in textures.items():
        (cache / n).write_bytes(data)
    web = tmp_path / "web"
    web.mkdir()
    common = [("project.binary", b"cfg"), ("scripts/a.gdc", b"code"), (f"assets/{UI.split('-')[0]}.import", b'[remap]\npath="res://.godot/imported/' + UI.encode() + b'.ctex"\n'),
              (f".godot/imported/{UI}.ctex", textures[f"{UI}.ctex"])]
    desktop = common + [("assets/lander_albedo.png.import", imp(BIG, "s3tc")),
                        (f".godot/imported/{BIG}.s3tc.ctex", (desktop_override or textures)[f"{BIG}.s3tc.ctex"])] + list(desktop_extra)
    pck.create_pack(web / "index.pck", desktop)
    mobile = [(p, shared_mobile if p == "scripts/a.gdc" else d) for p, d in common] + [
        ("assets/lander_albedo.png.import", imp(BIG, "etc2")),
        (f".godot/imported/{BIG}.etc2.ctex", textures[f"{BIG}.etc2.ctex"])] + list(mobile_extra)
    pck.create_pack(web / "full.mobile.pck", mobile)
    if mobile_override is None:
        mobile_pack.shrink(web / "full.mobile.pck", web / "index.mobile.pck")
    else:
        pck.create_pack(web / "index.mobile.pck", mobile_override(mobile))
    (web / "full.mobile.pck").unlink()
    (web / "index.wasm").write_bytes(b"\0" * 1000)
    return web, cache


def failures(tmp_path, **kw):
    web, cache = build(tmp_path, **kw)
    return check_packs.check(web, cache, mobile_budget_mb=100.0)[0]


def test_good_build_passes(tmp_path):
    web, cache = build(tmp_path)
    found, summary = check_packs.check(web, cache, mobile_budget_mb=100.0)
    assert found == []
    assert summary["reduced"] == 1 and summary["mobile_mb"] < summary["desktop_mb"]


def test_each_pack_holds_only_its_own_texture_formats(tmp_path):
    bad = failures(tmp_path, desktop_extra=[(".godot/imported/x.png-1.etc2.ctex", vram(64, 64, fmt=30))])
    assert any("desktop" in f and "etc2" in f for f in bad)


def test_mobile_pack_must_not_hold_desktop_formats(tmp_path):
    bad = failures(tmp_path, mobile_extra=[(".godot/imported/x.png-1.bptc.ctex", vram(64, 64, fmt=22))])
    assert any("mobile" in f and "bptc" in f for f in bad)


def test_desktop_textures_must_match_the_import_cache(tmp_path):
    from ctex import drop_top_mip
    reduced = {f"{BIG}.s3tc.ctex": drop_top_mip(vram(2048, 2048, fmt=17))}
    bad = failures(tmp_path, desktop_override=reduced)
    assert any("desktop" in f and BIG in f for f in bad)


def test_mobile_textures_must_be_exactly_one_level_smaller(tmp_path):
    bad = failures(tmp_path, mobile_override=lambda files: files)      # not reduced at all
    assert any("mobile" in f and BIG in f for f in bad)


def test_mobile_budget(tmp_path):
    web, cache = build(tmp_path)
    found, _ = check_packs.check(web, cache, mobile_budget_mb=0.5)
    assert any("budget" in f for f in found)


def test_both_packs_come_from_the_same_build(tmp_path):
    bad = failures(tmp_path, shared_mobile=b"other code")
    assert any("scripts/a.gdc" in f for f in bad)


def test_remaps_point_at_files_in_the_same_pack(tmp_path):
    bad = failures(tmp_path, desktop_extra=[("assets/ghost.png.import", imp("ghost.png-9", "s3tc"))])
    assert any("ghost" in f for f in bad)


def test_site_size_limit(tmp_path):
    web, cache = build(tmp_path)
    found, summary = check_packs.check(web, cache, mobile_budget_mb=100.0, site_limit_mb=0.001)
    assert any("GitHub Pages" in f for f in found)
    assert summary["site_mb"] > 0


def test_phone_pack_has_no_mipmapped_texture_over_1024(tmp_path):
    # a 4096 px texture would still be 2048 after one level: the check names it instead of shipping it
    huge = "huge.png-4096"
    extra = {f"{huge}.etc2.ctex": vram(4096, 4096, fmt=30), f"{huge}.s3tc.ctex": vram(4096, 4096, fmt=17)}
    web, cache = build(tmp_path,
                       desktop_extra=[("assets/huge.png.import", imp(huge, "s3tc")), (f".godot/imported/{huge}.s3tc.ctex", extra[f"{huge}.s3tc.ctex"])],
                       mobile_extra=[("assets/huge.png.import", imp(huge, "etc2")), (f".godot/imported/{huge}.etc2.ctex", extra[f"{huge}.etc2.ctex"])])
    for n, data in extra.items():
        (cache / n).write_bytes(data)
    found, summary = check_packs.check(web, cache, mobile_budget_mb=100.0)
    assert any("2048" in f and huge in f for f in found), found
    assert summary["largest_mobile"] == 2048


def test_largest_phone_texture_in_a_good_build(tmp_path):
    web, cache = build(tmp_path)
    assert check_packs.check(web, cache, mobile_budget_mb=100.0)[1]["largest_mobile"] == 1024   # the 2048 lander map, reduced
