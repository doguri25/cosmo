"""Tests for the v4.2 landforms (spec v4.2 §5): placement (landforms.py) and their shapes in the
baked maps (bake_planets.landforms). Run: python3 -m pytest -q tools/terrain"""
import json
import math

import numpy as np
import pytest

import bake_planets as bp
import landforms as lf
import make_layout
import make_regions as mr

KINDS = bp.LANDFORMS


def maps():
    out = [(pid, "main", L) for pid, L in make_layout.build()["planets"].items()]
    for pid, regs in mr.all_layouts().items():
        out += [(pid, rid, L) for rid, L in regs.items()]
    return out


ALL = maps()


def heights(pid, rid):
    stem = pid if rid == "main" else mr.stem(pid, rid)
    return np.frombuffer((bp.OUT / f"{stem}_h.bin").read_bytes(), dtype="<f2").astype(np.float32).reshape(bp.N, bp.N)


def test_generation_is_deterministic():
    a = json.dumps(make_layout.build(), sort_keys=True)
    b = json.dumps(make_layout.build(), sort_keys=True)
    assert a == b
    assert json.dumps(mr.all_layouts(), sort_keys=True) == json.dumps(mr.all_layouts(), sort_keys=True)


def test_every_planet_gains_two_kinds_and_every_kind_is_used():
    per = {}
    used = set()
    for pid, _rid, L in ALL:
        for k in KINDS:
            if L.get(k):
                per.setdefault(pid, set()).add(k)
                used.add(k)
    for pid in make_layout.build()["planets"]:
        assert len(per.get(pid, ())) >= 2, (pid, per.get(pid))
    assert used == set(KINDS)


@pytest.mark.parametrize("pid,rid,L", ALL, ids=[f"{p}:{r}" for p, r, _ in ALL])
def test_landforms_keep_clear_and_inside(pid, rid, L):
    """Centres keep off the landing pad and the cave and stay inside the border mountains."""
    lx, lz = L["landing"]
    cave = L["cave"].get("entrance")
    for k in KINDS:
        for f in L.get(k, []):
            pts = f["points"] if "points" in f else [f["c"]]
            for p in pts:
                # karst towers stand up to 40 m from their group's centre (the group is placed)
                assert math.hypot(p[0], p[1]) <= lf.LIMIT + (45 if k == "karst" else 0), (k, p)
                if k != "dune_sea":
                    assert math.hypot(p[0] - lx, p[1] - lz) > 140, (k, p)
                    if cave:
                        assert math.hypot(p[0] - cave[0], p[1] - cave[1]) > 130, (k, p)


def _sample(h, x, z):
    return bp.height_at(h, x, z)


def test_mesas_are_flat_tables_over_cliffs():
    n = 0
    for pid, rid, L in ALL:
        if not L.get("mesas"):
            continue
        h = heights(pid, rid)
        for m in L["mesas"]:
            x, z, r = m["c"][0], m["c"][1], m["r"]
            top = _sample(h, x, z)
            inner = [_sample(h, x + math.cos(a) * r * 0.2, z + math.sin(a) * r * 0.2) for a in np.linspace(0, math.tau, 8, endpoint=False)]
            foot = min(_sample(h, x + math.cos(a) * r * 2.3, z + math.sin(a) * r * 2.3) for a in np.linspace(0, math.tau, 12, endpoint=False))
            if top - foot < m["h"] * 0.5:
                continue   # faded out next to a protected place (the mask is soft)
            assert max(inner) - min(inner) < 3.0, (pid, rid, m, max(inner) - min(inner))
            n += 1
    assert n >= 20, n


