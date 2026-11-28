"""Ground material textures for the terrain shader (spec v3.2 §2.1). numpy only, tileable.

Five materials, one SIZE x SIZE RGBA tile each, stacked vertically in one PNG that Godot
imports as a Texture2DArray (one layer per material, game/shaders/terrain.gdshader):
  R, G  surface normal x, y in tangent space (u -> +x, v -> rows down; z = sqrt(1 - x² - y²))
  B     height 0..1, used to blend materials by height (stones poke through sand, ...)
  A     albedo modulation 0..1 (the shader multiplies the ground colour by 2 * A)
Layers (fixed order, MATERIALS): 0 sand/dust, 1 soil/moss, 2 gravel, 3 rock, 4 snow/ice.

Every pattern is built from integer frequencies per tile (frequency-filtered noise, cellular
noise on a wrapped jittered grid, waves with whole cycles), so all tiles repeat seamlessly.
A tile is TILE_M metres wide at the shader's near scale; the normals come from the heights in
metres (AMP) so the relief is physically plausible.

Usage: python3 tools/terrain/make_ground_textures.py   (writes game/assets/terrain/ground_materials.png
       and the 512 px phone array ground_materials_low.png; --low-only redoes just the latter)
"""
import math
import pathlib
import struct
import sys
import zlib

import numpy as np

ROOT = pathlib.Path(__file__).resolve().parents[2]
OUT = ROOT / "game" / "assets" / "terrain" / "ground_materials.png"
OUT_LOW = ROOT / "game" / "assets" / "terrain" / "ground_materials_low.png"   # phones (low quality)
SIZE = 1024
LOW_SIZE = 512
TILE_M = 2.0
MATERIALS = ["sand", "soil", "gravel", "rock", "snow"]
ALIASES = {"dust": "sand", "moss": "soil", "ice": "snow", "grit": "gravel", "ash": "gravel"}
SEEDS = {"sand": 3201, "soil": 3202, "gravel": 3203, "rock": 3204, "snow": 3205}
# relief of each material in metres over one tile (drives the normal map strength)
AMP = {"sand": 0.012, "soil": 0.022, "gravel": 0.028, "rock": 0.045, "snow": 0.016}
ALPHA_MIN = 8   # albedo is never 0: lossless WebP may rewrite RGB under alpha 0


def layer(name):
    """Texture2DArray layer of a material name (aliases: dust, moss, ice, grit, ash)."""
    return MATERIALS.index(ALIASES.get(name, name))


# ---------------------------------------------------------------- tileable building blocks
def _uv(s):
    u = (np.arange(s) + 0.5) / s
    return np.meshgrid(u, u)   # U along columns, V along rows


def spectral(rng, s, lo, hi, beta=1.0, stretch=1.0, angle=0.0):
    """Band-limited noise (zero mean, unit std) between lo and hi cycles per tile, ~1/f^beta.
    White noise filtered in frequency space, so it wraps exactly. stretch > 1 makes the
    features longer along `angle` (radians from +u)."""
    f = np.fft.fftfreq(s) * s
    fx, fy = np.meshgrid(f, f)
    ca, sa = math.cos(angle), math.sin(angle)
    along = fx * ca + fy * sa
    across = -fx * sa + fy * ca
    r = np.sqrt((along * stretch) ** 2 + across ** 2)
    win = (1.0 - np.exp(-(r / lo) ** 4)) * np.exp(-(r / hi) ** 4)
    amp = win / np.maximum(r, 1.0) ** beta
    out = np.real(np.fft.ifft2(np.fft.fft2(rng.standard_normal((s, s))) * amp))
    out -= out.mean()
    return out / (out.std() + 1e-12)


