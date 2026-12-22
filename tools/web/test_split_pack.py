"""python3 -m pytest tools/web/test_split_pack.py"""
import pathlib
import sys

sys.path.insert(0, str(pathlib.Path(__file__).parent))
import pck  # noqa: E402
import split_pack  # noqa: E402


def imp(target):
    return f'[remap]\n\nimporter="scene"\nuid="uid://x"\npath="res://{target}"\n'.encode()


MOTH = "assets/models/creatures/creature_moth.glb"
WORM = "assets/models/creatures/creature_worm.glb"
SHIP = "assets/models/ship/arcadia.glb"
FILES = [
    ("project.binary", b"cfg"),
    (".godot/uid_cache.bin", b"uids"),
    (".godot/global_script_class_cache.cfg", b"classes"),
    ("scripts/a.gd.remap", b'[remap]\npath="res://scripts/a.gdc"\n'),
    ("scripts/a.gdc", b"code"),
    (MOTH + ".import", imp(".godot/imported/creature_moth.glb-1.scn")),
    (".godot/imported/creature_moth.glb-1.scn", b"moth" * 40),
    (WORM + ".import", imp(".godot/imported/creature_worm.glb-2.scn")),
    (".godot/imported/creature_worm.glb-2.scn", b"worm" * 30),
    (SHIP + ".import", imp(".godot/imported/arcadia.glb-3.scn")),
    (".godot/imported/arcadia.glb-3.scn", b"ship" * 50),
    ("assets/terrain/pyro_h.bin", b"\1\2" * 100),
    ("assets/terrain/aether_h.bin", b"\3\4" * 100),
    ("assets/terrain/pyro_map.png.import", imp(".godot/imported/pyro_map.png-4.ctex")),
    (".godot/imported/pyro_map.png-4.ctex", b"map"),
]
GROUPS = {
    "files": {MOTH: "fauna.moth", WORM: "fauna.pyro", SHIP: "ship", "assets/terrain/pyro_h.bin": "planet.pyro",
              "assets/terrain/aether_h.bin": "planet.aether"},
    "planets": {"pyro": ["planet.pyro", "fauna.moth", "fauna.pyro"], "aether": ["planet.aether", "fauna.moth"]},
    "ship": ["ship"],
    "needs": {"pyro": [MOTH, WORM, "assets/terrain/pyro_h.bin"], "aether": [MOTH, "assets/terrain/aether_h.bin"]},
    "deps": {"scenes/warp.tscn": ["scripts/a.gd"]},
}


def make(tmp_path, files=FILES):
    return pck.create_pack(tmp_path / "in.pck", list(files))


def groups(**over):
    g = {k: (dict(v) if isinstance(v, dict) else list(v)) for k, v in GROUPS.items()}
    g.update(over)
    return g


def split(tmp_path, files=FILES, g=GROUPS):
    src = make(tmp_path, files)
    return src, split_pack.split(src, g, tmp_path / "out")


def problems(src, parts, g=GROUPS):
    return split_pack.verify(src, {n: p.path for n, p in parts.items()}, g)


def test_every_file_goes_to_its_pack_with_its_imported_data(tmp_path):
    src, parts = split(tmp_path)
    assert set(parts) == {"core", "fauna.moth", "fauna.pyro", "ship", "planet.pyro", "planet.aether"}
    got = {n: {e.path for e in p.entries} for n, p in parts.items()}
    assert got["fauna.moth"] == {MOTH + ".import", ".godot/imported/creature_moth.glb-1.scn"}
    assert got["planet.pyro"] == {"assets/terrain/pyro_h.bin"}
    assert {"project.binary", ".godot/uid_cache.bin", ".godot/global_script_class_cache.cfg", "scripts/a.gdc",
            ".godot/imported/pyro_map.png-4.ctex"} <= got["core"]
    assert problems(src, parts) == []


def test_the_parts_hold_exactly_the_original_files(tmp_path):
    src, parts = split(tmp_path)
    whole = {}
    for p in parts.values():
        for e in p.entries:
            assert e.path not in whole, f"{e.path} is in two packs"
            whole[e.path] = p.read(e)
            assert e.offset % pck.PAD == 0
    assert whole == dict(FILES)


def test_the_same_files_make_the_same_pack(tmp_path):
    # desktop and mobile share the packs that hold no textures: byte for byte the same file, shipped once
    a = split(tmp_path)[1]["planet.pyro"].path.read_bytes()
    other = tmp_path / "b"
    other.mkdir()
    more = [("extra.bin", b"x")] + list(reversed(FILES))
    b = split(other, more)[1]["planet.pyro"].path.read_bytes()
    assert a == b


