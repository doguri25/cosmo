"""Automatic escape ramps for trap hollows (v4.1, deferred minor M4).

A trap is ground the explorer can walk down into but not back out of. The game's judge is
game/tests/test_minors_v41.gd :: test_no_traps_over_150_m2 (and test_review_v4.gd ::
test_no_large_traps_on_any_map); this file ports it:
  * every map is sampled on a 6 m grid (every second baked height);
  * a step to a neighbour may rise at most tan(climb limit) x 6 m, where the limit is 35 degrees,
    or 15 degrees on ice (TerrainSurface.classify: the night side of a tidally locked world with
    snow, and the wet shore band and river banks of a frozen world);
  * liquid deeper than 1.5 m is a wall, except a sea the suit floats in (water, black water,
    acid), which can be swum across;
  * from the landing (+12 m) a forward flood finds where you can walk to, a backward flood where
    you can walk back from; cells reached forward but not backward are trapped.

The finder repeats: in the biggest trap, take its lowest dry cell (the floor of the pit) as the
ramp foot "a" and, as its top "b", the nearest cell reachable both ways that is MIN_LEN..MAX_LEN
away, with a gentle grade (GRADE, ICE_GRADE on worlds with ice) and a straight corridor that stays
on dry land, off rivers, lakes and seas; it bakes the map again with the ramp and looks again,
until no trap is bigger than STOP_CELLS cells.

Ramps are stored in tools/terrain/auto_ramps.json ({map: [{"a", "b", "w"}, ...]}).
make_layout.py and make_regions.py append them to the layout's "ramps" after the hand-placed
ones, and the baker blends them in (bake_planets.ramp). A map without an entry bakes exactly as
before.

Usage (then run make_layout.py / make_regions.py and bake the changed maps):
  python3 tools/terrain/auto_ramps.py check [map ...]   # the biggest trap of each map
  python3 tools/terrain/auto_ramps.py find [map ...]    # find ramps for maps with traps, store them
Maps: "<planet>" is the main map, "<planet>__<region>" a region. No maps: all of them.
"""
import json
import math
import pathlib
import sys
from collections import deque

import numpy as np
from scipy import ndimage

import bake_planets as bp

STORE = pathlib.Path(__file__).resolve().with_name("auto_ramps.json")
STEP = 6.0                 # m, the judge's grid
NS = (bp.N - 1) // 2 + 1   # 257 samples per side
CLIMB_DEG = 35.0           # PlayerPhysics.CLIMB_MAX_DEG
ICE_CLIMB_DEG = 15.0       # PlayerPhysics.ICE_CLIMB_MAX_DEG
LIMIT_M2 = 150.0           # the judge's limit for one trap
STOP_CELLS = 2             # the finder stops when no trap has more cells than this (72 m2)
GRADE = 0.3                # ramp rise per metre on rock and soil
ICE_GRADE = 0.2            # on worlds with ice (15 degree limit)
MIN_LEN = 24.0             # m
MAX_LEN = 200.0
WIDTH = 12.0               # half-width of the corridor (m)
MAX_RAMPS = 8              # per map
DRY = 0.5                  # m above the sea a ramp's corridor stays
WET_BIOMES = (bp.BIOME["ocean"], bp.BIOME["lake"], bp.BIOME["river"])

# Planet data the ice rule needs (GroundLook.snow_for, GroundLook.wet_for, TerrainSurface.frozen of
# game/data/planets.gd); planets not listed never have ice.
ICE = {"glacies": {"snow": 0.7, "wet": 0.8, "frozen": True},
       "terminus": {"snow": 0.3, "wet": 1.0, "frozen": False},
       "meteora": {"snow": 0.05, "wet": 1.0, "frozen": True}}
# Seas the suit sinks in or that burn (PlayerPhysics.floats is false, or lava): walls, not swims.
NO_SWIM = {"pyro", "glacies"}


def split(name):
    return tuple(name.split("__")) if "__" in name else (name, "main")


def stored():
    return json.loads(STORE.read_text(encoding="utf-8")) if STORE.exists() else {}


def layout_of(name, auto=None):
    """The layout of a map with `auto` ({map: ramps}) as its automatic ramps (None: the stored ones)."""
    import make_layout
    import make_regions
    pid, rid = split(name)
    if rid == "main":
        return make_layout.build(auto)["planets"][pid]
    return make_regions.region_layout(pid, rid, make_regions.REGIONS[pid][rid], auto)


