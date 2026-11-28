"""Tests for the region maps (v4 spec §7). Run: python3 -m pytest -q tools/terrain"""
import json
import math
import struct

import numpy as np
import pytest

import bake_planets as bp
import make_regions as mr

N = bp.N
ALL = [(pid, rid) for pid, regs in mr.REGIONS.items() for rid in regs]
# region ids per planet (the v4 plan's list; "main" is world_layout.json's map)
PLAN = {
    "novaterra": ["outskirts"], "aether": ["tidal", "highland"], "verdant": ["swamp", "canopy"],
    "solaris": ["dunes", "salt"], "pyro": ["caldera", "ashfield"], "glacies": ["icefall", "aurora"],
    "architect": ["spire", "rift"], "mnemosyne": ["tideflat", "mesa"], "abyssia": ["ossuary", "shore"],
    "terminus": ["dayside", "nightside"], "lumen": ["crystal", "pulsar"], "thalassia": ["reef", "abyss"],
    "meteora": ["ring", "vents"], "nyx": ["strider", "sanctum"],
}


def path(pid, rid, suffix):
    return bp.OUT / f"{mr.stem(pid, rid)}_{suffix}"


def heights(stem):
    return np.frombuffer((bp.OUT / f"{stem}_h.bin").read_bytes(), dtype="<f2").astype(np.float32).reshape(N, N)


def biomes(stem):
    return np.frombuffer((bp.OUT / f"{stem}_biome.bin").read_bytes(), dtype=np.uint8).reshape(N, N)


@pytest.fixture(scope="module")
def layouts():
    return json.loads(mr.OUT.read_text(encoding="utf-8"))["regions"]


def test_region_ids_match_the_plan():
    assert {pid: list(regs) for pid, regs in mr.REGIONS.items()} == PLAN


def test_layout_json_is_current(layouts):
    assert layouts == json.loads(json.dumps(mr.all_layouts(), ensure_ascii=False))


@pytest.mark.parametrize("pid,rid", ALL)
def test_files_exist_with_main_sizes(pid, rid):
    assert path(pid, rid, "h.bin").stat().st_size == N * N * 2
    assert path(pid, rid, "biome.bin").stat().st_size == N * N
    png = path(pid, rid, "map.png").read_bytes()
    assert png[:8] == b"\x89PNG\r\n\x1a\n"
    assert struct.unpack(">II", png[16:24]) == (N, N)
    meta = json.loads(path(pid, rid, "meta.json").read_text())
    assert meta["n"] == N and meta["size"] == bp.SIZE
    if pid in ("aether", "pyro"):   # main maps of the same planet are the same size
        assert (bp.OUT / f"{pid}_h.bin").stat().st_size == path(pid, rid, "h.bin").stat().st_size


@pytest.mark.parametrize("pid,rid", [("aether", "tidal"), ("thalassia", "reef"), ("terminus", "nightside")])
def test_bake_is_deterministic_and_committed(layouts, pid, rid):
    a = bp.bake(pid, layouts[pid][rid])
    b = bp.bake(pid, layouts[pid][rid])
    assert np.array_equal(a["h16"], b["h16"]) and np.array_equal(a["biome"], b["biome"])
    assert np.array_equal(a["h16"].astype(np.float32), heights(mr.stem(pid, rid)))
    assert np.array_equal(a["biome"], biomes(mr.stem(pid, rid)))


@pytest.mark.parametrize("pid", list(mr.REGIONS))
def test_regions_of_a_planet_differ(pid):
    stems = [mr.stem(pid, rid) for rid in mr.REGIONS[pid]]
    if (bp.OUT / f"{pid}_h.bin").exists():
        stems.append(pid)   # the main map (the Lyra main maps come with the Lyra planets)
    for i in range(len(stems)):
        for j in range(i + 1, len(stems)):
            ha, hb = heights(stems[i]), heights(stems[j])
            inner = (slice(40, N - 40), slice(40, N - 40))   # past the shared border mountains
            rms = float(np.sqrt(np.mean((ha[inner] - hb[inner]) ** 2)))
            assert rms > 5.0, (stems[i], stems[j], rms)
            ca = np.bincount(biomes(stems[i]).ravel(), minlength=13) / N / N
            cb = np.bincount(biomes(stems[j]).ravel(), minlength=13) / N / N
            assert np.abs(ca - cb).sum() > 0.08, (stems[i], stems[j], "biome mix")


@pytest.mark.parametrize("pid,rid", ALL)
def test_landing_flat_and_dry(layouts, pid, rid):
    L = layouts[pid][rid]
    h = heights(mr.stem(pid, rid))
    lx, lz = L["landing"]
    hs = [bp.height_at(h, lx + r * math.cos(a), lz + r * math.sin(a)) for r in (0, 5, 10, 15, 20) for a in np.linspace(0, math.tau, 12, endpoint=False)]
    assert np.std(hs) < 0.5
    assert min(hs) > L["water_level"] + 1.0