def test_canyons_are_deep_with_open_ends():
    n = 0
    for pid, rid, L in ALL:
        if not L.get("canyons"):
            continue
        h = heights(pid, rid)
        for cn in L["canyons"]:
            line = bp.catmull_rom(cn["points"], spacing=6.0)
            floor = np.array([_sample(h, x, z) for x, z in line])
            # the floor climbs gently everywhere (its ends included), so you can walk in and out
            seg = np.linalg.norm(np.diff(line, axis=0), axis=1)
            dry = np.minimum(floor[1:], floor[:-1]) > L["water_level"]   # an end may run out into the sea
            grade = np.where(dry, np.abs(np.diff(floor)) / np.maximum(seg, 1e-6), 0.0)
            # (CANYON_GRADE is the design; the seam easing at chunk borders may steepen a step a little)
            assert grade.max() < math.tan(math.radians(30)), (pid, rid, grade.max())
            # deep in its middle (where low ground keeps the floor above the sea it is shallower)
            deepest = 0.0
            for mid in range(len(line) // 4, 3 * len(line) // 4, 3):
                tx, tz = line[mid + 1] - line[mid - 1]
                ln = math.hypot(tx, tz)
                nx, nz = -tz / ln, tx / ln
                off = cn["w"] * 1.6 + cn["d"]
                rim = max(_sample(h, line[mid][0] + nx * off, line[mid][1] + nz * off), _sample(h, line[mid][0] - nx * off, line[mid][1] - nz * off))
                deepest = max(deepest, rim - floor[mid])
            assert deepest > min(cn["d"] * 0.5, 6.0), (pid, rid, deepest, cn["d"])   # shallower on low salt flats (dry floor)
            # the ends meet the ground around them
            for e in (0, -1):
                ex, ez = line[e]
                ring = [_sample(h, ex + math.cos(a) * 25, ez + math.sin(a) * 25) for a in np.linspace(0, math.tau, 8, endpoint=False)]
                assert floor[e] > min(ring) - 3.0, (pid, rid, "open end", floor[e], min(ring))
            n += 1
    assert n >= 10, n


def test_sinkholes_have_a_walkable_side():
    n = wet = 0
    for pid, rid, L in ALL:
        if not L.get("sinkholes"):
            continue
        h = heights(pid, rid)
        wl = L["water_level"]
        for s in L["sinkholes"]:
            x, z, r = s["c"][0], s["c"][1], s["r"]
            bottom = _sample(h, x, z)
            rim = max(_sample(h, x + math.cos(a) * r * 1.2, z + math.sin(a) * r * 1.2) for a in np.linspace(0, math.tau, 12, endpoint=False))
            if rim - bottom < 4.0:
                continue
            if bottom < wl:
                assert s["wet"] and bottom < wl - 1.0, (pid, rid, "a cenote holds water", bottom, wl)
                wet += 1
            else:
                assert bottom > wl + 1.0, (pid, rid, "a dry pit stays above the sea", bottom, wl)
            # walk out: from the floor (swimming at the surface in a cenote), each 3 m step climbing
            # under 33 degrees, the explorer gets past the rim
            assert _walks_out(h, x, z, r, wl), (pid, rid, s)
            n += 1
    assert n >= 15 and wet >= 8, (n, wet)   # some of them cenotes and blue holes


def _walks_out(h, x, z, r, wl):
    from collections import deque
    reach = r + 170.0
    i0 = int(max(0, (z - reach + bp.HALF) // bp.STEP))
    j0 = int(max(0, (x - reach + bp.HALF) // bp.STEP))
    sub = np.maximum(h[i0:i0 + int(2 * reach / bp.STEP), j0:j0 + int(2 * reach / bp.STEP)].astype(np.float64), wl)
    rows, cols = sub.shape
    ci = int(round((z + bp.HALF) / bp.STEP)) - i0
    cj = int(round((x + bp.HALF) / bp.STEP)) - j0
    lim = math.tan(math.radians(33)) * bp.STEP
    seen = np.zeros(sub.shape, dtype=bool)
    seen[ci, cj] = True
    q = deque([(ci, cj)])
    out2 = (r * 1.4 / bp.STEP) ** 2
    while q:
        i, j = q.popleft()
        if (i - ci) ** 2 + (j - cj) ** 2 > out2:
            return True
        for di, dj in ((1, 0), (-1, 0), (0, 1), (0, -1)):
            a, b = i + di, j + dj
            if 0 <= a < rows and 0 <= b < cols and not seen[a, b] and sub[a, b] - sub[i, j] <= lim:
                seen[a, b] = True
                q.append((a, b))
    return False


def test_karst_towers_stand_tall():
    n = tall = 0
    for pid, rid, L in ALL:
        if not L.get("karst"):
            continue
        h = heights(pid, rid)
        for t in L["karst"]:
            x, z, r = t["c"][0], t["c"][1], t["r"]
            base = min(_sample(h, x + math.cos(a) * r * 2.2, z + math.sin(a) * r * 2.2) for a in np.linspace(0, math.tau, 8, endpoint=False))
            n += 1
            tall += _sample(h, x, z) > base + t["h"] * 0.5
    assert n >= 60 and tall >= n * 0.6, (n, tall)


def test_dune_sea_ridges():
    """Solaris's dune sea: ridges across the wind with slip faces under the angle of repose."""
    L = make_layout.build()["planets"]["solaris"]
    h = heights("solaris", "main").astype(np.float64)
    D = L["dune_sea"][0]
    w = math.radians(D["wind"])
    cx, cz = D["c"]
    prof = np.array([_sample(h, cx + math.cos(w) * t, cz + math.sin(w) * t) for t in np.arange(-150, 150, 3.0)])
    assert prof.max() - prof.min() > 6.0
    # the dunes themselves (on flat ground): slip faces under the 35 degree climb limit
    X, Z = bp.grid()
    dunes = bp.dune_sea(np.zeros(X.shape), X, Z, D, 1, np.ones(X.shape))
    gz, gx = np.gradient(dunes, bp.STEP)
    assert np.hypot(gx, gz).max() < math.tan(math.radians(35)), np.hypot(gx, gz).max()
    assert dunes.max() > D["h"] * 0.5


def test_columns_raise_stepped_sheets():
    n = 0
    for pid, rid, L in ALL:
        if not L.get("columns"):
            continue
        h = heights(pid, rid)
        for c in L["columns"]:
            x, z, r = c["c"][0], c["c"][1], c["r"]
            inside = _sample(h, x, z)
            out = np.median([_sample(h, x + math.cos(a) * r * 1.8, z + math.sin(a) * r * 1.8) for a in np.linspace(0, math.tau, 12, endpoint=False)])
            n += inside > out + c["step_h"] * 0.5
    assert n >= 10, n


def test_lod_seams_stay_under_the_skirt():
    """The far terrain mesh keeps every other border sample; on every map a border sample stays
    within 12 m (TerrainChunks.SKIRT x 0.75) of its neighbours' line, cliffs and towers included
    (bake_planets.relax_seams; the game's test_terrain checks the main maps the same way)."""
    for pid, rid, _L in ALL:
        h = heights(pid, rid)
        for s in (1, 2):
            for line in range(0, bp.N, bp.CHUNK_CELLS):
                i = np.arange(s, bp.N - s, 2 * s)
                a = np.abs(h[line, i] - (h[line, i - s] + h[line, i + s]) * 0.5).max()
                b = np.abs(h[i, line] - (h[i - s, line] + h[i + s, line]) * 0.5).max()
                assert max(a, b) < 12.0, (pid, rid, line, s, max(a, b))


@pytest.mark.parametrize("pid", ["aether", "mnemosyne", "verdant"])
def test_landforms_leave_the_landing_cave_and_river_alone(pid):
    """Baking with and without the landforms gives the same ground on the landing pad, the cave
    mouth and along the river channel (the protection mask)."""
    L = make_layout.build()["planets"][pid]
    bare = {k: v for k, v in L.items() if k not in KINDS}
    a = bp.bake(pid, L)["h"]
    b = bp.bake(pid, bare)["h"]
    X, Z = bp.grid()
    lx, lz = L["landing"]
    cx, cz = L["cave"]["entrance"]
    keep = (np.hypot(X - lx, Z - lz) < 90) | (np.hypot(X - cx, Z - cz) < 95)
    d, _ = bp.polyline_distance(X, Z, bp.catmull_rom(L["river"]["points"], spacing=9.0))
    keep |= d < L["river"]["width"] * 3.0 + 20
    assert np.abs(a[keep] - b[keep]).max() < 1e-3
    assert np.abs(a - b).max() > 5.0, "the landforms change the rest of the map"