def all_maps():
    import make_layout
    import make_regions
    out = list(make_layout.build({})["planets"])
    for pid, regs in make_regions.REGIONS.items():
        out += [f"{pid}__{rid}" for rid in regs]
    return out


def _ss(a, b, x):
    t = np.clip((x - a) / (b - a), 0.0, 1.0)
    return t * t * (3.0 - 2.0 * t)


def climb_limits(pid, h, biome, wl):
    """Rise allowed from each sample (m per 6 m step), with TerrainSurface's ice rule."""
    hs = h[::2, ::2].astype(np.float64)
    bs = biome[::2, ::2]
    hp = np.pad(h.astype(np.float64), 1, mode="edge")   # HeightField.normal_at: +-3 m, clamped
    dx = (hp[1:-1, :-2] - hp[1:-1, 2:])[::2, ::2]
    dz = (hp[:-2, 1:-1] - hp[2:, 1:-1])[::2, ::2]
    ny = (2.0 * bp.STEP) / np.sqrt(dx * dx + (2.0 * bp.STEP) ** 2 + dz * dz)
    slope = 1.0 - ny
    ice = np.zeros(hs.shape, dtype=bool)
    p = ICE.get(pid)
    if p is not None:
        rel = hs - wl
        steep = _ss(0.28, 0.46, slope) > 0.5     # cliffs are rock whatever the world
        night = (bs == bp.BIOME["night"]) & (p["snow"] > 0.0)
        wet = 1.0 - _ss(0.9, 1.5, rel)
        wet = np.where(bs == bp.BIOME["river"], np.maximum(wet, 0.65), wet) * p["wet"]
        shore = (wet > 0.5) & (rel > -0.2) & p["frozen"]
        ice = ~steep & (night | shore)
    lim = np.where(ice, math.tan(math.radians(ICE_CLIMB_DEG)), math.tan(math.radians(CLIMB_DEG))) * STEP
    return hs, lim, ice


def _flood(hh, lim, start, wet, reverse):
    n = hh.shape[0]
    flat = hh.ravel()
    fl = lim.ravel()
    seen = np.zeros(n * n, dtype=bool)
    seen[start] = True
    q = deque([start])
    while q:
        c = q.popleft()
        cz, cx = divmod(c, n)
        for o, ok in ((c + 1, cx + 1 < n), (c - 1, cx > 0), (c + n, cz + 1 < n), (c - n, cz > 0)):
            if not ok or seen[o] or flat[o] < wet:
                continue
            if reverse:
                if flat[c] - flat[o] <= fl[o]:
                    seen[o] = True
                    q.append(o)
            elif flat[o] - flat[c] <= fl[c]:
                seen[o] = True
                q.append(o)
    return seen.reshape(n, n)


def judge(name, h, biome, landing, wl):
    """(trapped, both_ways, cluster labels, cluster sizes, heights on the 6 m grid, ice)."""
    pid, _ = split(name)
    hh, lim, ice = climb_limits(pid, h, biome, wl)
    wet = wl - 1.5
    if pid not in NO_SWIM:
        sea = hh < wet
        hh = np.where(sea, wl, hh)
        lim = np.where(sea, 1e6, lim)
        wet = -1e9
    sx = int(math.floor((landing[0] + bp.HALF) / STEP + 0.5))
    sz = int(math.floor((landing[1] + 12.0 + bp.HALF) / STEP + 0.5))
    s = min(max(sz, 0), NS - 1) * NS + min(max(sx, 0), NS - 1)
    fwd = _flood(hh, lim, s, wet, False)
    back = _flood(hh, lim, s, wet, True)
    trapped = fwd & ~back
    labels, k = ndimage.label(trapped)   # 4-connected, like the judge
    sizes = np.bincount(labels.ravel(), minlength=k + 1)
    sizes[0] = 0
    return trapped, fwd & back, labels, sizes, hh, ice


def bake_map(name, L):
    pid, _ = split(name)
    res = bp.bake(pid, L)
    return res["h16"].astype(np.float32), res["biome"]


def biggest(name, L):
    h, b = bake_map(name, L)
    _, _, _, sizes, _, _ = judge(name, h, b, L["landing"], float(L["water_level"]))
    return int(sizes.max()) * STEP * STEP