def test_a_missing_file_is_found(tmp_path):
    src, parts = split(tmp_path)
    moth = parts["fauna.moth"].path
    pck.create_pack(moth, [(MOTH + ".import", dict(FILES)[MOTH + ".import"])])
    bad = problems(src, parts)
    assert any("creature_moth.glb-1.scn" in b and "missing" in b for b in bad), bad


def test_a_changed_or_doubled_or_added_file_is_found(tmp_path):
    src, parts = split(tmp_path)
    pck.create_pack(parts["planet.pyro"].path, [("assets/terrain/pyro_h.bin", b"other"), ("scripts/a.gdc", b"code"), ("new.bin", b"1")])
    bad = problems(src, parts)
    assert any("pyro_h.bin" in b and "differs" in b for b in bad), bad
    assert any("scripts/a.gdc" in b and "two packs" in b for b in bad), bad
    assert any("new.bin" in b and "not in" in b for b in bad), bad


def test_corrupt_contents_are_found(tmp_path):
    src, parts = split(tmp_path)
    p = parts["planet.pyro"]
    data = bytearray(p.path.read_bytes())
    data[p.entries[0].offset] ^= 0xFF
    p.path.write_bytes(bytes(data))
    bad = problems(src, parts)
    assert any("pyro_h.bin" in b and "contents" in b for b in bad), bad


def test_a_planet_without_all_its_packs_fails(tmp_path):
    g = groups(planets={"pyro": ["planet.pyro", "fauna.pyro"], "aether": ["planet.aether", "fauna.moth"]})
    src, parts = split(tmp_path, g=g)
    bad = problems(src, parts, g)
    assert any("pyro" in b and "creature_moth" in b for b in bad), bad


def test_a_need_that_was_not_exported_fails(tmp_path):
    g = groups(needs={"pyro": ["assets/models/creatures/creature_gone.glb"]})
    src, parts = split(tmp_path, g=g)
    assert any("creature_gone" in b and "not exported" in b for b in problems(src, parts, g))


def test_a_file_of_a_group_that_was_not_exported_fails(tmp_path):
    g = groups(files={**GROUPS["files"], "assets/audio/amb_pyro.ogg": "planet.pyro"})
    src, parts = split(tmp_path, g=g)
    assert any("amb_pyro.ogg" in b and "not exported" in b for b in problems(src, parts, g))


def test_a_dependency_outside_core_and_its_own_pack_fails(tmp_path):
    g = groups(deps={MOTH: [WORM], "scenes/title.tscn": [SHIP]})
    src, parts = split(tmp_path, g=g)
    bad = problems(src, parts, g)
    assert any("creature_moth" in b and "creature_worm" in b for b in bad), bad
    assert any("title.tscn" in b and "arcadia" in b for b in bad), bad


def test_an_import_that_points_into_another_pack_fails(tmp_path):
    src, parts = split(tmp_path)
    moth, worm = parts["fauna.moth"].path, parts["fauna.pyro"].path
    d = dict(FILES)
    pck.create_pack(moth, [(MOTH + ".import", d[MOTH + ".import"])])
    pck.create_pack(worm, [(p, d[p]) for p in (WORM + ".import", ".godot/imported/creature_worm.glb-2.scn", ".godot/imported/creature_moth.glb-1.scn")])
    bad = problems(src, parts)
    assert any("creature_moth.glb.import" in b and "fauna.pyro" in b for b in bad), bad


def test_core_keeps_what_godot_needs(tmp_path):
    g = groups(files={**GROUPS["files"], ".godot/uid_cache.bin": "ship"})
    src, parts = split(tmp_path, g=g)
    assert any("uid_cache.bin" in b for b in problems(src, parts, g))


def test_imported_data_two_sources_share_stays_in_core(tmp_path):
    # (the phone pack's ground_materials: both names point at one texture)
    files = FILES + [("assets/a.png.import", imp(".godot/imported/one.ctex")), ("assets/b.png.import", imp(".godot/imported/one.ctex")),
                     (".godot/imported/one.ctex", b"1")]
    g = groups(files={**GROUPS["files"], "assets/a.png": "ship"})
    src, parts = split(tmp_path, files, g)
    assert ".godot/imported/one.ctex" in {e.path for e in parts["core"].entries}
    assert problems(src, parts, g) == []
