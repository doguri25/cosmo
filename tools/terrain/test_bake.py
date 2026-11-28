"""Tests for the offline terrain baker. Run: python3 -m pytest tools/terrain -q"""
import math

import numpy as np
import pytest

import bake_planets as bp

WILD = ["aether", "verdant", "solaris", "pyro", "glacies", "architect", "mnemosyne", "abyssia", "terminus", "lumen",
        "thalassia", "meteora", "nyx"]


@pytest.fixture(scope="module")
def baked():
    return {pid: bp.bake(pid) for pid in ["novaterra"] + WILD}


def sample(res, x, z):
    return bp.height_at(res["h"], x, z)


def test_deterministic():
    a = bp.bake("aether")
    b = bp.bake("aether")
    assert np.array_equal(a["h"], b["h"])
    assert np.array_equal(a["biome"], b["biome"])


@pytest.mark.parametrize("pid", ["novaterra"] + WILD)
def test_landing_flat(baked, pid):
    lx, lz = bp.layout(pid)["landing"]
    hs = [sample(baked[pid], lx + r * math.cos(a), lz + r * math.sin(a))
          for r in (0, 5, 10, 15, 20) for a in np.linspace(0, 2 * math.pi, 12, endpoint=False)]
    assert np.std(hs) < 0.5


