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
