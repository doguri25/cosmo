"""Offline terrain baker (spec §4.4).

Reads game/data/world_layout.json and writes, per planet, into game/assets/terrain/:
  <id>_h.bin     513x513 float16 little-endian heights, row = z, col = x
  <id>_biome.bin 513x513 uint8 biome ids (see BIOME)
  <id>_map.png   colour map with hillshade, for the in-game world map
  <id>_meta.json river centreline [[x, z, surface_h], ...] + probe points (+ creek_line when
                 the layout has a "creek", a second small river)
World coords: x, z in [-768, 768], grid spacing 3 m, origin at centre.

Usage: python3 tools/terrain/bake_planets.py [planet_id ...]
"""
import json
import math
import pathlib
import struct
import sys
import zlib

import numpy as np

ROOT = pathlib.Path(__file__).resolve().parents[2]
LAYOUT = ROOT / "game" / "data" / "world_layout.json"
OUT = ROOT / "game" / "assets" / "terrain"
N = 513
SIZE = 1536.0
HALF = SIZE / 2
STEP = SIZE / (N - 1)

BIOME = {"plain": 0, "beach": 1, "ocean": 2, "lake": 3, "river": 4, "rock": 5, "high": 6,
         "crater": 7, "cave": 8, "landing": 9, "zone": 10, "day": 11, "night": 12}
# tidally locked worlds: open ground farther than this (fraction of the shader's side scale,
# SIZE * 0.42) toward the fixed sun is scorched desert ("day"), away from it ice ("night");
# between lies the habitable terminator belt (plain)
TIDAL_BAND = 0.35
TIDAL_SIDE_SCALE = SIZE * 0.42   # = terrain.gdshader: dot(xz, side_dir) / (world_size * 0.42)
RIVER_BANK_ABOVE = 0.6   # bank height above water level at the mouth
RIVER_SURFACE_BELOW_BANK = 0.9
# crossing type -> (radius fully shallow, radius where the shallow bed ends), metres
FORD_REACH = {"stones": (5, 12), "ford": (9, 16)}
# a creek (layout "creek", e.g. Pyro's acid creek): low banks, a narrow valley, thin liquid
CREEK_BANK_LIFT = 1.2
CREEK_VALLEY = 2.5
CREEK_SURFACE_BELOW_BANK = 0.5
CREEK_CROSS = 1.5      # bank follows the lowest ground out to 1.5 widths either side
CREEK_SMOOTH_K = 5     # +-15 m smoothing: a short, steep creek follows its slope

_layout_cache = None


def layout(pid):
    global _layout_cache
    if _layout_cache is None:
        _layout_cache = json.loads(LAYOUT.read_text(encoding="utf-8"))
    return _layout_cache["planets"][pid]


# ---------------------------------------------------------------- noise
def _value_noise(x, z, seed):
    xi = np.floor(x).astype(np.int64)
    zi = np.floor(z).astype(np.int64)
    xf = x - xi
    zf = z - zi

    def h(ix, iz):
        v = (ix * 374761393 + iz * 668265263 + seed * 1442695041) & 0xFFFFFFFF
        v = ((v ^ (v >> 13)) * 1274126177) & 0xFFFFFFFF
        return ((v ^ (v >> 16)) & 0xFFFF) / 65535.0

    u = xf * xf * (3 - 2 * xf)
    w = zf * zf * (3 - 2 * zf)
    a = h(xi, zi)
    b = h(xi + 1, zi)
    c = h(xi, zi + 1)
    d = h(xi + 1, zi + 1)
    return a + (b - a) * u + (c - a) * w + (a - b - c + d) * u * w


def fbm(x, z, seed, octaves=5):
    total = np.zeros_like(x)
    amp, freq, norm = 0.5, 1.0, 0.0
    for o in range(octaves):
        total += amp * _value_noise(x * freq, z * freq, seed + o * 31)
        norm += amp
        amp *= 0.5
        freq *= 2.03
    return total / norm


def smoothstep(e0, e1, x):
    t = np.clip((x - e0) / (e1 - e0), 0.0, 1.0)
    return t * t * (3 - 2 * t)


# ---------------------------------------------------------------- river geometry
def catmull_rom(points, spacing=3.0):
    pts = [np.array(p, dtype=np.float64) for p in points]
    pts = [pts[0] * 2 - pts[1]] + pts + [pts[-1] * 2 - pts[-2]]
    out = []
    for i in range(1, len(pts) - 2):
        p0, p1, p2, p3 = pts[i - 1], pts[i], pts[i + 1], pts[i + 2]
        seg = np.linalg.norm(p2 - p1)
        steps = max(2, int(seg / spacing))
        for s in range(steps):
            t = s / steps
            t2, t3 = t * t, t * t * t
            out.append(0.5 * ((2 * p1) + (-p0 + p2) * t + (2 * p0 - 5 * p1 + 4 * p2 - p3) * t2 + (-p0 + 3 * p1 - 3 * p2 + p3) * t3))
    out.append(pts[-2])
    return np.array(out)


def polyline_distance(px, pz, line):
    """Distance from each grid point to the polyline, plus the parameter t (0..1) of the closest point."""
    best = np.full(px.shape, np.inf)
    best_t = np.zeros(px.shape)
    seg_len = np.linalg.norm(np.diff(line, axis=0), axis=1)
    cum = np.concatenate([[0], np.cumsum(seg_len)])
    total = cum[-1]
    for i in range(len(line) - 1):
        ax, az = line[i]
        bx, bz = line[i + 1]
        dx, dz = bx - ax, bz - az
        l2 = dx * dx + dz * dz or 1.0
        u = np.clip(((px - ax) * dx + (pz - az) * dz) / l2, 0, 1)
        qx, qz = ax + u * dx, az + u * dz
        d = np.hypot(px - qx, pz - qz)
        m = d < best
        best = np.where(m, d, best)
        best_t = np.where(m, (cum[i] + u * seg_len[i]) / total, best_t)
    return best, best_t