@pytest.mark.parametrize("pid,rid", ALL)
def test_no_cave_outside_main(layouts, pid, rid):
    assert layouts[pid][rid]["cave"] == {}
    assert not (biomes(mr.stem(pid, rid)) == bp.BIOME["cave"]).any()


@pytest.mark.parametrize("pid,rid", [x for x in ALL if mr.REGIONS[x[0]][x[1]].get("no_river") is not True])
def test_region_river_carved(layouts, pid, rid):
    L = layouts[pid][rid]
    h = heights(mr.stem(pid, rid))
    line = json.loads(path(pid, rid, "meta.json").read_text())["river_line"]
    assert len(line) > 20
    surfs = [p[2] for p in line]
    assert all(b <= a + 1e-6 for a, b in zip(surfs, surfs[1:])), "rivers never flow uphill"
    w = L["river"]["width"]
    fords = [(cx, cz, bp.FORD_REACH[k][1]) for cx, cz, k in L["river"]["crossings"] if k in bp.FORD_REACH]
    checked = 0
    for i in range(len(line) // 10, int(len(line) * 0.8), 7):
        x, z, surface = line[i]
        if any(math.hypot(x - cx, z - cz) < r + 2 for cx, cz, r in fords):
            continue
        x2, z2, _ = line[i + 1]
        n = math.hypot(x2 - x, z2 - z) or 1.0
        nx, nz = -(z2 - z) / n, (x2 - x) / n
        centre = bp.height_at(h, x, z)
        banks = (bp.height_at(h, x + nx * w * 1.5, z + nz * w * 1.5), bp.height_at(h, x - nx * w * 1.5, z - nz * w * 1.5))
        if max(banks) < L["water_level"]:
            continue   # the river runs through a lake or the sea here: no banks to cut
        assert centre < surface, (i, centre, surface)
        assert centre <= max(banks) - 2.5, (i, centre, banks)
        checked += 1
    assert checked >= 5


@pytest.mark.parametrize("pid,rid", ALL)
def test_border_mountains(pid, rid):
    h = heights(mr.stem(pid, rid))
    centre = np.mean([bp.height_at(h, x, z) for x in (-100, 0, 100) for z in (-100, 0, 100)])
    for x, z in [(740, 0), (-740, 0), (0, 740), (0, -740), (740, 740)]:
        assert bp.height_at(h, x, z) > centre + 20


@pytest.mark.parametrize("pid,rid", ALL)
def test_points_inside_world(layouts, pid, rid):
    L = layouts[pid][rid]
    pts = [L["landing"]] + L["river"]["points"] + [z["c"] for z in L["hazard_zones"]] + [p["c"] for p in L["pois"]]
    pts += [x["c"] for k in ("ruins", "horror", "floating") for x in L.get(k, [])]
    for p in pts:
        assert abs(p[0]) <= 700 and abs(p[1]) <= 700, p


def test_region_character():
    """Each region's own character shows in its map (v4 §7: terrain, sea level, biome balance)."""
    inner = (slice(56, N - 56), slice(56, N - 56))   # inside the border mountains (|x|, |z| < 600 m)

    def water(stem):
        lay = json.loads((bp.OUT / f"{stem}_meta.json").read_text())
        return float(np.mean(heights(stem)[inner] < lay["water_level"] - 0.2))

    def share(stem, biome):
        return float(np.mean(biomes(stem)[inner] == bp.BIOME[biome]))

    assert water("thalassia__reef") > 0.45, "the reef is a sea of low islands"
    assert water("thalassia__abyss") > 0.3, "a steep coast on a wide sea"
    assert water("solaris__dunes") < 0.1, "the singing dunes are dry"
    assert share("meteora__ring", "crater") > 0.05, "the ring fall is pocked with craters"
    assert share("terminus__dayside", "day") > 0.5, "the day side is mostly scorched desert"
    assert share("terminus__nightside", "night") > 0.5, "the night side is mostly ice"
    assert share("glacies__icefall", "high") > share("glacies__aurora", "high") + 0.05, "the icefall is high ground"
    c = np.linspace(-bp.HALF, bp.HALF, N)
    X, Zg = np.meshgrid(c, c)
    near = np.hypot(X, Zg) < 350.0

    def water_near(stem):
        lay = json.loads((bp.OUT / f"{stem}_meta.json").read_text())
        return float(np.mean((heights(stem) < lay["water_level"] - 0.2)[near]))

    assert water_near("verdant__swamp") > 2.0 * water_near("verdant"), "the swamp stands in black water around the pod"
    assert share("verdant__swamp", "ocean") > 0.1, "flooded ground is open water on the map"
    for stem in ("pyro__caldera", "meteora__vents"):
        lay = json.loads(mr.OUT.read_text(encoding="utf-8"))["regions"][stem.split("__")[0]][stem.split("__")[1]]
        assert lay["craters"][0]["depth"] < 0, stem + " has a volcano, listed first (volcano-zone creatures gather there)"