def cells(rng, s, n, jitter=0.9):
    """Cellular noise on an n x n jittered grid that wraps: F1, F2 (cell units), the id of the
    nearest point and the offset (dx, dy) from that point to the pixel."""
    pts = rng.random((n, n, 2)) * jitter + (1.0 - jitter) * 0.5
    x = (np.arange(s) + 0.5) / s * n
    X, Y = np.meshgrid(x, x)
    ci = np.floor(X).astype(np.int64)
    cj = np.floor(Y).astype(np.int64)
    f1 = np.full((s, s), np.inf)
    f2 = np.full((s, s), np.inf)
    idx = np.zeros((s, s), dtype=np.int64)
    ox = np.zeros((s, s))
    oy = np.zeros((s, s))
    for dj in (-1, 0, 1):
        for di in (-1, 0, 1):
            cx = ci + di
            cy = cj + dj
            wx = cx % n
            wy = cy % n
            dx = X - (cx + pts[wy, wx, 0])
            dy = Y - (cy + pts[wy, wx, 1])
            d = np.sqrt(dx * dx + dy * dy)
            closer = d < f1
            f2 = np.where(closer, f1, np.minimum(f2, d))
            f1 = np.where(closer, d, f1)
            idx = np.where(closer, wy * n + wx, idx)
            ox = np.where(closer, dx, ox)
            oy = np.where(closer, dy, oy)
    return f1, f2, idx, ox, oy


def smooth(x):
    x = np.clip(x, 0.0, 1.0)
    return x * x * (3.0 - 2.0 * x)


def ridge(n):
    """Ridged noise: 1 on the zero crossings of n, 0 one standard deviation away."""
    return np.clip(1.0 - np.abs(n), 0.0, 1.0)


def norm01(a, lo=0.5, hi=99.5):
    p0, p1 = np.percentile(a, [lo, hi])
    return np.clip((a - p0) / max(p1 - p0, 1e-9), 0.0, 1.0)


def ripple_profile(p):
    """Asymmetric ripple over one cycle: long gentle stoss slope, short steep lee face."""
    return np.where(p < 0.72, smooth(p / 0.72), 1.0 - smooth((p - 0.72) / 0.28))


# ---------------------------------------------------------------- materials
def _sand(s, rng):
    U, V = _uv(s)
    warp = spectral(rng, s, 1, 5, 1.5)
    warp2 = spectral(rng, s, 1, 6, 1.5)
    rip1 = ripple_profile((13 * U + 4 * V + 0.35 * warp) % 1.0)
    rip2 = ripple_profile((10 * U + 8 * V + 0.45 * warp2) % 1.0)
    mask = smooth(0.5 + 0.6 * spectral(rng, s, 1, 4, 2.0))   # where the cross set takes over
    rip = rip1 * (1.0 - 0.45 * mask) + rip2 * 0.45 * mask
    low = spectral(rng, s, 1, 6, 2.0)
    grain = spectral(rng, s, 160, 600, 0.0)
    heavy = spectral(rng, s, 120, 600, 0.0)
    h = 0.72 * rip + 0.12 * norm01(low) + 0.05 * grain
    alb = 0.5 + 0.06 * (rip - 0.5) + 0.035 * low + 0.025 * grain
    alb -= (heavy > 1.4) * (1.0 - rip) * 0.16           # dark heavy grains collect in the troughs
    alb += (grain > 2.7) * 0.18                          # bright quartz grains
    return h, alb


def _soil(s, rng):
    lumps = spectral(rng, s, 6, 30, 1.3)                    # soft, uneven soil surface
    n = 16
    f1, _, idx, _, _ = cells(rng, s, n)
    rnd = rng.random(n * n)
    crumb = np.sqrt(np.clip(1.0 - (f1 / (0.22 + 0.2 * rnd[idx])) ** 2, 0.0, 1.0)) * (rnd > 0.5)[idx]   # scattered clods
    moss = smooth(0.45 + 0.55 * spectral(rng, s, 2, 9, 1.5))   # moss cushions
    fuzz = spectral(rng, s, 60, 320, 0.5)
    r1 = ridge(spectral(rng, s, 3, 12, 1.2)) ** 14
    r2 = ridge(spectral(rng, s, 5, 20, 1.2)) ** 18
    roots = np.maximum(r1, 0.7 * r2)                          # fine roots
    fine = spectral(rng, s, 20, 140, 1.0)
    bare = 1.0 - moss
    h = 0.28 * norm01(lumps) + 0.18 * crumb * bare + 0.32 * moss + 0.08 * fuzz * moss + 0.12 * roots * bare + 0.04 * fine
    alb = 0.5 + 0.04 * lumps + 0.1 * (moss - 0.5) + 0.035 * fuzz * moss + 0.1 * roots * bare + 0.03 * fine
    alb += 0.05 * (crumb - 0.3) * bare
    return h, alb