def river_bank_profile(h, line, wl, cross=0.0, k=15):
    """Bank height along the centreline: follows the natural ground 1.5 m below it,
    smoothed over +-k samples, and never rises downstream (cumulative minimum), ending at the
    sea. cross > 0: follow the lowest ground of the cross-section out to `cross` m on either
    side, so a channel on a hillside cuts into the slope instead of spilling over its low bank."""
    nat = np.array([bilinear(h, x, z) for x, z in line])
    if cross > 0.0:
        tan = np.gradient(line, axis=0)
        tan /= np.maximum(np.linalg.norm(tan, axis=1, keepdims=True), 1e-6)
        nrm = np.stack([-tan[:, 1], tan[:, 0]], axis=1) * cross
        for side in (1.0, -1.0):
            nat = np.minimum(nat, [bilinear(h, x, z) for x, z in line + nrm * side])
    pad = np.pad(nat, (k, k), mode="edge")
    smooth = np.convolve(pad, np.ones(2 * k + 1) / (2 * k + 1), mode="same")[k:-k]
    prof = np.minimum.accumulate(smooth - 1.5)
    floor = wl + RIVER_BANK_ABOVE
    prof = np.maximum(prof, floor)
    prof[-1] = floor
    return prof


def carve_channel(h, biome, X, Z, R, wl, ocean_mask, bank_lift=3.0, valley_mult=3.0,
                  surface_below=RIVER_SURFACE_BELOW_BANK, cross=0.0, smooth_k=15):
    """Cuts a river channel along R["points"] (width, depth, crossings) into h and marks it as
    river biome. Returns (h, centreline [[x, z, liquid surface], ...] every ~6 m)."""
    line = catmull_rom(R["points"], spacing=3.0)
    dist, t = polyline_distance(X, Z, line)
    w = float(R["width"])
    depth = float(R["depth"])
    bank_line = river_bank_profile(h, line, wl, cross * w, smooth_k)
    seg_len = np.linalg.norm(np.diff(line, axis=0), axis=1)
    cum = np.concatenate([[0], np.cumsum(seg_len)]) / max(1e-6, np.sum(seg_len))
    bank = np.interp(t, cum, bank_line)
    bed = bank - depth
    core, valley = w * 0.5, w * valley_mult
    sv = smoothstep(core, valley, dist)
    lifted = np.maximum(h, bank + bank_lift * smoothstep(core, core + w, dist))
    lifted = lifted * (1 - ocean_mask) + h * ocean_mask
    carved = bed + (lifted - bed) * sv
    in_valley = dist < valley
    river_h = np.where(in_valley, np.where(h < bed, h, carved), h)
    # fords at stepping-stone crossings and natural fords: shallow bed (a ford is a longer
    # shallow stretch you wade through, spec §4.5)
    for cx, cz, kind in R.get("crossings", []):
        if kind in FORD_REACH:
            r_full, r_edge = FORD_REACH[kind]
            dc = np.hypot(X - cx, Z - cz)
            ford = smoothstep(r_edge, r_full, dc) * (dist < core + 2)
            river_h = river_h * (1 - ford) + (bank - surface_below - 0.35) * ford
    biome[dist < core + 1.0] = BIOME["river"]
    out = []
    for i in range(0, len(line), 2):
        surf = bank_line[i] - surface_below
        out.append([round(float(line[i][0]), 2), round(float(line[i][1]), 2), round(float(surf), 3)])
    return river_h, out


def tidal_bands(biome, X, Z, sun_az, offset=0.0):
    """Day side / terminator belt / night side on open ground (plain, highland) of a tidally
    locked world whose fixed sun stands at azimuth sun_az (0 = -Z, 90 = +X, as SkyWeather).
    offset shifts the whole map toward the sun (> 0, a region on the day side) or away from it
    (< 0, the night side); the terrain shader's side_offset uses the same value."""
    a = math.radians(sun_az)
    side = (X * math.sin(a) - Z * math.cos(a)) / TIDAL_SIDE_SCALE + offset
    open_ground = (biome == BIOME["plain"]) | (biome == BIOME["high"])
    out = biome.copy()
    out[open_ground & (side > TIDAL_BAND)] = BIOME["day"]
    out[open_ground & (side < -TIDAL_BAND)] = BIOME["night"]
    return out


# ---------------------------------------------------------------- bake
def grid():
    coords = np.linspace(-HALF, HALF, N)
    X, Z = np.meshgrid(coords, coords)  # rows = z, cols = x
    return X, Z