def _coord(i):
    return -bp.HALF + i * STEP


def _corridor_dry(h, biome, wl, a, b):
    """The corridor from a to b stays on dry land off rivers, lakes and seas. A foot in the
    shallows (a shore you can wade into but not climb out of) may start in liquid no deeper than
    the judge's 1.5 m: once on dry land the corridor stays there."""
    ln = math.hypot(b[0] - a[0], b[1] - a[1])
    landed = False
    for k in range(int(ln / 3.0) + 1):
        t = k * 3.0 / ln if ln > 0 else 0.0
        x, z = a[0] + (b[0] - a[0]) * t, a[1] + (b[1] - a[1]) * t
        ix = min(max(int(round((x + bp.HALF) / bp.STEP)), 0), bp.N - 1)
        iz = min(max(int(round((z + bp.HALF) / bp.STEP)), 0), bp.N - 1)
        dry = h[iz, ix] >= wl + DRY and biome[iz, ix] not in WET_BIOMES
        if dry:
            landed = True
        elif landed or h[iz, ix] < wl - 1.5 or biome[iz, ix] in WET_BIOMES:
            return False
    return landed


def next_ramp(name, h, biome, L):
    """The ramp out of the biggest trap of a baked map, or None (no trap, or no ramp fits)."""
    pid, _ = split(name)
    wl = float(L["water_level"])
    trapped, ok, labels, sizes, hh, _ = judge(name, h, biome, L["landing"], wl)
    if sizes.max() <= STOP_CELLS:
        return None
    grade = ICE_GRADE if pid in ICE else GRADE
    oz, ox = np.nonzero(ok)
    bx, bz = _coord(ox), _coord(oz)
    for lab in np.argsort(-sizes):
        if sizes[lab] <= STOP_CELLS:
            break
        tz, tx = np.nonzero(labels == lab)
        # feet: the lowest cells of the trap (the floor of the pit; a trap that is all shallows,
        # a shore under a steep bank, starts its ramp in the shallows); the shortest ramp wins
        best = None
        for k in np.argsort(hh[tz, tx])[:40]:
            a = (_coord(tx[k]), _coord(tz[k]))
            ha = bp.height_at(h, *a)
            d = np.hypot(bx - a[0], bz - a[1])
            g = np.abs(hh[oz, ox] - ha) / np.maximum(d, 1.0)
            cand = np.nonzero((d >= MIN_LEN) & (d <= MAX_LEN) & (g <= grade))[0]
            for j in cand[np.argsort(d[cand])]:
                if best is not None and d[j] >= best[0]:
                    break
                b = (float(bx[j]), float(bz[j]))
                if _corridor_dry(h, biome, wl, a, b):
                    best = (float(d[j]), {"a": [float(a[0]), float(a[1])], "b": [b[0], b[1]], "w": WIDTH})
                    break
        if best is not None:
            return best[1]
    return None


def find(name):
    """Ramps that leave no trap over STOP_CELLS cells on a map ([] when it has none)."""
    L = layout_of(name, {})
    ramps = []
    for _ in range(MAX_RAMPS):
        Lr = dict(L, ramps=L.get("ramps", []) + ramps)
        h, b = bake_map(name, Lr)
        rp = next_ramp(name, h, b, Lr)
        if rp is None:
            break
        ramps.append(rp)
    return ramps


def main(args):
    cmd = args[0] if args else "check"
    names = args[1:] or all_maps()
    if cmd == "check":
        for name in names:
            area = biggest(name, layout_of(name))
            print(f"{name}: biggest trap {area:.0f} m2{'  <-- over ' + str(int(LIMIT_M2)) if area > LIMIT_M2 else ''}")
    elif cmd == "find":
        data = stored()
        for name in names:
            ramps = find(name)
            if ramps:
                data[name] = ramps
            else:
                data.pop(name, None)
            area = biggest(name, layout_of(name, {name: ramps}))
            print(f"{name}: {len(ramps)} ramps, biggest trap after {area:.0f} m2", json.dumps(ramps))
        STORE.write_text(json.dumps(dict(sorted(data.items())), indent=1) + "\n", encoding="utf-8")
        print("wrote", STORE)
    else:
        raise SystemExit(__doc__)


if __name__ == "__main__":
    main(sys.argv[1:])