def _gravel(s, rng):
    n = 26
    f1, f2, idx, _, _ = cells(rng, s, n, 0.85)
    radius = (0.2 + 0.28 * rng.random(n * n) ** 1.5)[idx]   # rounded stones of mixed size, gaps between
    hs = (0.55 + 0.45 * rng.random(n * n))[idx]
    shade = rng.random(n * n)[idx]
    dome = np.sqrt(np.clip(1.0 - (f1 / radius) ** 2, 0.0, 1.0))
    stone = dome * hs * smooth((f2 - f1) / 0.08)
    m = 84
    g1, g2, gidx, _, _ = cells(rng, s, m)
    ge = np.clip((g2 - g1) / 0.6, 0.0, 1.0)
    gshade = rng.random(m * m)[gidx]
    fines = np.sqrt(ge) * 0.3 * (0.5 + 0.5 * rng.random(m * m))[gidx]
    grain = spectral(rng, s, 150, 600, 0.0)
    on_stone = stone >= fines
    h = np.maximum(stone, fines) + 0.025 * grain
    alb_stone = (0.52 + 0.28 * (shade - 0.5)) * (0.8 + 0.2 * dome)
    alb_fine = (0.42 + 0.12 * (gshade - 0.5)) * (0.85 + 0.15 * ge)
    alb = np.where(on_stone, alb_stone, alb_fine) + 0.03 * grain
    return h, alb


def _rock(s, rng):
    U, V = _uv(s)
    warp = spectral(rng, s, 1, 4, 1.5)
    f1, f2, _, _, _ = cells(rng, s, 4)
    crack1 = 1.0 - smooth((f2 - f1) / 0.035)
    a1, a2, _, _, _ = cells(rng, s, 11)
    crack2 = (1.0 - smooth((a2 - a1) / 0.05)) * smooth(0.35 + 0.8 * spectral(rng, s, 1, 4, 1.0))
    bands = 6
    t = bands * V + 0.3 * warp
    b = t % 1.0
    ledge = smooth(b / 0.2) * 0.6 + b * 0.4                 # layered ledges (strata)
    band_tone = (rng.random(bands) - 0.5)[np.floor(t).astype(np.int64) % bands]
    fbm = spectral(rng, s, 2, 420, 1.0)
    grain = spectral(rng, s, 150, 600, 0.0)
    h = 0.42 * norm01(fbm) + 0.3 * ledge - 0.35 * crack1 - 0.18 * crack2
    alb = 0.5 + 0.16 * band_tone + 0.06 * fbm - 0.22 * crack1 - 0.12 * crack2 + 0.035 * grain
    return h, alb


def _snow(s, rng):
    drift = spectral(rng, s, 1, 6, 2.0)
    sast = ridge(spectral(rng, s, 2, 40, 1.2, stretch=5.0, angle=0.35)) ** 3   # wind ridges
    n = 40
    _, _, idx, ox, oy = cells(rng, s, n)
    gx = rng.normal(0.0, 1.0, n * n)
    gy = rng.normal(0.0, 1.0, n * n)
    facet = gx[idx] * ox + gy[idx] * oy                    # tilted crystal facets
    grain = spectral(rng, s, 150, 600, 0.0)
    sparkle = rng.random((s, s))
    h = 0.42 * norm01(drift) + 0.36 * sast + 0.07 * facet + 0.025 * grain
    alb = 0.5 + 0.04 * drift + 0.05 * (sast - 0.3) + 0.012 * facet + 0.02 * grain
    alb += (sparkle > 0.9985) * 0.4                          # glints
    return h, alb


BUILDERS = {"sand": _sand, "soil": _soil, "gravel": _gravel, "rock": _rock, "snow": _snow}


def normals(h_m, s):
    """Tangent-space normal (x, y) of a height map in metres, central differences with wrap."""
    px = TILE_M / s
    dx = (np.roll(h_m, -1, axis=1) - np.roll(h_m, 1, axis=1)) / (2.0 * px)
    dy = (np.roll(h_m, -1, axis=0) - np.roll(h_m, 1, axis=0)) / (2.0 * px)
    inv = 1.0 / np.sqrt(dx * dx + dy * dy + 1.0)
    return -dx * inv, -dy * inv


def make_material(name, s=SIZE):
    """{"height", "albedo", "nx", "ny"} arrays (s x s) of one material; deterministic."""
    rng = np.random.default_rng(SEEDS[name])
    h, alb = BUILDERS[name](s, rng)
    h = norm01(h)
    nx, ny = normals(h * AMP[name], s)
    alb = np.clip(alb, ALPHA_MIN / 255.0, 1.0)
    return {"height": h, "albedo": alb, "nx": nx, "ny": ny}