def bake(pid, L=None):
    """L: a layout dict to bake instead of world_layout.json's (make_regions.py bakes regions)."""
    L = layout(pid) if L is None else L
    seed = int(L["seed"])
    amp = float(L["amp"])
    wl = float(L["water_level"])
    X, Z = grid()
    rng = np.random.default_rng(seed)

    # base terrain
    h = (fbm(X * 0.0042, Z * 0.0042, seed) - 0.5) * amp * 2.0
    h += (fbm(X * 0.018, Z * 0.018, seed + 7, 3) - 0.5) * amp * 0.22
    ridge = 1.0 - np.abs(fbm(X * 0.006, Z * 0.006, seed + 11, 4) * 2 - 1)
    h += ridge ** 3 * amp * 0.55
    if L.get("dunes"):
        h += np.sin(X * 0.035 + fbm(X * 0.01, Z * 0.01, seed + 3) * 6) * np.cos(Z * 0.021) * 3.2
    h += 4.0  # keep most land above water

    for p in L.get("peaks", []):
        d = np.hypot(X - p["c"][0], Z - p["c"][1])
        h += p["h"] * np.exp(-(d / p["r"]) ** 2 * 2.2)

    # v4 Thalassia: an archipelago — the sea covers everything but the islands
    if L.get("archipelago"):
        h = archipelago(h, X, Z, L, seed, wl)
    # v4 Nyx: a fine network of low ridges, like veins under the skin of the living ground
    if L.get("veins"):
        vein = 1.0 - np.abs(fbm(X * 0.011, Z * 0.011, seed + 41, 4) * 2 - 1)
        h += vein ** 7 * VEIN_H

    biome = np.zeros((N, N), dtype=np.uint8)

    for c in L.get("craters", []):
        d = np.hypot(X - c["c"][0], Z - c["c"][1])
        r = c["r"]
        if c["depth"] < 0:  # volcano cone with caldera
            cone = np.clip(1 - d / (r * 2.4), 0, 1) ** 1.6 * (-c["depth"]) * 1.4
            pit = smoothstep(r * 0.55, 0, d) * (-c["depth"]) * 0.9
            h += cone - pit
        else:
            rim = np.exp(-((d - r) / (r * 0.18)) ** 2) * c["depth"] * 0.6
            pit = smoothstep(r, 0, d) * c["depth"]
            h += rim - pit
            if c.get("peak"):   # complex crater: the floor rebounds into a central peak
                h += np.exp(-(d / (r * 0.16)) ** 2) * c["depth"] * 0.55
        biome[d < r * 1.1] = BIOME["crater"]

    # ocean and lake basins
    oc = L["ocean"]
    d_oc = np.hypot(X - oc["c"][0], Z - oc["c"][1])
    s = smoothstep(oc["r"], oc["r"] * 0.55, d_oc)
    h = h * (1 - s) + (wl - 11.0) * s
    ocean_mask = smoothstep(oc["r"] * 1.05, oc["r"] * 0.85, d_oc)
    lk = L["lake"]
    d_lk = np.hypot(X - lk["c"][0], Z - lk["c"][1])
    s = smoothstep(lk["r"], lk["r"] * 0.45, d_lk)
    h = h * (1 - s) + (wl - 4.5) * s

    # crevasse trenches (carved after basins so they cut through)
    for zdef in L.get("hazard_zones", []):
        if zdef["type"] != "crevasse":
            continue
        a = math.radians(zdef["angle"])
        dx, dz = math.cos(a), math.sin(a)
        rx, rz = X - zdef["c"][0], Z - zdef["c"][1]
        along = rx * dx + rz * dz
        across = np.abs(-rx * dz + rz * dx)
        inside = (np.abs(along) < zdef["len"] / 2)
        # 10 m deep with 25 m ramps at both ends so a fallen explorer can walk out
        depth = smoothstep(4.0, 1.2, across) * smoothstep(zdef["len"] / 2, zdef["len"] / 2 - 25, np.abs(along)) * 10.0
        h = np.where(inside, h - depth, h)

    # river valley
    river_line = []
    R = L["river"]
    if R["points"]:
        h, river_line = carve_channel(h, biome, X, Z, R, wl, ocean_mask)
    # second, small river (Pyro's acid creek): narrow, shallow, low banks
    creek_line = []
    if L.get("creek"):
        h, creek_line = carve_channel(h, biome, X, Z, L["creek"], wl, ocean_mask,
                                      bank_lift=CREEK_BANK_LIFT, valley_mult=CREEK_VALLEY, surface_below=CREEK_SURFACE_BELOW_BANK,
                                      cross=CREEK_CROSS, smooth_k=CREEK_SMOOTH_K)

    # cave entrance: hill behind, flat apron in front
    cave = L.get("cave", {})
    if cave.get("entrance"):
        cx, cz = cave["entrance"]
        fa = math.radians(cave["facing_deg"])
        fx, fz = math.sin(fa), math.cos(fa)
        hx, hz = cx - fx * 55, cz - fz * 55
        d_hill = np.hypot(X - hx, Z - hz)
        base = float(bilinear(h, cx, cz))
        base = max(base, wl + 3.0)
        h += np.exp(-(d_hill / 52.0) ** 2 * 1.6) * 34.0
        d_c = np.hypot(X - cx, Z - cz)
        s = smoothstep(34, 18, d_c)
        h = h * (1 - s) + base * s
        biome[d_c < 18] = BIOME["cave"]

    # landing site / city flatten
    lx, lz = L["landing"]
    flat_r = 45.0
    city = L.get("city")
    pts = [(lx, lz, flat_r, flat_r * 2.0)]
    if city:
        pts.append((city["c"][0], city["c"][1], city["r"], city["r"] * 1.5))
    for (fx_, fz_, r0, r1) in pts:
        d = np.hypot(X - fx_, Z - fz_)
        s = smoothstep(r1, r0, d)
        target = max(wl + 3.0, 1.4)
        h = h * (1 - s) + target * s
        biome[d < r0] = BIOME["landing"]

    # border mountains (square, so corners are walled too)
    edge = np.maximum(np.abs(X), np.abs(Z))
    h += np.clip((edge - 640) / 128.0, 0, None) ** 2 * 90.0 + (edge > 640) * fbm(X * 0.02, Z * 0.02, seed + 99, 3) * 12

    # light thermal smoothing
    for _ in range(2):
        h[1:-1, 1:-1] = h[1:-1, 1:-1] * 0.6 + 0.1 * (h[:-2, 1:-1] + h[2:, 1:-1] + h[1:-1, :-2] + h[1:-1, 2:])

    # v4 Nyx: tall hoodoo-like spires (steep sides, rounded tops), added after the smoothing so
    # they keep their shape
    for f in L.get("formations", []):
        d = np.hypot(X - f["c"][0], Z - f["c"][1])
        h += np.clip(1 - (d / f["r"]) ** 1.6, 0, 1) ** 0.8 * f["h"]

    # v4.2 landforms (mesas, canyons, terraces, sinkholes, karst, dune sea, basalt columns): after
    # the smoothing so cliffs stay crisp, kept off the landing, cave, rivers, POIs, seas and
    # craters by a protection mask
    if any(L.get(k) for k in LANDFORMS):
        before = h
        h = landforms(h, X, Z, L, seed, wl)
        h = relax_seams(h, np.abs(h - before) > 0.3)

    # v4 escape ramps (layout "ramps", world coords): a walkable grade from the floor of a pit the
    # noise or a crater made ("a") up to open ground ("b"), so no map has a hollow you cannot leave
    for rp in L.get("ramps", []):
        h = ramp(h, X, Z, rp["a"], rp["b"], float(rp.get("w", 14.0)))

    # biomes from height / slope
    gz, gx = np.gradient(h, STEP)
    slope = np.hypot(gx, gz)
    free = biome == 0
    # "open_sea" (a region flooded by its sea, e.g. an archipelago): all ground under water is sea
    sea = (d_oc < oc["r"] * 1.05) | bool(L.get("open_sea", False))
    biome[free & (h < wl - 0.3) & sea] = BIOME["ocean"]
    biome[free & (h < wl - 0.3) & (d_lk < lk["r"] * 1.05)] = BIOME["lake"]
    if L.get("archipelago"):   # every flooded cell of an archipelago is open sea
        biome[(biome == 0) & (h < wl - 0.3)] = BIOME["ocean"]
    free = biome == 0
    biome[free & (h < wl + 1.6)] = BIOME["beach"]
    biome[free & (h > wl + 22)] = BIOME["high"]
    biome[(biome == 0) | (biome == BIOME["high"])] = np.where(slope[(biome == 0) | (biome == BIOME["high"])] > 0.75, BIOME["rock"], biome[(biome == 0) | (biome == BIOME["high"])])
    if L.get("tidal_lock"):
        biome = tidal_bands(biome, X, Z, float(L["sun_az"]), float(L.get("tidal_offset", 0.0)))
    for zdef in L.get("hazard_zones", []):
        d = np.hypot(X - zdef["c"][0], Z - zdef["c"][1])
        biome[(d < zdef["r"]) & (biome != BIOME["river"])] = BIOME["zone"]

    h = h.astype(np.float32)
    h16 = h.astype(np.float16)
    probe = []
    hq = h16.astype(np.float32)
    for _ in range(32):
        x, z = (round(float(v), 3) for v in rng.uniform(-700, 700, 2))
        probe.append({"x": x, "z": z, "h": round(float(bilinear(hq, x, z)), 5)})
    return {"h": hq, "h16": h16, "biome": biome, "river_line": river_line, "creek_line": creek_line, "probe": probe, "water_level": wl}