@pytest.mark.parametrize("pid", WILD)
def test_river_carved(baked, pid):
    res = baked[pid]
    line = res["river_line"]
    w = bp.layout(pid)["river"]["width"]
    checked = 0
    fords = [(cx, cz, bp.FORD_REACH[k][1]) for cx, cz, k in bp.layout(pid)["river"]["crossings"] if k in bp.FORD_REACH]
    for i in range(len(line) // 10, int(len(line) * 0.8), 7):
        x, z, surface = line[i]
        if any(math.hypot(x - cx, z - cz) < r + 2 for cx, cz, r in fords):
            continue  # fords are shallow on purpose (test_fords_shallow)
        x2, z2, _ = line[i + 1]
        tx, tz = x2 - x, z2 - z
        n = math.hypot(tx, tz) or 1.0
        nx, nz = -tz / n, tx / n
        centre = sample(res, x, z)
        bank_l = sample(res, x + nx * w * 1.5, z + nz * w * 1.5)
        bank_r = sample(res, x - nx * w * 1.5, z - nz * w * 1.5)
        assert centre <= max(bank_l, bank_r) - 2.5, (pid, i, centre, bank_l, bank_r)
        assert centre < surface, (pid, i, centre, surface)
        checked += 1
    assert checked >= 5


@pytest.mark.parametrize("pid", WILD)
def test_cave_entrance_flat(baked, pid):
    cx, cz = bp.layout(pid)["cave"]["entrance"]
    hs = [sample(baked[pid], cx + r * math.cos(a), cz + r * math.sin(a))
          for r in (0, 4, 8, 12) for a in np.linspace(0, 2 * math.pi, 8, endpoint=False)]
    assert np.std(hs) < 0.6
    assert min(hs) > bp.layout(pid)["water_level"] + 0.5


@pytest.mark.parametrize("pid", ["novaterra"] + WILD)
def test_border_mountains(baked, pid):
    res = baked[pid]
    centre = np.mean([sample(res, x, z) for x in (-100, 0, 100) for z in (-100, 0, 100)])
    for x, z in [(740, 0), (-740, 0), (0, 740), (0, -740), (740, 740)]:
        assert sample(res, x, z) > centre + 20


def test_probe_matches_float16_grid(baked):
    res = baked["pyro"]
    for p in res["probe"]:
        assert abs(bp.height_at(res["h16"].astype(np.float32), p["x"], p["z"]) - p["h"]) < 1e-4


def test_crevasse_has_walkable_exit(baked):
    """Along the crevasse axis the floor ramps up to the surface at <= 45 degrees."""
    res = baked["glacies"]
    for z in bp.layout("glacies")["hazard_zones"]:
        if z["type"] != "crevasse":
            continue
        a = math.radians(z["angle"])
        dx, dz = math.cos(a), math.sin(a)
        hs = [sample(res, z["c"][0] + dx * s, z["c"][1] + dz * s) for s in np.arange(0, z["len"] / 2 + 10, 3.0)]
        slopes = np.abs(np.diff(hs)) / 3.0
        assert slopes.max() < 1.0, (z["c"], slopes.max())
        rim = max(sample(res, z["c"][0] - dz * 12, z["c"][1] + dx * 12), sample(res, z["c"][0] + dz * 12, z["c"][1] - dx * 12))
        assert rim - hs[0] < 13.0


def test_creek_carved(baked):
    """Pyro's second river (spec §4.5 '황산 개울'): a narrow, shallow channel cut into the terrain."""
    res = baked["pyro"]
    cr = bp.layout("pyro")["creek"]
    line = res["creek_line"]
    assert len(line) >= 15
    w = cr["width"]
    checked = 0
    for i in range(len(line) // 10, int(len(line) * 0.8), 2):
        x, z, surface = line[i]
        x2, z2, _ = line[i + 1]
        n = math.hypot(x2 - x, z2 - z) or 1.0
        nx, nz = -(z2 - z) / n, (x2 - x) / n
        centre = sample(res, x, z)
        bank_l = sample(res, x + nx * w * 1.5, z + nz * w * 1.5)
        bank_r = sample(res, x - nx * w * 1.5, z - nz * w * 1.5)
        assert centre < surface, ("liquid over the bed", i, centre, surface)
        assert surface - centre < cr["depth"] + 0.3, ("shallow", i, surface - centre)
        assert centre <= min(bank_l, bank_r) - 0.8, ("cut below both banks", i, centre, bank_l, bank_r)
        assert surface < min(bank_l, bank_r), ("the acid stays in its channel", i, surface, bank_l, bank_r)
        assert res["biome"][int(round((z + bp.HALF) / bp.STEP)), int(round((x + bp.HALF) / bp.STEP))] == bp.BIOME["river"]
        checked += 1
    assert checked >= 5
    surfs = [p[2] for p in line]
    assert all(b <= a + 1e-6 for a, b in zip(surfs, surfs[1:])), "the creek never flows uphill"
    for pid in WILD:
        if pid != "pyro":
            assert baked[pid]["creek_line"] == []


def _band(res, sun, d):
    """Biome counts on open ground along a line across the map, d metres toward the sun."""
    dx, dz = sun
    counts = {}
    for t in range(-500, 501, 10):
        x, z = d * dx - t * dz, d * dz + t * dx
        b = int(res["biome"][int(round((z + bp.HALF) / bp.STEP)), int(round((x + bp.HALF) / bp.STEP))])
        if b in (bp.BIOME["plain"], bp.BIOME["high"], bp.BIOME["day"], bp.BIOME["night"]):
            counts[b] = counts.get(b, 0) + 1
    return counts


def test_tidal_lock_bands(baked):
    """Terminus (tidally locked, spec v3 §2): scorched desert on the day side, ice on the night
    side, a habitable belt along the terminator — baked into the biome map."""
    L = bp.layout("terminus")
    assert L["tidal_lock"]
    az = math.radians(L["sun_az"])
    sun = (math.sin(az), -math.cos(az))   # SkyWeather.dir_from(az, 0) on x/z
    res = baked["terminus"]
    day, night, belt = _band(res, sun, 450), _band(res, sun, -450), _band(res, sun, 60)
    belt2 = _band(res, sun, -60)
    assert day.get(bp.BIOME["day"], 0) >= 0.9 * sum(day.values()), day
    assert night.get(bp.BIOME["night"], 0) >= 0.9 * sum(night.values()), night
    for b in (belt, belt2):
        assert b.get(bp.BIOME["day"], 0) == 0 and b.get(bp.BIOME["night"], 0) == 0, b
        assert b.get(bp.BIOME["plain"], 0) > 20, b
    for pid in ["novaterra"] + WILD:
        if pid != "terminus":
            assert not np.isin(baked[pid]["biome"], [bp.BIOME["day"], bp.BIOME["night"]]).any(), pid


def test_fords_shallow(baked):
    """Ford crossings (spec §4.5 '좁은 여울') are carved as shallow water across the channel."""
    checked = 0
    for pid in WILD:
        line = baked[pid]["river_line"]
        for cx, cz, kind in bp.layout(pid)["river"]["crossings"]:
            if kind != "ford":
                continue
            i = min(range(len(line) - 1), key=lambda k: (line[k][0] - cx) ** 2 + (line[k][1] - cz) ** 2)
            x, z, surf = line[i]
            tx, tz = line[i + 1][0] - x, line[i + 1][1] - z
            n = math.hypot(tx, tz) or 1.0
            nx, nz = -tz / n, tx / n
            for off in (-6.0, 0.0, 6.0):
                depth = surf - sample(baked[pid], x + nx * off, z + nz * off)
                assert 0.05 < depth < 0.6, (pid, off, depth)
            checked += 1
    assert checked >= 2


# ---------------------------------------------------------------- v4 Lyra (spec v4 §6)
def _inner(res):
    X, Z = bp.grid()
    return (np.abs(X) < 640) & (np.abs(Z) < 640)


def _cell(x, z):
    return int(round((z + bp.HALF) / bp.STEP)), int(round((x + bp.HALF) / bp.STEP))


def test_thalassia_is_an_archipelago(baked):
    """Mostly sea with islands: the water level and the biome mix make the archipelago."""
    res = baked["thalassia"]
    m = _inner(res)
    wet = float((res["h"][m] < res["water_level"]).mean())
    assert wet > 0.55, wet
    assert float((res["biome"][m] == bp.BIOME["ocean"]).mean()) > 0.45
    for pid in WILD:
        if pid != "thalassia":
            assert float((baked[pid]["h"][_inner(baked[pid])] < baked[pid]["water_level"]).mean()) < 0.4, pid
    # islands: several separate landmasses above the sea
    from scipy import ndimage
    land = (res["h"] > res["water_level"]) & m
    _, n = ndimage.label(land)
    assert n >= 8, n


def test_thalassia_walk_reaches_the_cave(baked):
    """The landing island reaches the cave over land and the strait's crossings (river cells count
    as crossable: bridges, stepping stones and the ford span them)."""
    res = baked["thalassia"]
    L = bp.layout("thalassia")
    ok = (res["h"] > res["water_level"] + 0.2) | (res["biome"] == bp.BIOME["river"])
    from scipy import ndimage
    lab, _ = ndimage.label(ok)
    a = lab[_cell(*L["landing"])]
    b = lab[_cell(*L["cave"]["entrance"])]
    assert a != 0 and a == b


def test_meteora_craters(baked):
    """Full of craters: bowls below their rims, complex ones with a central peak."""
    res = baked["meteora"]
    L = bp.layout("meteora")
    imp = [c for c in L["craters"] if c["depth"] > 0]
    assert len(imp) >= 30
    bowls = 0
    for c in imp:
        x, z, r = c["c"][0], c["c"][1], c["r"]
        floor = sample(res, x + r * 0.45, z)
        rim = max(sample(res, x + r * math.cos(a), z + r * math.sin(a)) for a in np.linspace(0, 2 * math.pi, 8, endpoint=False))
        if rim > floor + c["depth"] * 0.5:
            bowls += 1
        if c.get("peak"):
            assert sample(res, x, z) > floor + 1.0, ("central peak", c)
    assert bowls >= len(imp) * 0.8, (bowls, len(imp))
    assert any(c["depth"] < 0 for c in L["craters"]), "an impact-woken volcano"
    assert float((res["biome"] == bp.BIOME["crater"]).mean()) > 0.05


def test_nyx_formations_and_veins(baked):
    res = baked["nyx"]
    L = bp.layout("nyx")
    assert L["veins"] and len(L["formations"]) >= 24
    tall = sum(1 for f in L["formations"] if sample(res, *f["c"]) > sample(res, f["c"][0] + f["r"] * 2.5, f["c"][1]) + f["h"] * 0.6)
    assert tall >= len(L["formations"]) * 0.7, tall   # neighbours in a cluster can stand on each other's flank
    assert all(bp.layout(pid).get("formations") is None for pid in WILD if pid != "nyx")