def pack(mats):
    """RGBA uint8 image: the material tiles stacked top to bottom in layer order."""
    tiles = []
    for m in mats:
        rgba = np.stack([m["nx"] * 0.5 + 0.5, m["ny"] * 0.5 + 0.5, m["height"], m["albedo"]], axis=-1)
        t = np.clip(np.round(rgba * 255.0), 0, 255).astype(np.uint8)
        t[..., 3] = np.maximum(t[..., 3], ALPHA_MIN)
        tiles.append(t)
    return np.concatenate(tiles, axis=0)


# ---------------------------------------------------------------- PNG (RGBA8, "Up" filter)
def _chunk(tag, data):
    return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF)


def write_png(path, rgba):
    hgt, wid, _ = rgba.shape
    rows = rgba.reshape(hgt, wid * 4)
    prev = np.vstack([np.zeros((1, wid * 4), dtype=np.uint8), rows[:-1]])
    up = (rows.astype(np.int16) - prev).astype(np.uint8)
    raw = np.hstack([np.full((hgt, 1), 2, dtype=np.uint8), up]).tobytes()
    png = b"\x89PNG\r\n\x1a\n" + _chunk(b"IHDR", struct.pack(">IIBBBBB", wid, hgt, 8, 6, 0, 0, 0))
    png += _chunk(b"IDAT", zlib.compress(raw, 9)) + _chunk(b"IEND", b"")
    pathlib.Path(path).write_bytes(png)


def read_png(path):
    """Reads an 8-bit RGBA PNG written by write_png (filters None / Up)."""
    data = pathlib.Path(path).read_bytes()
    pos = 8
    idat = b""
    wid = hgt = 0
    while pos < len(data):
        n = struct.unpack(">I", data[pos:pos + 4])[0]
        tag = data[pos + 4:pos + 8]
        body = data[pos + 8:pos + 8 + n]
        if tag == b"IHDR":
            wid, hgt, depth, ctype = struct.unpack(">IIBB", body[:10])
            assert depth == 8 and ctype == 6, "RGBA8 only"
        elif tag == b"IDAT":
            idat += body
        pos += 12 + n
    raw = np.frombuffer(zlib.decompress(idat), dtype=np.uint8).reshape(hgt, 1 + wid * 4)
    filt = raw[:, 0]
    assert np.all((filt == 0) | (filt == 2)), "filters None / Up only"
    rows = raw[:, 1:].astype(np.uint16)
    out = np.zeros_like(rows)
    acc = np.zeros(wid * 4, dtype=np.uint16)
    for y in range(hgt):
        acc = (rows[y] + (acc if filt[y] == 2 else 0)) & 0xFF
        out[y] = acc
    return out.astype(np.uint8).reshape(hgt, wid, 4)


def downsample(rgba, factor=2):
    """The stacked array at 1/factor size (box filter per tile; tiles stay seamless)."""
    h, w, c = rgba.shape
    out = rgba.reshape(h // factor, factor, w // factor, factor, c).astype(np.float64).mean(axis=(1, 3))
    out = np.clip(np.round(out), 0, 255).astype(np.uint8)
    out[..., 3] = np.maximum(out[..., 3], ALPHA_MIN)
    return out


def write_low(rgba):
    low = downsample(rgba, SIZE // LOW_SIZE)
    write_png(OUT_LOW, low)
    print("wrote", OUT_LOW.relative_to(ROOT), low.shape, "%.1f MB" % (OUT_LOW.stat().st_size / 1e6))


def main(argv):
    if "--low-only" in argv:   # derive the phone array from the committed full one
        write_low(read_png(OUT))
        return
    s = int(argv[1]) if len(argv) > 1 else SIZE
    mats = [make_material(name, s) for name in MATERIALS]
    rgba = pack(mats)
    OUT.parent.mkdir(parents=True, exist_ok=True)
    write_png(OUT, rgba)
    print("wrote", OUT.relative_to(ROOT), rgba.shape, "%.1f MB" % (OUT.stat().st_size / 1e6))
    if s == SIZE:
        write_low(rgba)


if __name__ == "__main__":
    main(sys.argv)