VEIN_H = 1.7   # Nyx vein ridges, metres


# ---------------------------------------------------------------- v4.2 landforms
# Layout keys, in the order they are applied: broad reshaping first (dunes, terraces), then what
# stands up (mesas, karst towers, basalt column steps), then what is cut (canyons, sinkholes).
LANDFORMS = ("dune_sea", "terraces", "mesas", "karst", "columns", "canyons", "sinkholes")
CANYON_GRADE = 0.2     # the floor of a canyon climbs at most this (m per m), ends included
SINK_GRADE = 0.24      # the ramp side of a sinkhole
DRY_FLOOR = 2.0        # m above the sea a dry canyon or sinkhole floor stays (the sea plane covers the map)
WET_FLOOR = 2.5        # m below the sea the floor of a flooded sinkhole (cenote, blue hole) lies


def protect_mask(L, X, Z):
    """0..1, 1 where a landform must leave the ground alone: the landing pad and city, the cave
    mouth and its hill, rivers and their valleys (with the crossings), POIs, hazard zones, the sea,
    lakes, craters and volcano cones, Nyx's spires, and the border (and the strider's loop past it)."""
    P = np.zeros(X.shape)

    def keep(d, r_in, r_out):
        np.maximum(P, smoothstep(r_out, r_in, d), out=P)

    lx, lz = L["landing"]
    keep(np.hypot(X - lx, Z - lz), 95.0, 150.0)
    city = L.get("city")
    if city:
        keep(np.hypot(X - city["c"][0], Z - city["c"][1]), city["r"] * 1.2, city["r"] * 1.6)
    cave = L.get("cave") or {}
    if cave.get("entrance"):
        cx, cz = cave["entrance"]
        fa = math.radians(cave["facing_deg"])
        keep(np.hypot(X - cx, Z - cz), 100.0, 145.0)
        keep(np.hypot(X - (cx - math.sin(fa) * 55), Z - (cz - math.cos(fa) * 55)), 90.0, 130.0)
    for key, valley in (("river", 3.0), ("creek", CREEK_VALLEY)):
        R = L.get(key) or {}
        if R.get("points"):
            d, _ = polyline_distance(X, Z, catmull_rom(R["points"], spacing=9.0))
            w = float(R["width"]) * valley
            keep(d, w + 25.0, w + 60.0)
    for p in L.get("pois", []):
        keep(np.hypot(X - p["c"][0], Z - p["c"][1]), 35.0, 60.0)
    for z in L.get("hazard_zones", []):
        keep(np.hypot(X - z["c"][0], Z - z["c"][1]), z["r"] + 20.0, z["r"] + 50.0)
    oc = L["ocean"]
    keep(np.hypot(X - oc["c"][0], Z - oc["c"][1]), oc["r"] * 1.05, oc["r"] * 1.2)
    lk = L["lake"]
    keep(np.hypot(X - lk["c"][0], Z - lk["c"][1]), lk["r"] * 1.2, lk["r"] * 1.5)
    for c in L.get("craters", []):
        r = c["r"] * (2.4 if c["depth"] < 0 else 1.25)
        keep(np.hypot(X - c["c"][0], Z - c["c"][1]), r, r * 1.3)
    for f in L.get("formations", []):
        keep(np.hypot(X - f["c"][0], Z - f["c"][1]), f["r"] * 2.5, f["r"] * 4.0)
    np.maximum(P, smoothstep(560.0, 610.0, np.maximum(np.abs(X), np.abs(Z))), out=P)
    return P


def sample(h, x, z):
    """Bilinear heights at arrays of world points (bilinear() for many points at once)."""
    fx = np.clip((np.asarray(x, dtype=np.float64) + HALF) / STEP, 0.0, N - 1.0001)
    fz = np.clip((np.asarray(z, dtype=np.float64) + HALF) / STEP, 0.0, N - 1.0001)
    ix = fx.astype(np.int64)
    iz = fz.astype(np.int64)
    tx = fx - ix
    tz = fz - iz
    return ((h[iz, ix] * (1 - tx) + h[iz, ix + 1] * tx) * (1 - tz)
            + (h[iz + 1, ix] * (1 - tx) + h[iz + 1, ix + 1] * tx) * tz)


def _box(cx, cz, reach):
    """Row / column slices of the grid within `reach` m of (cx, cz) (landforms work on a crop)."""
    def sl(c):
        a = int(max(0, math.floor((c - reach + HALF) / STEP)))
        b = int(min(N, math.ceil((c + reach + HALF) / STEP) + 1))
        return slice(a, max(a, b))
    return sl(cz), sl(cx)


def _blob(X, Z, f, seed, rough=0.28):
    """Normalised distance (1 at the rim) of an irregular ellipse: radius r, aspect e, major axis
    at angle a (deg); noise frays the outline into spurs and alcoves."""
    a = math.radians(f.get("a", 0.0))
    rx, rz = X - f["c"][0], Z - f["c"][1]
    xr = rx * math.cos(a) + rz * math.sin(a)
    zr = -rx * math.sin(a) + rz * math.cos(a)
    r = float(f["r"])
    t = np.sqrt((xr / r) ** 2 + (zr / (r * float(f.get("e", 1.0)))) ** 2)
    # broad lobes, then spurs and gullies (finer noise, stronger where it is sharpened)
    spur = np.abs(fbm(X * 0.03, Z * 0.03, seed + 1, 3) - 0.5) * 2.0
    return t + rough * (fbm(X * 0.012, Z * 0.012, seed, 4) - 0.5) + 0.45 * rough * (spur - 0.4)


def dune_sea(h, X, Z, D, seed, free):
    """Big transverse dune ridges across the wind: a long gentle windward slope, a short slip
    face near the angle of repose on the lee side, sinuous crests that split and merge."""
    cx, cz = D["c"]
    R, H, lam = float(D["r"]), float(D["h"]), float(D.get("wl", 110.0))
    w = math.radians(D["wind"])
    u = (X - cx) * math.cos(w) + (Z - cz) * math.sin(w)
    v = -(X - cx) * math.sin(w) + (Z - cz) * math.cos(w)
    d = np.hypot(X - cx, Z - cz) * (1.0 + 0.6 * (fbm(X * 0.004, Z * 0.004, seed + 51, 3) - 0.5))
    m = smoothstep(R, R * 0.6, d)
    phase = (u / lam + 0.3 * np.sin(v / (lam * 1.7) + 6.0 * fbm(X * 0.003, Z * 0.003, seed + 53, 3))
             + 0.9 * (fbm(X * 0.006, Z * 0.006, seed + 55, 3) - 0.5))
    f = phase - np.floor(phase)
    a = 0.78
    # windward slope rounding over the crest, then a sharp brink and a straight slip face
    p = np.where(f < a, np.sin(0.5 * np.pi * np.clip(f / a, 0.0, 1.0)), 1.0 - (f - a) / (1.0 - a))
    amp = H * np.clip(0.55 + 1.1 * (fbm(X * 0.005, Z * 0.005, seed + 57, 3) - 0.5), 0.15, 1.0)
    return h + p * amp * m * free   # only raised: the troughs keep the old ground (no new pools)


def terraces(h, X, Z, T, seed, free):
    """Stepped benches: the ground is quantised into `step` m levels with flat treads and risers
    no steeper than ~33 degrees (the riser share grows with the natural slope); they fade out on
    steep ground and at the edge of the area."""
    rows, cols = _box(T["c"][0], T["c"][1], T["r"] * 1.4)
    hh, Xc, Zc = h[rows, cols], X[rows, cols], Z[rows, cols]
    step = float(T["step"])
    d = np.hypot(Xc - T["c"][0], Zc - T["c"][1]) * (1.0 + 0.5 * (fbm(Xc * 0.008, Zc * 0.008, seed + 61, 3) - 0.5))
    gz, gx = np.gradient(hh, STEP)
    slope = np.hypot(gx, gz)
    m = smoothstep(T["r"], T["r"] * 0.6, d) * (1.0 - smoothstep(0.3, 0.45, slope)) * free[rows, cols]
    q = (hh + step * 0.7 * (fbm(Xc * 0.03, Zc * 0.03, seed + 63, 3) - 0.5)) / step
    k = np.clip(1.5 * slope / 0.62, 0.15, 1.0)
    fl = np.floor(q)
    t = smoothstep(1.0 - k, 1.0, q - fl)
    out = h.copy()
    out[rows, cols] = hh + ((fl + t) * step - hh) * m
    return out


def mesa(h, X, Z, M, seed, free):
    """A table mountain (or a butte, when small): a flat caprock top `h` m above the ground at
    its centre, cliffs ~9 m wide all round, and a talus apron at their foot."""
    R = float(M["r"]) * max(1.0, float(M.get("e", 1.0)))
    rows, cols = _box(M["c"][0], M["c"][1], R * 1.7 + 20)
    hh, Xc, Zc = h[rows, cols], X[rows, cols], Z[rows, cols]
    t = _blob(Xc, Zc, M, seed, rough=0.42)
    cw = 8.0 / float(M["r"])
    aw = float(M.get("apron", 0.4))
    S = smoothstep(1.0, 1.0 - cw, t)
    apron = smoothstep(1.0 + aw, 1.0, t) ** 1.8   # concave scree slope
    top = float(bilinear(h, *M["c"])) + float(M["h"]) + 0.6 * (fbm(Xc * 0.05, Zc * 0.05, seed + 3, 2) - 0.5)
    ap = hh + 0.38 * float(M["h"]) * apron
    hn = np.maximum(ap + (top - ap) * S, hh)
    out = h.copy()
    out[rows, cols] = hh + (hn - hh) * free[rows, cols]
    return out


def karst(h, X, Z, towers, seed, free):
    """Clusters of tall, narrow limestone towers: near-vertical fluted sides, domed tops, a little
    scree at the foot."""
    T = np.zeros(h.shape)
    for k, tw in enumerate(towers):
        r, ht = float(tw["r"]), float(tw["h"])
        rows, cols = _box(tw["c"][0], tw["c"][1], r * 1.9)
        Xc, Zc = X[rows, cols], Z[rows, cols]
        dx, dz = Xc - tw["c"][0], Zc - tw["c"][1]
        d = np.hypot(dx, dz)
        ang = np.arctan2(dz, dx)
        flute = (1.0 + 0.11 * np.sin(ang * 7.0 + k * 1.7) + 0.06 * np.sin(ang * 13.0 + k)
                 + 0.34 * (fbm(Xc * 0.07, Zc * 0.07, seed + 31 + k, 3) - 0.5))
        t = d / (r * flute)
        body = np.clip(1.0 - t ** 3, 0.0, 1.0) ** 0.38
        crown = 1.0 - 0.18 * smoothstep(0.0, 0.8, t) + 0.12 * (fbm(Xc * 0.15, Zc * 0.15, seed + 37 + k, 2) - 0.5)
        foot = 0.1 * smoothstep(1.9, 1.0, t) ** 1.5
        np.maximum(T[rows, cols], (body * 0.9 * crown + foot) * ht, out=T[rows, cols])
    return h + T * free


def columns(h, X, Z, C, seed, free):
    """A basalt lava sheet in columnar steps: `steps` raised benches of `step_h` m whose risers
    (where the props stand the hexagonal columns) are sheer in places and gentle in others, so
    the top can be reached."""
    R = float(C["r"]) * max(1.0, float(C.get("e", 1.0)))
    rows, cols = _box(C["c"][0], C["c"][1], R * 1.6 + 20)
    Xc, Zc = X[rows, cols], Z[rows, cols]
    gentle = smoothstep(0.5, 0.64, fbm(Xc * 0.012, Zc * 0.012, seed + 71, 3))
    total = np.zeros(Xc.shape)
    sh = float(C.get("step_h", 3.0))
    for i in range(int(C.get("steps", 3))):
        # each sheet has its own frayed outline (lobes of separate flows), not a ring of the last
        off = math.radians(float(C.get("a", 0.0)) + 130.0 * i)
        sheet = dict(C, r=float(C["r"]) * (1.0 - i * 0.3), a=float(C.get("a", 0.0)) + 37.0 * i,
                     c=[C["c"][0] + math.cos(off) * C["r"] * 0.3 * min(i, 1), C["c"][1] + math.sin(off) * C["r"] * 0.3 * min(i, 1)])
        t = _blob(Xc, Zc, sheet, seed + 13 * i, rough=0.42)
        wd = (4.0 + 34.0 * gentle) / float(sheet["r"])
        total += sh * (1.0 + 0.35 * i) * smoothstep(1.0 + wd * 0.5, 1.0 - wd * 0.5, t)
    out = h.copy()
    out[rows, cols] = h[rows, cols] + total * free[rows, cols]
    return out


def canyon(h, X, Z, Cn, seed, free, wl):
    """A winding gorge along `points`: a flat floor `w` m half-wide (it narrows and widens), walls
    with a ledge, depth `d` below the smoothed ground; the depth tapers to nothing at both ends
    and the floor never climbs steeper than CANYON_GRADE, so you can walk in and out."""
    line = catmull_rom(Cn["points"], spacing=6.0)
    xs, zs = line[:, 0], line[:, 1]
    reach = float(Cn["w"]) * 1.6 + float(Cn["d"]) * 1.2 + 30.0
    a = int(max(0, math.floor((zs.min() - reach + HALF) / STEP)))
    b = int(min(N, math.ceil((zs.max() + reach + HALF) / STEP) + 1))
    c = int(max(0, math.floor((xs.min() - reach + HALF) / STEP)))
    e = int(min(N, math.ceil((xs.max() + reach + HALF) / STEP) + 1))
    rows, cols = slice(a, b), slice(c, e)
    hh, Xc, Zc = h[rows, cols], X[rows, cols], Z[rows, cols]
    dist, t = polyline_distance(Xc, Zc, line)
    seg = np.linalg.norm(np.diff(line, axis=0), axis=1)
    s_m = np.concatenate([[0.0], np.cumsum(seg)])
    total = s_m[-1]
    cum = s_m / max(total, 1e-6)
    g = sample(h, xs, zs)
    k = 5
    g = np.convolve(np.pad(g, (k, k), mode="edge"), np.ones(2 * k + 1) / (2 * k + 1), mode="same")[k:-k]
    depth = float(Cn["d"])
    lend = depth / CANYON_GRADE
    floor = g - depth * smoothstep(0.0, lend, s_m) * smoothstep(total, total - lend, s_m)
    for i in range(1, len(floor)):
        floor[i] = min(floor[i], floor[i - 1] + CANYON_GRADE * seg[i - 1])
    for i in range(len(floor) - 2, -1, -1):
        floor[i] = min(floor[i], floor[i + 1] + CANYON_GRADE * seg[i])
    floor = np.maximum(floor, wl + DRY_FLOOR)
    wn = _value_noise(s_m / 70.0, np.full(s_m.shape, 0.5), seed + 81)
    wline = float(Cn["w"]) * (0.7 + 0.6 * wn)
    F = np.interp(t, cum, floor)
    W = np.interp(t, cum, wline)
    dist = dist + 5.0 * (fbm(Xc * 0.05, Zc * 0.05, seed + 83, 3) - 0.5)
    ww = np.maximum(6.0, 0.35 * (hh - F))
    s2 = 0.62 * smoothstep(W, W + ww * 0.5, dist) + 0.38 * smoothstep(W + ww * 0.62, W + ww, dist)
    hn = np.minimum(hh, F + (hh - F) * s2)
    out = h.copy()
    out[rows, cols] = hh + (hn - hh) * free[rows, cols]
    return out


def sinkhole(h, X, Z, S, seed, free, wl):
    """A round collapse `d` m deep with sheer walls and one walkable side: a ramp corridor from
    the floor out to `ramp_to` at SINK_GRADE. A wet one (cenote, blue hole) floors below the sea
    and holds water; a dry one keeps its floor above it."""
    cx, cz = S["c"]
    r = float(S["r"])
    g0 = float(bilinear(h, cx, cz))
    floor = g0 - float(S["d"])
    # a wet one floods only where its floor comes near the sea anyway (no 30 m deep well on a hill)
    wet = bool(S.get("wet")) and floor < wl + 3.0
    floor = min(floor, wl - WET_FLOOR) if wet else max(floor, wl + DRY_FLOOR)
    rows, cols = _box(cx, cz, r * 1.3)
    hh, Xc, Zc = h[rows, cols], X[rows, cols], Z[rows, cols]
    d = np.hypot(Xc - cx, Zc - cz) * (1.0 + 0.16 * (fbm(Xc * 0.06, Zc * 0.06, seed + 91, 3) - 0.5))
    s = smoothstep(r * 0.68, r, d) ** 1.3
    bowl = floor + 0.8 * np.clip(d / (r * 0.68), 0.0, 1.0) ** 2
    out = h.copy()
    out[rows, cols] = np.minimum(hh, bowl + (hh - bowl) * s)
    # the walkable side: a corridor graded from the floor up to open ground, toward `ramp_to` when
    # the ground there allows SINK_GRADE, else the nearest way out that does (on a hillside, the
    # downhill side)
    a, b = sink_ramp(h, free, S, floor)
    out = np.minimum(out, ramp(out, X, Z, a, b, 7.0))
    return h + (out - h) * free


def sink_ramp(h, free, S, floor):
    """(foot, top) of a sinkhole's ramp: the shortest corridor from the floor to unprotected ground
    it can reach at SINK_GRADE, trying the layout's direction first and then the others around it."""
    cx, cz = S["c"]
    r = float(S["r"])
    bx, bz = S["ramp_to"]
    a0 = math.atan2(bz - cz, bx - cx)
    best = None
    for k in range(16):
        turn = ((k + 1) // 2) * (1 if k % 2 else -1)
        ang = a0 + turn * math.tau / 16
        dx, dz = math.cos(ang), math.sin(ang)
        for dist in np.arange(r + 8.0, r + 230.0, 6.0):
            px, pz = cx + dx * dist, cz + dz * dist
            run = dist - 0.4 * r
            if bilinear(free, px, pz) < 0.95:
                break
            if bilinear(h, px, pz) - floor <= SINK_GRADE * run:
                if best is None or run < best[0] * 0.85:
                    best = (run, (cx + dx * r * 0.4, cz + dz * r * 0.4), (px, pz))
                break
    if best is None:
        ux, uz = bx - cx, bz - cz
        n = math.hypot(ux, uz) or 1.0
        return (cx + ux / n * r * 0.4, cz + uz / n * r * 0.4), (bx, bz)
    return best[1], best[2]


CHUNK_CELLS = 64     # = TerrainChunks.CHUNK_CELLS: chunk borders every 64 samples (192 m)
SEAM_LIMIT = 11.0    # m; TerrainChunks.SKIRT (16 m) x 0.75 is what its skirt can hide


def relax_seams(h, changed, limit=SEAM_LIMIT):
    """The game's far terrain mesh keeps every other sample of a chunk's border, and its skirt hides
    the difference only up to 12 m (test_terrain: test_chunks_have_near_and_far_lods). Where a
    landform's cliff crosses a chunk border so steeply that a sample leaves the line of its two
    neighbours (1 or 2 samples away) by more than `limit`, the ground in a band across the border is
    eased toward its average along the border; only cells the landforms changed are touched."""
    h = h.copy()
    lines = list(range(0, N, CHUNK_CELLS))
    near = np.zeros(h.shape, dtype=bool)
    k = 6
    for ln in lines:
        near[max(0, ln - k):ln + k + 1, :] = True
        near[:, max(0, ln - k):ln + k + 1] = True
    changed = changed & near
    if not changed.any():
        return h
    for _ in range(8):
        worst = 0.0
        for axis in (0, 1):
            g = h if axis == 0 else h.T       # rows of g run along a border line
            cg = changed if axis == 0 else changed.T
            for ln in lines:
                row = g[ln]
                bad = np.zeros(N, dtype=bool)
                for s in (1, 2):
                    i = np.arange(s, N - s)
                    dev = np.abs(row[i] - (row[i - s] + row[i + s]) * 0.5)
                    worst = max(worst, float(dev[cg[ln, i]].max()) if cg[ln, i].any() else 0.0)
                    hit = i[(dev > limit) & cg[ln, i]]
                    for d in range(-3, 4):
                        bad[np.clip(hit + d, 0, N - 1)] = True
                if not bad.any():
                    continue
                for d in range(-k, k + 1):
                    r = ln + d
                    if r < 0 or r >= N:
                        continue
                    w = 1.0 - abs(d) / (k + 1.0)
                    src = g[r].copy()
                    sm = np.convolve(np.pad(src, 3, mode="edge"), np.ones(7) / 7.0, mode="same")[3:-3]
                    m = bad & cg[r]
                    g[r, m] = src[m] + (sm[m] - src[m]) * w
        if worst <= limit:
            break
    return h


def landforms(h, X, Z, L, seed, wl):
    free = 1.0 - protect_mask(L, X, Z)
    for i, D in enumerate(L.get("dune_sea", [])):   # gentle ground: dunes may come closer
        h = dune_sea(h, X, Z, D, seed + 500 + i, free ** 0.3)
    for i, T in enumerate(L.get("terraces", [])):
        h = terraces(h, X, Z, T, seed + 520 + i, free)
    for i, M in enumerate(L.get("mesas", [])):
        h = mesa(h, X, Z, M, seed + 540 + i * 3, free)
    if L.get("karst"):
        h = karst(h, X, Z, L["karst"], seed + 600, free)
    for i, C in enumerate(L.get("columns", [])):
        h = columns(h, X, Z, C, seed + 660 + i, free)
    for i, Cn in enumerate(L.get("canyons", [])):
        h = canyon(h, X, Z, Cn, seed + 700 + i * 3, free, wl)
    for i, S in enumerate(L.get("sinkholes", [])):
        h = sinkhole(h, X, Z, S, seed + 760 + i, free, wl)
    return h


def archipelago(h, X, Z, L, seed, wl):
    """Keeps the ground where the island mask is up (noise islands, the layout's islands, a band
    along the strait) and lowers the rest to an uneven sea floor; islands stand clear of the sea."""
    a = L["archipelago"]
    keep = smoothstep(a["noise_keep"], a["noise_keep"] + 0.08, fbm(X * 0.0062, Z * 0.0062, seed + 21, 4))
    for isl in a["islands"]:
        d = np.hypot(X - isl["c"][0], Z - isl["c"][1])
        keep = np.maximum(keep, smoothstep(isl["r"], isl["r"] * 0.55, d))
    R = L["river"]
    if R["points"]:
        dist, _ = polyline_distance(X, Z, catmull_rom(R["points"], spacing=6.0))
        keep = np.maximum(keep, smoothstep(a["strait_band"], a["strait_band"] * 0.5, dist))
    floor = a["sea_floor"] + (fbm(X * 0.01, Z * 0.01, seed + 23, 3) - 0.5) * 6.0
    land = np.maximum(h, wl + 0.8 + 4.0 * fbm(X * 0.02, Z * 0.02, seed + 25, 3))
    return floor * (1 - keep) + land * keep


def ramp(h, X, Z, a, b, w):
    """Blends a straight corridor (half-width w, soft edges) from a to b into a linear grade
    between the ground heights at its two ends."""
    ax, az = a
    bx, bz = b
    ha = float(bilinear(h, ax, az))
    hb = float(bilinear(h, bx, bz))
    vx, vz = bx - ax, bz - az
    t = np.clip(((X - ax) * vx + (Z - az) * vz) / (vx * vx + vz * vz), 0.0, 1.0)
    d = np.hypot(X - (ax + t * vx), Z - (az + t * vz))
    s = smoothstep(w, w * 0.4, d)
    return h * (1 - s) + (ha + (hb - ha) * t) * s


def bilinear(h, x, z):
    fx = (x + HALF) / STEP
    fz = (z + HALF) / STEP
    fx = min(max(fx, 0.0), N - 1.0001)
    fz = min(max(fz, 0.0), N - 1.0001)
    ix, iz = int(fx), int(fz)
    tx, tz = fx - ix, fz - iz
    a = h[iz, ix]
    b = h[iz, ix + 1]
    c = h[iz + 1, ix]
    d = h[iz + 1, ix + 1]
    return (a * (1 - tx) + b * tx) * (1 - tz) + (c * (1 - tx) + d * tx) * tz


def height_at(h, x, z):
    return float(bilinear(h, x, z))


# ---------------------------------------------------------------- outputs
MAP_COLORS = {
    0: (90, 120, 95), 1: (190, 180, 140), 2: (30, 70, 110), 3: (50, 110, 150), 4: (70, 170, 220),
    5: (110, 105, 100), 6: (150, 150, 145), 7: (120, 80, 70), 8: (170, 120, 230), 9: (220, 220, 230), 10: (240, 120, 80),
    11: (192, 112, 63), 12: (223, 232, 239),
}


def write_png(path, rgb):
    hgt, wid, _ = rgb.shape
    raw = b"".join(b"\x00" + rgb[y].tobytes() for y in range(hgt))

    def chunk(tag, data):
        return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF)

    png = b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", wid, hgt, 8, 2, 0, 0, 0))
    png += chunk(b"IDAT", zlib.compress(raw, 9)) + chunk(b"IEND", b"")
    path.write_bytes(png)


def colour_map(res, ground):
    biome = res["biome"]
    h = res["h"]
    rgb = np.zeros((N, N, 3), dtype=np.float32)
    for k, col in MAP_COLORS.items():
        rgb[biome == k] = col
    plain = np.array(ground, dtype=np.float32)
    rgb[biome == 0] = plain
    gz, gx = np.gradient(h, STEP)
    shade = np.clip(0.75 + (gx * -0.6 + gz * -0.4), 0.45, 1.25)
    rgb *= shade[..., None]
    return np.clip(rgb, 0, 255).astype(np.uint8)


def hex_rgb(s):
    s = s.lstrip("#")
    return [int(s[i:i + 2], 16) for i in (0, 2, 4)]


PLAIN_COLOR = {"novaterra": "#4f7d52", "aether": "#2f5a52", "verdant": "#1f5c33", "solaris": "#c48a4c",
               "pyro": "#3f2420", "glacies": "#a9c4d8", "architect": "#3b2560",
               "mnemosyne": "#a68b62", "abyssia": "#2a1f45", "terminus": "#8a6a52", "lumen": "#2f4f7f",
               "thalassia": "#4f8f6a", "meteora": "#776a60", "nyx": "#3d2346"}


def save(pid, res):
    OUT.mkdir(parents=True, exist_ok=True)
    (OUT / f"{pid}_h.bin").write_bytes(res["h16"].astype("<f2").tobytes())
    (OUT / f"{pid}_biome.bin").write_bytes(res["biome"].tobytes())
    write_png(OUT / f"{pid}_map.png", colour_map(res, hex_rgb(PLAIN_COLOR[pid])))
    meta = {"water_level": res["water_level"], "river_line": res["river_line"], "probe": res["probe"],
            "size": SIZE, "n": N}
    if res["creek_line"]:
        meta["creek_line"] = res["creek_line"]   # [[x, z, surface_h], ...] source -> mouth
    (OUT / f"{pid}_meta.json").write_text(json.dumps(meta), encoding="utf-8")


def main(ids):
    data = json.loads(LAYOUT.read_text(encoding="utf-8"))
    ids = ids or list(data["planets"].keys())
    for pid in ids:
        res = bake(pid)
        save(pid, res)
        print(f"{pid}: h {res['h'].min():.1f}..{res['h'].max():.1f}, river pts {len(res['river_line'])}")


if __name__ == "__main__":
    main(sys.argv[1:])
