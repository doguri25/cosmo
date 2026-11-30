"""v4.2 sky and planets (spec v4.2 §5b): celestial body maps, night-sky panoramas, cloud layers,
planetary rings and the globes of the 14 playable worlds, all from Blender procedural textures.

Run with the bpy venv (Cycles on CPU, a few minutes per group):
    /root/tools/bpyenv/bin/python tools/blender/gen_v42_sky.py [group-or-name ...]
groups: bodies, rings, panos, clouds, globes (default: all). Then re-import in Godot
(tools/godot.sh --headless --path game --import) and re-render the planet icons
(xvfb-run -a tools/godot.sh --path game --rendering-driver opengl3 -s res://tools/planet_icons.gd).

Writes (PNG, sRGB colour; every file gets a VRAM-compressed .import):
  game/assets/textures/sky/
    body_<name>.png      1024×512 equirect maps of the sky bodies (sky.gdshader draws them as lit
                         spheres). RGB albedo; A = height (moons, giants: bump in the shader) or an
                         emission mask (lava moon, shattered moon, lattice, the dark giant's storms).
    rings.png            1024×16 ring profiles, 4 styles × 4 rows (icy, dusty, debris, crystal):
                         RGB colour, A opacity, inner edge → outer edge left to right.
    pano_<sector>.png    2048×1024 night-sky panoramas (Milky Way band along the equator, nebulae,
                         dust lanes, star clouds, clusters, distant galaxies) for boreas, corvus,
                         lyra, and _low (1024×512) copies for low quality.
    clouds.png           1024² tileable: R thickness (blurred cumulus), G cirrus field, B detail,
                         A cumulus field (equalised: a coverage c shows where field > 1 - c);
                         clouds_low.png 512².
  game/assets/textures/planets/
    globe_<planet>.png   1024×512 equirect surface seen from space: RGB colour, A = liquid /
                         glowing mask (glint on liquids, emission on lava, crystal seas, veins).
    globe_clouds.png     1024×512 shared cloud maps, one style per channel: R cyclones and fronts,
                         G zonal bands, B patchy convection, A thin wisps (equalised like clouds).

How: every field is a Blender shader-node graph (Noise / Voronoi / Vector Rotate / Math nodes,
evaluated on the unit sphere P(lon, lat) of the equirect UV, or on a 4D torus for the tileable
clouds) baked with Cycles (EMIT bake) into float buffers; numpy then grades the fields into
colours with the palettes below (and the planets' own ground and liquid colours from
game/data/planets.gd). Vortices are Vector Rotate nodes about Voronoi feature points (swirl
falloff with distance), the great spot and polar vortex rotate about fixed axes, the polar
hexagon is a hexagonal distance in polar coordinates, craters are profiled from the distance to
projected Voronoi feature points, lineae and canyons from Voronoi edge distances on a
noise-warped sphere. Fixed seeds: running it again gives the same files.
Set V42_SKY_CACHE=<dir> to keep the baked fields between runs while tuning the palettes.
"""
import json
import math
import os
import pathlib
import re
import struct
import sys
import time
import zlib

import numpy as np
import bpy

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))
import common as C  # noqa: E402

SKY = C.ROOT / "game" / "assets" / "textures" / "sky"
PLN = C.ROOT / "game" / "assets" / "textures" / "planets"
PLANETS_GD = C.ROOT / "game" / "data" / "planets.gd"
CACHE = pathlib.Path(os.environ["V42_SKY_CACHE"]) if os.environ.get("V42_SKY_CACHE") else None
TAU = math.pi * 2.0
ORDER = ["novaterra", "aether", "verdant", "solaris", "pyro", "glacies", "architect", "mnemosyne",
         "abyssia", "terminus", "lumen", "thalassia", "meteora", "nyx"]


# ================================================================== node expressions
class S:
    """A node socket in an expression: arithmetic on it adds Math / Vector Math nodes."""
    __slots__ = ("g", "s", "vec")

    def __init__(self, g, s, vec=False):
        self.g = g
        self.s = s
        self.vec = vec

    def __add__(self, o):
        return self.g.bin("ADD", self, o)

    def __radd__(self, o):
        return self.g.bin("ADD", o, self)

    def __sub__(self, o):
        return self.g.bin("SUBTRACT", self, o)

    def __rsub__(self, o):
        return self.g.bin("SUBTRACT", o, self)

    def __mul__(self, o):
        return self.g.bin("MULTIPLY", self, o)

    def __rmul__(self, o):
        return self.g.bin("MULTIPLY", o, self)

    def __truediv__(self, o):
        return self.g.bin("DIVIDE", self, o)

    def __rtruediv__(self, o):
        return self.g.bin("DIVIDE", o, self)

    def __neg__(self):
        return self.g.bin("MULTIPLY", self, -1.0)

    @property
    def x(self):
        return self.g.sep(self)[0]

    @property
    def y(self):
        return self.g.sep(self)[1]

    @property
    def z(self):
        return self.g.sep(self)[2]


def _isvec(a):
    return (isinstance(a, S) and a.vec) or (isinstance(a, (tuple, list)) and len(a) == 3)


class Vor:
    pass


class G:
    """Graph builder for one bake: the UV, the sphere point P and node helpers."""

    def __init__(self, nt):
        self.N = nt.nodes
        self.L = nt.links
        self._sep = {}
        uv = self.N.new("ShaderNodeTexCoord").outputs["UV"]
        sp = self.N.new("ShaderNodeSeparateXYZ")
        self.L.new(uv, sp.inputs[0])
        self.u = S(self, sp.outputs[0])
        self.v = S(self, sp.outputs[1])
        self._P = None

    def _in(self, sock, x):
        if isinstance(x, S):
            self.L.new(x.s, sock)
        elif isinstance(x, (tuple, list)):
            sock.default_value = tuple(float(c) for c in x)
        else:
            sock.default_value = float(x)

    def math(self, op, a, b=None, c=None, clamp=False):
        n = self.N.new("ShaderNodeMath")
        n.operation = op
        n.use_clamp = clamp
        for k, x in enumerate((a, b, c)):
            if x is not None:
                self._in(n.inputs[k], x)
        return S(self, n.outputs[0])

    def vmath(self, op, a, b=None, c=None, scale=None):
        n = self.N.new("ShaderNodeVectorMath")
        n.operation = op
        for k, x in enumerate((a, b, c)):
            if x is not None:
                self._in(n.inputs[k], x)
        if scale is not None:
            self._in(n.inputs[3], scale)
        if op in ("DOT_PRODUCT", "DISTANCE", "LENGTH"):
            return S(self, n.outputs["Value"])
        return S(self, n.outputs["Vector"], True)

    def vec(self, x, y, z):
        n = self.N.new("ShaderNodeCombineXYZ")
        for k, c in enumerate((x, y, z)):
            self._in(n.inputs[k], c)
        return S(self, n.outputs[0], True)

    def bin(self, op, a, b):
        if not _isvec(a) and not _isvec(b):
            return self.math(op, a, b)
        if op == "MULTIPLY" and not _isvec(a):
            return self.vmath("SCALE", b, scale=a)
        if op == "MULTIPLY" and not _isvec(b):
            return self.vmath("SCALE", a, scale=b)
        if op == "DIVIDE" and not _isvec(b):
            return self.vmath("SCALE", a, scale=self.math("DIVIDE", 1.0, b) if isinstance(b, S) else 1.0 / b)
        if not _isvec(a):
            a = self.vec(a, a, a) if isinstance(a, S) else (float(a),) * 3
        if not _isvec(b):
            b = self.vec(b, b, b) if isinstance(b, S) else (float(b),) * 3
        return self.vmath(op, a, b)

    def sep(self, v):
        key = v.s.as_pointer()
        if key not in self._sep:
            n = self.N.new("ShaderNodeSeparateXYZ")
            self.L.new(v.s, n.inputs[0])
            self._sep[key] = tuple(S(self, n.outputs[k]) for k in range(3))
        return self._sep[key]

    # scalar functions
    def sin(self, x):
        return self.math("SINE", x)

    def cos(self, x):
        return self.math("COSINE", x)

    def exp(self, x):
        return self.math("EXPONENT", x)

    def sqrt(self, x):
        return self.math("SQRT", x)

    def abs(self, x):
        return self.math("ABSOLUTE", x)

    def max(self, a, b):
        return self.math("MAXIMUM", a, b)

    def min(self, a, b):
        return self.math("MINIMUM", a, b)

    def gt(self, a, b):
        return self.math("GREATER_THAN", a, b)

    def sat(self, x):
        return self.math("ADD", x, 0.0, clamp=True)

    def gauss(self, x, w):
        """exp(-(x / w)^2)"""
        q = x / w
        return self.exp(-(q * q))

    def smooth(self, a, b, x):
        n = self.N.new("ShaderNodeMapRange")
        n.data_type = "FLOAT"
        n.interpolation_type = "SMOOTHSTEP"
        n.clamp = True
        self._in(n.inputs[0], x)
        self._in(n.inputs[1], a)
        self._in(n.inputs[2], b)
        n.inputs[3].default_value = 0.0
        n.inputs[4].default_value = 1.0
        return S(self, n.outputs["Result"])

    # vector functions
    def dot(self, a, b):
        return self.vmath("DOT_PRODUCT", a, b)

    def length(self, a):
        return self.vmath("LENGTH", a)

    def norm(self, a):
        return self.vmath("NORMALIZE", a)

    def vmul(self, a, b):
        return self.vmath("MULTIPLY", a, b)

    # textures
    def noise(self, p, scale=1.0, detail=4.0, rough=0.5, lac=2.0, dist=0.0, kind="FBM", w=None, offset=None,
              gain=None):
        n = self.N.new("ShaderNodeTexNoise")
        n.noise_dimensions = "4D" if w is not None else "3D"
        n.noise_type = kind
        n.normalize = True
        self._in(n.inputs["Vector"], p)
        if w is not None:
            self._in(n.inputs["W"], w)
        for k, x in (("Scale", scale), ("Detail", detail), ("Roughness", rough), ("Lacunarity", lac),
                     ("Distortion", dist), ("Offset", offset), ("Gain", gain)):
            if x is not None:
                self._in(n.inputs[k], x)
        return S(self, n.outputs["Factor"]), S(self, n.outputs["Color"], True)

    def voronoi(self, p, scale, feature="F1", rand=1.0, w=None):
        n = self.N.new("ShaderNodeTexVoronoi")
        n.voronoi_dimensions = "4D" if w is not None else "3D"
        n.feature = feature
        self._in(n.inputs["Vector"], p)
        if w is not None:
            self._in(n.inputs["W"], w)
        n.inputs["Scale"].default_value = scale
        n.inputs["Randomness"].default_value = rand
        r = Vor()
        r.dist = S(self, n.outputs["Distance"])          # in scaled (cell) units
        if feature != "DISTANCE_TO_EDGE":                 # (that mode has only the distance)
            r.col = S(self, n.outputs["Color"], True)     # per-cell random
            r.pos = S(self, n.outputs["Position"], True)  # feature point, input units
        return r

    def rotate(self, v, axis, angle):
        n = self.N.new("ShaderNodeVectorRotate")
        n.rotation_type = "AXIS_ANGLE"
        self._in(n.inputs["Vector"], v)
        self._in(n.inputs["Center"], (0.0, 0.0, 0.0))
        self._in(n.inputs["Axis"], axis)
        self._in(n.inputs["Angle"], angle)
        return S(self, n.outputs[0], True)

    @property
    def P(self):
        """Unit-sphere point of the equirect UV: lon = 2πu, lat = (v - ½)π (v runs bottom-up in
        Blender, so the PNG's top row is the north pole); P = (sin lon cos lat, sin lat, cos lon cos lat)
        — the same mapping as Godot's SphereMesh UVs."""
        if self._P is None:
            lon = self.u * TAU
            lat = (self.v - 0.5) * math.pi
            cl = self.cos(lat)
            self._P = self.vec(self.sin(lon) * cl, self.sin(lat), self.cos(lon) * cl)
        return self._P

    def torus(self, rx=1.0, ry=1.0, off=(0.0, 0.0, 0.0, 0.0)):
        """4D torus coordinates of the UV (tileable): (rx cos 2πu, rx sin 2πu, ry cos 2πv) and W."""
        a = self.u * TAU
        b = self.v * TAU
        vec = self.vec(self.cos(a) * rx + off[0], self.sin(a) * rx + off[1], self.cos(b) * ry + off[2])
        return vec, self.sin(b) * ry + off[3]

    # sphere helpers
    def warp(self, p, scale, amount, detail=3.0, seed=0):
        _, col = self.noise(p + _off(seed), scale, detail)
        return p + (col - 0.5) * amount

    def craters(self, p, scale, seed):
        """Distance (cell units) from P to the nearest 3D Voronoi feature point (continuous: a
        point off the sphere gives a smaller, shallower crater) and two per-cell randoms."""
        vo = self.voronoi(p + _off(seed), scale, "F1", 1.0)
        return vo.dist, vo.col.x, vo.col.y

    def stars(self, p, scale, seed):
        """Like craters, but to the feature point projected onto the sphere (every cell's point
        becomes a star of the same sharpness)."""
        o = _off(seed)
        vo = self.voronoi(p + o, scale, "F1", 1.0)
        c = self.norm(vo.pos - o)
        return self.length(p - c) * scale, vo.col.x, vo.col.y

    def swirl(self, p, scale, frac, strength, rad, seed):
        """Vortex layer: rotates P about the axes of a share `frac` of Voronoi feature points
        (cyclones and anticyclones), angle falling off with distance; also the storm mask."""
        o = _off(seed)
        vo = self.voronoi(p + o, scale, "F1", 0.5)
        c = self.norm(vo.pos - o)
        d = self.length(p - c) * scale
        act = self.smooth(1.0 - frac, 1.0 - frac + 0.03, vo.col.x)
        sgn = self.gt(vo.col.y, 0.5) * 2.0 - 1.0
        ang = self.gauss(d, rad) * act * sgn * strength
        return self.rotate(p, c, ang), self.gauss(d, rad * 0.42) * act


def _off(seed):
    r = np.random.default_rng(9000 + seed).uniform(-50.0, 50.0, 3)
    return (float(r[0]), float(r[1]), float(r[2]))


# ================================================================== bake
_OBJ = None


def _scene():
    global _OBJ
    if _OBJ is not None:
        return _OBJ
    C.reset()
    sc = bpy.context.scene
    sc.render.engine = "CYCLES"
    sc.cycles.device = "CPU"
    sc.cycles.seed = 0
    sc.render.bake.margin = 0
    bpy.ops.mesh.primitive_plane_add(size=1.0)
    _OBJ = C.active()
    _OBJ.data.materials.append(bpy.data.materials.new("SkyBake"))
    _OBJ.select_set(True)
    bpy.context.view_layer.objects.active = _OBJ
    return _OBJ


def bake(name, w, h, build, samples=2):
    """Bakes build(G) -> up to three float sockets into an (h, w, 3) array, top row first."""
    if CACHE is not None:
        f = CACHE / f"{name}_{w}x{h}.npy"
        if f.exists():
            return np.load(f)
    obj = _scene()
    bpy.context.scene.cycles.samples = samples
    mat = obj.data.materials[0]
    nt = mat.node_tree
    nt.nodes.clear()
    g = G(nt)
    chans = list(build(g))
    while len(chans) < 3:
        chans.append(0.0)
    comb = g.vec(*chans)
    em = nt.nodes.new("ShaderNodeEmission")
    nt.links.new(comb.s, em.inputs["Color"])
    em.inputs["Strength"].default_value = 1.0
    out = nt.nodes.new("ShaderNodeOutputMaterial")
    nt.links.new(em.outputs[0], out.inputs["Surface"])
    img = bpy.data.images.new("bake", w, h, alpha=False, float_buffer=True)
    img.colorspace_settings.name = "Non-Color"
    tex = nt.nodes.new("ShaderNodeTexImage")
    tex.image = img
    nt.nodes.active = tex
    t = time.time()
    bpy.ops.object.bake(type="EMIT", margin=0, use_clear=True)
    px = np.empty(w * h * 4, np.float32)
    img.pixels.foreach_get(px)
    bpy.data.images.remove(img)
    a = px.reshape(h, w, 4)[::-1, :, :3].copy()
    print(f"    bake {name} {w}x{h} {len(nt.nodes)} nodes {time.time() - t:.1f}s", flush=True)
    if CACHE is not None:
        CACHE.mkdir(parents=True, exist_ok=True)
        np.save(CACHE / f"{name}_{w}x{h}.npy", a)
    return a


# ================================================================== numpy helpers
def sm(a, b, x):
    t = np.clip((x - a) / (b - a), 0.0, 1.0)
    return t * t * (3.0 - 2.0 * t)


def hexc(h):
    h = h.lstrip("#")
    return np.array([int(h[k:k + 2], 16) / 255.0 for k in (0, 2, 4)], np.float32)


def mix(a, b, t):
    """a, b colours (3,) or (..., 3); t (...)."""
    t = np.asarray(t, np.float32)[..., None]
    return a + (b - a) * t


def ramp(x, stops):
    pos = np.array([s[0] for s in stops], np.float32)
    cols = np.array([hexc(s[1]) if isinstance(s[1], str) else s[1] for s in stops], np.float32)
    return np.stack([np.interp(x, pos, cols[:, k]) for k in range(3)], -1).astype(np.float32)


def norm01(x, lo=0.5, hi=99.5):
    a, b = np.percentile(x, [lo, hi])
    return np.clip((x - a) / max(b - a, 1e-6), 0.0, 1.0).astype(np.float32)


def area_w(h, w):
    lat = (0.5 - (np.arange(h) + 0.5) / h) * math.pi
    return np.repeat(np.cos(lat)[:, None], w, 1).astype(np.float32)


def equalize(x, wts=None):
    """Histogram equalisation (area-weighted): uniform values in 0..1."""
    flat = x.ravel()
    idx = np.argsort(flat, kind="stable")
    wv = np.ones_like(flat) if wts is None else wts.ravel()
    cw = np.cumsum(wv[idx])
    cw /= cw[-1]
    out = np.empty_like(flat)
    out[idx] = cw
    return out.reshape(x.shape).astype(np.float32)


def wquant(x, q, wts):
    flat = x.ravel()
    idx = np.argsort(flat, kind="stable")
    cw = np.cumsum(wts.ravel()[idx])
    cw /= cw[-1]
    return float(flat[idx][min(np.searchsorted(cw, q), flat.size - 1)])


def blur(x, sigma, wrap_y=False):
    """Gaussian blur; wraps horizontally (equirect / tileable), vertically only if wrap_y."""
    r = int(sigma * 3) + 1
    k = np.exp(-0.5 * (np.arange(-r, r + 1) / sigma) ** 2).astype(np.float32)
    k /= k.sum()
    out = np.zeros_like(x)
    for i, kv in enumerate(k):
        out += np.roll(x, i - r, axis=1) * kv
    x = out
    out = np.zeros_like(x)
    if wrap_y:
        for i, kv in enumerate(k):
            out += np.roll(x, i - r, axis=0) * kv
    else:
        pad = np.pad(x, ((r, r),) + ((0, 0),) * (x.ndim - 1), mode="edge")
        for i, kv in enumerate(k):
            out += pad[i:i + x.shape[0]] * kv
    return out


def sphere(w, h):
    """Per-pixel lon, lat (rad) and unit vectors P (h, w, 3) of an equirect map (top row = north)."""
    u = (np.arange(w, dtype=np.float32) + 0.5) / w
    vt = (np.arange(h, dtype=np.float32) + 0.5) / h
    lon, lat = np.meshgrid(u * TAU, (0.5 - vt) * math.pi)
    P = np.stack([np.sin(lon) * np.cos(lat), np.sin(lat), np.cos(lon) * np.cos(lat)], -1).astype(np.float32)
    return lon.astype(np.float32), lat.astype(np.float32), P


def dir_ll(lat_deg, lon_deg):
    la, lo = math.radians(lat_deg), math.radians(lon_deg)
    return np.array([math.sin(lo) * math.cos(la), math.sin(la), math.cos(lo) * math.cos(la)], np.float32)


def frame(c):
    """East and north unit vectors at the sphere point c."""
    east = np.cross(np.array([0.0, 1.0, 0.0], np.float32), c)
    if np.linalg.norm(east) < 1e-5:
        east = np.array([1.0, 0.0, 0.0], np.float32)
    east /= np.linalg.norm(east)
    return east, np.cross(c, east)


def local(P, c):
    """Angular distance (rad) from c, bearing (rad, from north toward east) and tangent x/y."""
    e, n = frame(c)
    cd = np.clip(P @ c, -1.0, 1.0)
    x = P @ e
    y = P @ n
    return np.arccos(cd), np.arctan2(x, y), x, y


def downsample(img, f=2):
    h, w = img.shape[:2]
    return img.reshape(h // f, f, w // f, f, *img.shape[2:]).mean(axis=(1, 3))


def save_png(path, img, dither=True):
    """8-bit PNG (gray / RGB / RGBA from the last axis), Paeth-filtered, with ±½ LSB dither."""
    a = np.asarray(img, np.float32)
    if a.ndim == 2:
        a = a[..., None]
    h, w, ch = a.shape
    if dither:
        a = a * 255.0 + np.random.default_rng(4242).uniform(-0.5, 0.5, a.shape).astype(np.float32)
    else:
        a = a * 255.0
    q = np.clip(np.round(a), 0, 255).astype(np.uint8)
    flat = q.reshape(h, w * ch).astype(np.int16)
    left = np.zeros_like(flat)
    left[:, ch:] = flat[:, :-ch]
    up = np.zeros_like(flat)
    up[1:] = flat[:-1]
    ul = np.zeros_like(flat)
    ul[1:, ch:] = flat[:-1, :-ch]
    p = left + up - ul
    pa, pb, pc = np.abs(p - left), np.abs(p - up), np.abs(p - ul)
    pred = np.where((pa <= pb) & (pa <= pc), left, np.where(pb <= pc, up, ul))
    filt = ((flat - pred) % 256).astype(np.uint8)
    raw = np.concatenate([np.full((h, 1), 4, np.uint8), filt], 1).tobytes()
    kind = {1: 0, 3: 2, 4: 6}[ch]

    def chunk(tag, data):
        return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF)

    png = (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, kind, 0, 0, 0))
           + chunk(b"IDAT", zlib.compress(raw, 9)) + chunk(b"IEND", b""))
    path = pathlib.Path(path)
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(png)
    write_import(path)
    print(f"  {path.relative_to(C.ROOT)}  {w}x{h}  {len(png) / 1048576:.2f} MB", flush=True)


def write_import(path, mipmaps=None, hq=None):
    """A Godot .import with VRAM compression (Godot fills in the rest on import). Panoramas: BPTC/
    ASTC high quality (smooth dark gradients), no mipmaps (always magnified); the rest: S3TC/ETC2
    with mipmaps."""
    name = path.name
    pano = name.startswith("pano_")
    mip = (not pano) if mipmaps is None else mipmaps
    high = pano if hq is None else hq
    imp = path.with_name(name + ".import")
    keep = ""
    if imp.exists():
        m = re.search(r'uid="([^"]+)"', imp.read_text())
        keep = f'uid="{m.group(1)}"\n' if m else ""
    imp.write_text(
        '[remap]\n\nimporter="texture"\ntype="CompressedTexture2D"\n' + keep + '\n[params]\n\n'
        'compress/mode=2\n'
        f'compress/high_quality={"true" if high else "false"}\n'
        'compress/lossy_quality=0.7\ncompress/uastc_level=0\ncompress/rdo_quality_loss=0.0\n'
        'compress/hdr_compression=1\ncompress/normal_map=0\ncompress/channel_pack=0\n'
        f'mipmaps/generate={"true" if mip else "false"}\nmipmaps/limit=-1\n'
        'roughness/mode=0\nroughness/src_normal=""\n'
        'process/channel_remap/red=0\nprocess/channel_remap/green=1\nprocess/channel_remap/blue=2\n'
        'process/channel_remap/alpha=3\nprocess/fix_alpha_border=false\nprocess/premult_alpha=false\n'
        'process/normal_map_invert_y=false\nprocess/hdr_as_srgb=false\nprocess/hdr_clamp_exposure=false\n'
        'process/size_limit=0\ndetect_3d/compress_to=0\n')


def to_unit(a):
    return np.clip(a, 0.0, 1.0)


# ================================================================== body maps: gas giants
BW, BH = 1024, 512

GIANTS = {
    # Jupiter-like: cream zones, rust and brown belts, a great red-orange spot, white ovals
    "giant_amber": dict(seed=11, zones=["#efe4c8", "#e6d3ac", "#f4ead6", "#dcc39a"],
                        belts=["#b9875a", "#a2633c", "#8c5634", "#c49464", "#7a4a30"],
                        alt="#c9b48c", polar="#9a8e86", oval="#f8f2e6", spot=(-22.0, 40.0, 11.0, 6.5),
                        spot_cols=("#a4442a", "#d77a4a", "#f2d0a8"), storms=0.16, big=0.12, hexagon=False,
                        width=(3.0, 9.0), glow=0.0),
    # ice giant: pale cyan and teal, a dark storm spot, a polar hexagon in the north
    "giant_azure": dict(seed=12, zones=["#cdeef2", "#bfe6ee", "#d8f2f2"], belts=["#8fd0dc", "#76bccd", "#9ad8e0"],
                        alt="#a8d8e8", polar="#5a96b4", oval="#eefcff", spot=(-18.0, 200.0, 7.0, 4.5),
                        spot_cols=("#1f4a6a", "#2c6488", "#bfe8f4"), storms=0.05, big=0.05, hexagon=True,
                        hex_col="#3f7fa6", width=(5.0, 14.0), glow=0.0),
    # storm world: violet, rose and peach, a pale-gold spot, many vortices
    "giant_rose": dict(seed=13, zones=["#f4d2ea", "#ecc0e4", "#ffe2cc", "#e8b8dc"],
                       belts=["#b066b4", "#8a3e9c", "#c07ac0", "#6a2a86", "#d48ab0"],
                       alt="#ffcfa8", polar="#6a4a9a", oval="#fff0fa", spot=(25.0, 120.0, 9.0, 5.5),
                       spot_cols=("#e8a850", "#ffd890", "#fff4dc"), storms=0.24, big=0.2, hexagon=False,
                       width=(3.0, 8.0), glow=0.0),
    # Saturn-like: soft gold bands, a hexagon at the north pole
    "giant_gold": dict(seed=14, zones=["#eee0b4", "#e8d6a4", "#f2e6c2"], belts=["#d4b884", "#c8a872", "#dcc496", "#b89666"],
                       alt="#e0cc98", polar="#8a8a92", oval="#fbf6e6", spot=None, spot_cols=None, storms=0.06,
                       big=0.04, hexagon=True, hex_col="#7c8ea0", width=(4.0, 12.0), glow=0.0),
    # the dark giant over Nyx: near-black indigo bands, storms glowing faintly (lightning)
    "giant_dusk": dict(seed=15, zones=["#2a2040", "#33284a", "#241a36"], belts=["#120c1c", "#1a1028", "#0e0a16", "#221432"],
                       alt="#3a2a54", polar="#18122a", oval="#5a3a7a", spot=(-30.0, 300.0, 8.0, 5.0),
                       spot_cols=("#140a20", "#3a1c4c", "#6a3a8a"), storms=0.2, big=0.12, hexagon=False,
                       width=(4.0, 11.0), glow=1.0),
    # hot giant: ember reds and coal belts, the hottest bands glow on the night side
    "giant_ember": dict(seed=16, zones=["#e88a4a", "#f0a060", "#d87038"], belts=["#6a2214", "#882e18", "#4a160e", "#a4401e"],
                        alt="#ffc070", polar="#3a1a14", oval="#ffe0a0", spot=(12.0, 80.0, 8.0, 5.0),
                        spot_cols=("#ffd070", "#ff9a40", "#fff0c0"), storms=0.12, big=0.1, hexagon=False,
                        width=(3.0, 9.0), glow=0.6),
}


def bake_giant(name, cfg):
    s = cfg["seed"]
    lat_s, lon_s, a_s, b_s = cfg["spot"] if cfg["spot"] else (0.0, 0.0, 1.0, 1.0)
    c = dir_ll(lat_s, lon_s)
    east, north = frame(c)
    a_r, b_r = math.radians(a_s), math.radians(b_s)

    def build(g):
        p = g.P
        p, m1 = g.swirl(p, 3.0, cfg["big"], 2.6, 0.26, s * 10 + 1)
        p, m2 = g.swirl(p, 8.0, cfg["storms"], 2.8, 0.22, s * 10 + 2)
        if cfg["spot"]:
            dx = g.dot(p, tuple(east))
            dy = g.dot(p, tuple(north))
            e = g.gauss(dx, a_r * 0.95) * g.gauss(dy, b_r * 0.95) * g.smooth(0.5, 0.8, g.dot(p, tuple(c)))
            p = g.rotate(p, tuple(c), e * 5.5)
        if cfg["hexagon"]:
            pole = g.smooth(0.86, 1.0, p.y)
            p = g.rotate(p, (0.0, 1.0, 0.0), pole * pole * 7.0)
        t1, _ = g.noise(g.vmul(p, (2.4, 15.0, 2.4)) + _off(s + 3), 1.0, 5.0, 0.55)
        t2, _ = g.noise(g.vmul(p, (6.0, 48.0, 6.0)) + _off(s + 4), 1.0, 4.0, 0.5)
        yb = p.y + (t1 - 0.5) * 0.09 + (t2 - 0.5) * 0.025
        streak, _ = g.noise(g.vmul(p, (5.0, 30.0, 5.0)) + _off(s + 5), 1.0, 7.0, 0.6)
        hue, _ = g.noise(g.vmul(p, (1.4, 6.0, 1.4)) + _off(s + 6), 1.0, 3.0, 0.5)
        return (yb + 1.0) * 0.5, streak, hue

    A = bake(f"{name}_a", BW, BH, build, samples=3)

    def build_b(g):
        p = g.P
        p2, m1 = g.swirl(p, 3.0, cfg["big"], 2.6, 0.26, s * 10 + 1)
        _, m2 = g.swirl(p2, 8.0, cfg["storms"], 2.8, 0.22, s * 10 + 2)
        edge, _ = g.noise(p + _off(s + 7), 9.0, 5.0, 0.55)
        big, _ = g.noise(p + _off(s + 8), 2.5, 3.0, 0.5)
        return g.max(m1 * 0.7, m2), edge, big

    B = bake(f"{name}_b", BW, BH, build_b, samples=3)
    lon, lat, P = sphere(BW, BH)
    rng = np.random.default_rng(cfg["seed"])
    # band layout in latitude: zones and belts of random widths, colours jittered
    lut_x = np.linspace(-90.0, 90.0, 1801, dtype=np.float32)
    lut = np.zeros((lut_x.size, 3), np.float32)
    edge = -90.0
    zone = bool(rng.integers(0, 2))
    while edge < 90.0:
        wdt = rng.uniform(*cfg["width"]) * (0.7 if abs(edge) > 55 else 1.0)
        pal = cfg["zones"] if zone else cfg["belts"]
        col = hexc(pal[rng.integers(0, len(pal))]) * rng.uniform(0.92, 1.06)
        sel = (lut_x >= edge) & (lut_x < edge + wdt)
        lut[sel] = col
        edge += wdt
        zone = not zone
    k = np.exp(-0.5 * (np.arange(-12, 13) / 4.0) ** 2)
    k /= k.sum()
    lut = np.stack([np.convolve(np.pad(lut[:, c], 12, mode="edge"), k, mode="valid") for c in range(3)], -1)
    yb = np.clip(A[..., 0] * 2.0 - 1.0, -1.0, 1.0)
    phib = np.degrees(np.arcsin(yb))
    col = np.stack([np.interp(phib, lut_x, lut[:, c]) for c in range(3)], -1).astype(np.float32)
    streak = norm01(A[..., 1])
    hue = norm01(A[..., 2])
    col *= (0.88 + 0.22 * streak)[..., None]
    col = mix(col, hexc(cfg["alt"]), sm(0.62, 0.9, hue) * 0.35)
    alat = np.abs(np.degrees(lat))
    col = mix(col, hexc(cfg["polar"]) * (0.85 + 0.3 * streak[..., None]), sm(58.0, 84.0, alat) * 0.7)
    storm = np.clip(B[..., 0], 0.0, 1.0)
    col = mix(col, hexc(cfg["oval"]), sm(0.25, 0.75, storm) * 0.85)
    glow = np.zeros(lat.shape, np.float32)
    if cfg["spot"]:
        lat_s, lon_s, a_s, b_s = cfg["spot"]
        _, _, x, y = local(P, dir_ll(lat_s, lon_s))
        front = (P @ dir_ll(lat_s, lon_s)) > 0.0
        e = np.sqrt((x / math.radians(a_s)) ** 2 + (y / math.radians(b_s)) ** 2)
        e = np.where(front, e, 9.0)
        dark, mid, pale = (hexc(h) for h in cfg["spot_cols"])
        sc = mix(mix(dark, mid, sm(0.2, 0.8, streak)), pale, sm(0.55, 1.0, e) * 0.5)
        inner = 1.0 - sm(0.72, 1.0, e)
        col = mix(col, sc, inner * 0.95)
        col = mix(col, pale, np.exp(-((e - 1.08) / 0.13) ** 2) * 0.55)
        glow = np.maximum(glow, inner * 0.6)
    if cfg["hexagon"]:
        colat = 90.0 - np.degrees(lat)
        ang = np.degrees(lon) + (B[..., 1] - 0.5) * 6.0
        sect = np.mod(ang + 12.0, 60.0) - 30.0
        hexr = colat * math.cos(math.radians(30.0)) / np.cos(np.radians(sect)) + (B[..., 1] - 0.5) * 1.2
        band = np.exp(-((hexr - 13.5) / 1.1) ** 2)
        inside = sm(14.5, 12.5, hexr)
        col = mix(col, hexc(cfg["polar"]) * (0.8 + 0.4 * streak[..., None]), inside * 0.55)
        col = mix(col, hexc(cfg["hex_col"]), band * 0.75)
    if cfg["glow"] > 0.0:
        lum = col @ np.array([0.3, 0.5, 0.2], np.float32)
        glow = np.maximum(glow, sm(0.25, 0.75, storm)) if name == "giant_dusk" else np.maximum(glow * 0.6, sm(0.62, 0.88, lum) * 0.8)
        alpha = np.clip(glow * cfg["glow"], 0.0, 1.0)
    else:
        alpha = np.clip(0.5 + (streak - 0.5) * 0.35, 0.0, 1.0)   # gentle relief along the streaks
    save_png(SKY / f"body_{name}.png", np.dstack([to_unit(col), alpha]))


# ================================================================== body maps: moons
MOONS = {
    # Luna-like: grey highlands, dark maria, bright young craters with rays
    "moon_grey": dict(seed=21, high=["#8e8c88", "#b4b0aa", "#cfcac2"], mare=["#4a4a4c", "#5c5a58"], mare_amt=0.32,
                      fresh="#ece8e0", rays=3, density=(0.55, 0.7, 0.8, 0.85, 0.9)),
    # dusty tan moon (Mnemosyne's tide-raiser): ochre plains, umber basins
    "moon_tan": dict(seed=22, high=["#a08a6a", "#c4ae88", "#dcc8a2"], mare=["#6e5a44", "#7e6a50"], mare_amt=0.26,
                     fresh="#f2e4c8", rays=2, density=(0.5, 0.65, 0.75, 0.8, 0.85)),
    # rust moon: red-brown, a canyon system, dark albedo streaks, a frost cap
    "moon_rust": dict(seed=23, high=["#9a5a3a", "#b8704a", "#cc8a5e"], mare=["#5a3426", "#6e4030"], mare_amt=0.22,
                      fresh="#e8b890", rays=1, density=(0.35, 0.5, 0.6, 0.7, 0.8), canyon=True, cap="#efe6e2"),
}


def crater_fields(name, seed, scales):
    out = []
    for k in range(0, len(scales), 1):
        sc = scales[k]
        f = bake(f"{name}_cr{k}", BW, BH, lambda g, sc=sc, k=k: g.craters(g.P, sc, seed * 10 + k), samples=3)
        out.append((sc, f))
    return out


def crater_height(fields, density, rng):
    """Sum of crater profiles: bowl, raised rim, ejecta falloff, central peaks on big ones."""
    H = None
    fresh = None
    for k, (sc, f) in enumerate(fields):
        d, r1, r2 = f[..., 0], f[..., 1], f[..., 2]
        R = 0.2 + 0.28 * r1
        x = d / R
        on = (r2 < density[k]).astype(np.float32)
        amp = (R / sc) * 3.2
        prof = np.where(x < 1.0, (x * x - 1.0) * 0.85, 0.0)
        prof += 0.32 * np.exp(-((x - 1.0) / 0.16) ** 2)
        prof += np.where(x > 1.0, 0.1 * np.exp(-(x - 1.0) * 3.5), 0.0)
        if k < 2:
            prof += 0.3 * np.exp(-(x / 0.16) ** 2)
        h = prof * amp * on
        H = h if H is None else H + h
        fr = on * (r2 < density[k] * 0.12) * np.exp(-np.maximum(x - 1.0, 0.0) * 1.6)
        fresh = fr if fresh is None else np.maximum(fresh, fr)
    return H, fresh


def ray_systems(P, n, rng, grain):
    """Bright ray systems around `n` young craters: thin streaks fanning out, fading with distance."""
    out = np.zeros(P.shape[:2], np.float32)
    for _ in range(n):
        c = dir_ll(rng.uniform(-50, 50), rng.uniform(0, 360))
        dist, bear, _, _ = local(P, c)
        R = math.radians(rng.uniform(1.0, 2.2))
        rays = np.zeros_like(dist)
        for _ in range(34):
            a = rng.uniform(-math.pi, math.pi)
            wdt = rng.uniform(0.012, 0.05)
            L = math.radians(rng.uniform(10.0, 55.0))
            db = np.angle(np.exp(1j * (bear - a)))
            rays += rng.uniform(0.4, 1.0) * np.exp(-(db / wdt) ** 2) * np.exp(-dist / L)
        halo = np.exp(-np.maximum(dist - R, 0.0) / (R * 1.6))
        out += (np.clip(rays, 0, 1.2) * (0.6 + 0.8 * grain) + halo * 0.9) * sm(R * 0.7, R * 1.3, dist) * (dist < 2.0)
    return np.clip(out, 0.0, 1.0)


def bake_moon(name, cfg):
    s = cfg["seed"]
    scales = (3.0, 6.5, 13.0, 26.0, 52.0)
    fields = crater_fields(name, s, scales)

    def build(g):
        p = g.P
        mare, _ = g.noise(g.warp(p, 1.1, 0.7, 2.0, s + 1) + _off(s + 2), 1.3, 2.0, 0.45)
        hi, _ = g.noise(p + _off(s + 3), 5.0, 8.0, 0.6)
        grain, _ = g.noise(p + _off(s + 4), 40.0, 6.0, 0.6)
        return mare, hi, grain

    N = bake(f"{name}_n", BW, BH, build, samples=2)
    lon, lat, P = sphere(BW, BH)
    rng = np.random.default_rng(s)
    H, fresh = crater_height(fields, cfg["density"], rng)
    mare = sm(1.0 - cfg["mare_amt"] - 0.1, 1.0 - cfg["mare_amt"] + 0.03, equalize(N[..., 0], area_w(BH, BW)))
    mare = blur(mare, 2.5)
    hi = norm01(N[..., 1])
    grain = norm01(N[..., 2])
    H = H * (1.0 - mare * 0.55) - mare * 0.06 + (hi - 0.5) * 0.05 + (grain - 0.5) * 0.012
    col = ramp(hi, [(0.0, cfg["high"][0]), (0.55, cfg["high"][1]), (1.0, cfg["high"][2])])
    col = mix(col, ramp(grain, [(0.0, cfg["mare"][0]), (1.0, cfg["mare"][1])]), mare * 0.92)
    col *= (0.9 + 0.2 * grain)[..., None]
    rays = ray_systems(P, cfg["rays"], rng, grain)
    col = mix(col, hexc(cfg["fresh"]), np.clip(rays * 0.75 + fresh * 0.5, 0.0, 1.0))
    if cfg.get("canyon"):
        def build_c(g):
            p = g.warp(g.P, 2.0, 0.35, 3.0, s + 9)
            vo = g.voronoi(p + _off(s + 10), 2.2, "DISTANCE_TO_EDGE", 1.0)
            mask, _ = g.noise(g.P + _off(s + 11), 1.2, 2.0, 0.5)
            return vo.dist, mask
        Cn = bake(f"{name}_canyon", BW, BH, build_c, samples=3)
        on = sm(0.52, 0.6, Cn[..., 1]) * (np.abs(np.degrees(lat)) < 40)
        can = np.exp(-(Cn[..., 0] / 0.05) ** 2) * on
        H -= can * 0.12
        col = mix(col, hexc(cfg["mare"][0]) * 0.8, can * 0.8)
    if cfg.get("cap"):
        capm = sm(68.0, 76.0, np.degrees(lat) + (grain - 0.5) * 6.0)
        col = mix(col, hexc(cfg["cap"]), capm * 0.9)
    alpha = norm01(H, 0.2, 99.8)
    save_png(SKY / f"body_{name}.png", np.dstack([to_unit(col), alpha]))


def bake_ice(name, blue):
    """Europa-like ice (reddish-brown double-ridge lineae, chaos terrain) or, `blue`, a frost moon
    with blue fractures and four tiger stripes around the south pole."""
    s = 31 if not blue else 32

    def build(g):
        p = g.warp(g.P, 1.2, 0.55, 3.0, s + 1)
        v1 = g.voronoi(p + _off(s + 2), 2.6, "DISTANCE_TO_EDGE", 1.0)
        p2 = g.warp(g.P, 3.0, 0.22, 3.0, s + 3)
        v2 = g.voronoi(p2 + _off(s + 4), 7.0, "DISTANCE_TO_EDGE", 1.0)
        p3 = g.warp(g.P, 6.0, 0.08, 2.0, s + 5)
        v3 = g.voronoi(p3 + _off(s + 6), 16.0, "DISTANCE_TO_EDGE", 1.0)
        return v1.dist, v2.dist, v3.dist

    E = bake(f"{name}_e", BW, BH, build, samples=4)

    def build2(g):
        p = g.P
        m1, _ = g.noise(p + _off(s + 7), 1.4, 2.0, 0.5)
        m2, _ = g.noise(p + _off(s + 8), 3.0, 2.0, 0.5)
        chaos, _ = g.noise(g.warp(p, 2.0, 0.3, 2.0, s + 9) + _off(s + 10), 2.4, 3.0, 0.5)
        return m1, m2, chaos

    M = bake(f"{name}_m", BW, BH, build2, samples=2)

    def build3(g):
        mott, _ = g.noise(g.P + _off(s + 11), 6.0, 7.0, 0.62)
        grain, _ = g.noise(g.P + _off(s + 12), 45.0, 5.0, 0.6)
        return mott, grain

    T = bake(f"{name}_t", BW, BH, build3, samples=2)
    lon, lat, P = sphere(BW, BH)
    rng = np.random.default_rng(s)
    mott = norm01(T[..., 0])
    grain = norm01(T[..., 1])
    if blue:
        base = ramp(mott, [(0.0, "#c9dcea"), (0.5, "#e2eef6"), (1.0, "#f6fbff")])
        line_c, chaos_c = hexc("#4f8fc4"), hexc("#a8c8e0")
    else:
        base = ramp(mott, [(0.0, "#cdbf9f"), (0.5, "#e6dcc6"), (1.0, "#f4efe4")])
        line_c, chaos_c = hexc("#9a5634"), hexc("#b98c66")
    H = (mott - 0.5) * 0.06
    col = base * (0.94 + 0.12 * grain)[..., None]
    for k, (wd, mk, amt) in enumerate(((0.045, M[..., 0], 0.9), (0.04, M[..., 1], 0.75), (0.035, None, 0.4))):
        e = E[..., k]
        on = sm(0.4, 0.55, mk) if mk is not None else 1.0
        ridge = np.exp(-(e / wd) ** 2) * on
        core = np.exp(-(e / (wd * 0.3)) ** 2) * on
        col = mix(col, line_c, ridge * amt * 0.8)
        col = mix(col, base * 1.05, core * 0.6)
        H += ridge * 0.25 * amt - core * 0.08
    chaos = sm(0.62, 0.72, norm01(M[..., 2]))
    col = mix(col, chaos_c * (0.85 + 0.3 * grain[..., None]), chaos * 0.7)
    H += chaos * (grain - 0.5) * 0.2
    if blue:
        dist, bear, x, y = local(P, np.array([0.0, -1.0, 0.0], np.float32))
        stripes = np.zeros_like(dist)
        for k in range(4):
            off = math.radians(-9.0 + k * 6.0)
            along = x * math.cos(0.5) + y * math.sin(0.5)
            across = -x * math.sin(0.5) + y * math.cos(0.5) - off - 0.25 * along ** 2
            stripes += np.exp(-(across / 0.012) ** 2) * sm(0.32, 0.22, np.abs(along)) * (dist < 0.6)
        col = mix(col, hexc("#2f78b8"), np.clip(stripes, 0, 1) * 0.9)
        H += stripes * 0.3
    rays = ray_systems(P, 1, rng, grain)
    col = mix(col, np.array([1.0, 1.0, 1.0], np.float32), rays * 0.5)
    save_png(SKY / f"body_{name}.png", np.dstack([to_unit(col), norm01(H, 0.2, 99.8)]))


def bake_lava_moon():
    """Io-like: sulphur plains in yellow, orange, white and olive; black paterae with glowing lava
    lakes and fissures (alpha = glow), red plume rings around the active vents, dark flows."""
    s = 41

    def build(g):
        p = g.P
        a, _ = g.noise(g.warp(p, 2.0, 0.4, 2.0, s + 1) + _off(s + 2), 2.4, 6.0, 0.55)
        b, _ = g.noise(p + _off(s + 3), 4.5, 5.0, 0.55)
        fine, _ = g.noise(p + _off(s + 4), 30.0, 5.0, 0.6)
        return a, b, fine

    A = bake("moon_lava_a", BW, BH, build, samples=2)
    pat = bake("moon_lava_p", BW, BH, lambda g: g.craters(g.warp(g.P, 5.0, 0.07, 3.0, s + 5), 4.0, s + 6), samples=3)

    def build_f(g):
        p = g.P
        fl, _ = g.noise(p + _off(s + 7), 7.0, 6.0, 0.6, kind="RIDGED_MULTIFRACTAL", offset=1.0, gain=2.0)
        ring, _ = g.noise(p + _off(s + 8), 12.0, 3.0, 0.5)
        vo = g.voronoi(g.warp(p, 3.0, 0.1, 2.0, s + 9) + _off(s + 10), 9.0, "DISTANCE_TO_EDGE", 1.0)
        return fl, ring, vo.dist

    F = bake("moon_lava_f", BW, BH, build_f, samples=3)
    a, b, fine = norm01(A[..., 0]), norm01(A[..., 1]), norm01(A[..., 2])
    col = ramp(a, [(0.0, "#c8b860"), (0.25, "#e8d070"), (0.5, "#f2e6a8"), (0.7, "#e0a850"), (0.85, "#f6f0dc"), (1.0, "#d88a3c")])
    col = mix(col, hexc("#b86a34"), sm(0.6, 0.85, b) * 0.6)
    col *= (0.9 + 0.2 * fine)[..., None]
    d, r1, r2 = pat[..., 0], pat[..., 1], pat[..., 2]
    R = 0.16 + 0.22 * r1
    x = d / R + (b - 0.5) * 0.5
    on = (r2 < 0.3).astype(np.float32)
    floor = (1.0 - sm(0.8, 1.05, x)) * on
    ring = np.exp(-((x - 3.2 - fine * 0.6) / 0.9) ** 2) * on * (r1 > 0.55)
    col = mix(col, hexc("#c0502e"), ring * 0.45)
    flows = sm(0.55, 0.9, norm01(F[..., 0])) * np.exp(-np.maximum(x - 1.0, 0) * 1.3) * on
    col = mix(col, hexc("#3a2a20"), flows * 0.55)
    col = mix(col, hexc("#1c1210") * (0.8 + 0.4 * fine[..., None]), floor)
    lake = floor * (r2 < 0.12) * sm(0.85, 0.4, x)
    rim = np.exp(-((x - 0.92) / 0.07) ** 2) * on * (r2 < 0.2) * sm(0.4, 0.6, fine)
    fiss = np.exp(-(F[..., 2] / 0.03) ** 2) * floor
    glow = np.clip(lake * (0.6 + 0.6 * fine) + rim * 0.8 + fiss * 0.7, 0.0, 1.0)
    col = mix(col, hexc("#ff7a2a"), glow * 0.85)
    save_png(SKY / "body_moon_lava.png", np.dstack([to_unit(col), glow]))


def bake_shattered():
    """Meteora's broken moon: grey-brown cratered plates split by deep chasms that glow faintly
    (alpha = glow), the plates tilted to different brightness."""
    s = 51
    fields = crater_fields("moon_shattered", s, (4.0, 9.0, 20.0, 44.0))

    def build(g):
        p = g.warp(g.P, 1.5, 0.3, 3.0, s + 1)
        vo = g.voronoi(p + _off(s + 2), 1.8, "DISTANCE_TO_EDGE", 1.0)
        v2 = g.voronoi(g.warp(g.P, 4.0, 0.08, 2.0, s + 3) + _off(s + 4), 5.0, "DISTANCE_TO_EDGE", 1.0)
        id_ = g.voronoi(p + _off(s + 2), 1.8, "F1", 1.0).col.x
        return vo.dist, v2.dist, id_

    E = bake("moon_shattered_e", BW, BH, build, samples=4)

    def build_n(g):
        hi, _ = g.noise(g.P + _off(s + 5), 4.0, 7.0, 0.6)
        grain, _ = g.noise(g.P + _off(s + 6), 40.0, 5.0, 0.6)
        return hi, grain

    N = bake("moon_shattered_n", BW, BH, build_n, samples=2)
    lon, lat, P = sphere(BW, BH)
    rng = np.random.default_rng(s)
    H, fresh = crater_height(fields, (0.6, 0.75, 0.85, 0.9), rng)
    hi, grain = norm01(N[..., 0]), norm01(N[..., 1])
    col = ramp(hi, [(0.0, "#5e5650"), (0.5, "#857a70"), (1.0, "#a89a8c")])
    col *= (0.8 + 0.35 * E[..., 2])[..., None] * (0.9 + 0.2 * grain)[..., None]
    col = mix(col, hexc("#cfc4b4"), fresh * 0.5)
    big = np.exp(-(E[..., 0] / 0.07) ** 2)
    small = np.exp(-(E[..., 1] / 0.05) ** 2) * sm(0.45, 0.6, hi)
    chasm = np.clip(big + small * 0.6, 0.0, 1.0)
    col = mix(col, hexc("#140e0c"), chasm * 0.92)
    glow = np.clip(np.exp(-(E[..., 0] / 0.025) ** 2) * (0.5 + 0.7 * grain) + np.exp(-(E[..., 1] / 0.015) ** 2) * 0.3 * sm(0.45, 0.6, hi), 0, 1)
    col = mix(col, hexc("#ff8a3a"), glow * 0.7)
    save_png(SKY / "body_moon_shattered.png", np.dstack([to_unit(col), glow]))


def bake_lattice():
    """The Architect body: dark metal plates in a lon/lat lattice, panel seams, lit windows,
    glowing grid lines and nodes (alpha = glow; the shader tints it with the body colour)."""
    s = 61

    def build(g):
        p = g.P
        plate, _ = g.noise(p + _off(s + 1), 6.0, 6.0, 0.6)
        vo = g.voronoi(p + _off(s + 2), 34.0, "DISTANCE_TO_EDGE", 0.6)
        fine, _ = g.noise(p + _off(s + 3), 60.0, 4.0, 0.6)
        return plate, vo.dist, fine

    T = bake("lattice_t", BW, BH, build, samples=4)
    lon, lat, P = sphere(BW, BH)
    nlon, nlat = 16, 8
    gu = lon / TAU * nlon
    gv = (lat / math.pi + 0.5) * nlat
    du = np.abs(np.mod(gu, 1.0) - 0.5)
    dv = np.abs(np.mod(gv, 1.0) - 0.5)
    wu = 0.035 / np.maximum(np.cos(lat), 0.15)   # lines keep their width toward the poles
    polar = np.abs(np.degrees(lat)) > 67.5             # the caps are single plates, no meridians
    line = np.maximum(np.where(polar, 0.0, sm(0.5 - wu, 0.5, du)), sm(0.47, 0.5, dv))
    node = np.where(polar, 0.0, sm(0.5 - wu * 2.4, 0.5, du) * sm(0.43, 0.5, dv))
    node = np.maximum(node, sm(4.0, 1.5, 90.0 - np.abs(np.degrees(lat))))
    cu = np.floor(gu).astype(np.int64)
    cv = np.floor(gv).astype(np.int64)
    h = ((cu * 73856093) ^ (cv * 19349663)) % 1000 / 1000.0
    plate = norm01(T[..., 0])
    seam = np.exp(-(T[..., 1] / 0.05) ** 2)
    fine = norm01(T[..., 2])
    col = ramp(h * 0.6 + plate * 0.4, [(0.0, "#16121f"), (0.5, "#241e33"), (1.0, "#383048")])
    col *= (0.85 + 0.25 * fine)[..., None]
    col = mix(col, hexc("#0c0a12"), seam * 0.7)
    # windows: small lit squares in a few panels of some plates
    fu = np.mod(gu * 6.0, 1.0)
    fv = np.mod(gv * 6.0, 1.0)
    wid = ((np.floor(gu * 6.0).astype(np.int64) * 2654435761) ^ (np.floor(gv * 6.0).astype(np.int64) * 40503)) % 997 / 997.0
    win = (wid > 0.86) * sm(0.32, 0.26, np.abs(fu - 0.5)) * sm(0.32, 0.26, np.abs(fv - 0.5)) * (h > 0.35)
    glow = np.clip(line * 0.85 + node * 1.0 + win * 0.7, 0.0, 1.0)
    col = mix(col, hexc("#cbbcff"), glow * 0.55)
    save_png(SKY / "body_lattice.png", np.dstack([to_unit(col), glow]))


# ================================================================== rings
def bake_rings():
    """Four ring styles in a 1024×16 strip (4 rows each): icy (bright B ring, a Cassini-like
    division, A ring with a narrow gap, a thin outer ringlet), dusty (wide, faint, reddish),
    debris (clumpy, irregular gaps) and crystal (sharp violet-blue ringlets)."""
    RW = 1024

    def build(g):
        x = g.u
        p = g.vec(x * 60.0, 0.3, 0.7)
        a, _ = g.noise(p, 1.0, 6.0, 0.6)
        b, _ = g.noise(g.vec(x * 260.0, 4.1, 2.2), 1.0, 4.0, 0.6)
        c, _ = g.noise(g.vec(x * 14.0, 8.3, 5.1), 1.0, 3.0, 0.5)
        return a, b, c

    F = bake("rings_f", RW, 4, build, samples=4)[0]
    x = (np.arange(RW) + 0.5) / RW
    a, b, c = norm01(F[:, 0]), norm01(F[:, 1]), norm01(F[:, 2])
    styles = []
    # icy
    op = 0.18 * sm(0.0, 0.08, x) * (1 - sm(0.24, 0.27, x))
    op += (0.75 + 0.2 * a) * sm(0.27, 0.3, x) * (1 - sm(0.58, 0.6, x))
    op += (0.55 + 0.25 * a) * sm(0.66, 0.68, x) * (1 - sm(0.9, 0.92, x))
    op *= 1.0 - np.exp(-((x - 0.84) / 0.006) ** 2)
    op += 0.6 * np.exp(-((x - 0.965) / 0.006) ** 2)
    op *= 0.75 + 0.25 * b
    col = ramp(x, [(0.0, "#a8a090"), (0.3, "#ece2cc"), (0.6, "#e0d4bc"), (0.7, "#d4cab8"), (1.0, "#c8c0b4")])
    styles.append((col * (0.9 + 0.2 * b)[:, None], op))
    # dusty
    op = (0.3 + 0.25 * a) * sm(0.0, 0.3, x) * (1 - sm(0.7, 1.0, x)) * (0.7 + 0.3 * b)
    col = ramp(x, [(0.0, "#c88a6a"), (0.5, "#d8a888"), (1.0, "#b8907a")])
    styles.append((col, op))
    # debris
    op = (0.25 + 0.65 * sm(0.4, 0.75, a)) * (0.5 + 0.5 * sm(0.3, 0.6, c)) * sm(0.0, 0.06, x) * (1 - sm(0.92, 1.0, x))
    op *= 0.6 + 0.4 * b
    col = ramp(b, [(0.0, "#5a5048"), (0.5, "#8a7c6c"), (1.0, "#b0a08a")])
    styles.append((col, op))
    # crystal
    op = np.zeros_like(x)
    rng = np.random.default_rng(71)
    for _ in range(9):
        r0 = rng.uniform(0.05, 0.95)
        op += rng.uniform(0.4, 0.95) * np.exp(-((x - r0) / rng.uniform(0.004, 0.02)) ** 2)
    op = np.clip(op + 0.1 * a * sm(0.1, 0.3, x) * (1 - sm(0.8, 0.95, x)), 0, 1)
    col = ramp(x, [(0.0, "#a5b4fc"), (0.5, "#d8ccff"), (1.0, "#93c5fd")])
    styles.append((col, op))
    img = np.zeros((16, RW, 4), np.float32)
    for k, (col, op) in enumerate(styles):
        img[k * 4:(k + 1) * 4, :, :3] = to_unit(col)[None]
        img[k * 4:(k + 1) * 4, :, 3] = np.clip(op, 0, 1)[None]
    save_png(SKY / "rings.png", img, dither=False)


# ================================================================== night-sky panoramas
PW, PH = 2048, 1024

PANOS = {
    # Boreas (home): cool — magenta and violet emission, teal and blue reflection nebulae
    "boreas": dict(seed=101, bg="#04050c", core_lon=40.0, mw=("#aebcff", "#fff0d8"), mw_amt=0.34,
                   nebulae=[(18, 120, 26, "#ff4fa8", "#8b5cf6", "#ffc0e8", 0.9), (-34, 250, 22, "#2dd4bf", "#3b82f6", "#a5f3fc", 0.8),
                            (52, 10, 16, "#67e8f9", "#a78bfa", "#e0f2fe", 0.6), (-8, 62, 12, "#fb7185", "#c084fc", "#ffe4e6", 0.7),
                            (6, 300, 18, "#818cf8", "#22d3ee", "#e0e7ff", 0.55)],
                   galaxies=[(38, 200, 6.5, 62, 30, "s"), (-48, 60, 3.0, 20, 80, "s"), (64, 300, 2.2, 75, 10, "s"),
                             (-62, 160, 1.8, 40, 120, "e"), (28, 330, 1.4, 0, 0, "s"), (-20, 340, 1.2, 50, 45, "e")],
                   globular=[(30, 70, 0.9), (-44, 180, 1.1), (12, 230, 0.7)], open=[(-12, 100, 2.2), (40, 280, 1.8)]),
    # Corvus: warm — red H-alpha clouds, amber dust, a blue reflection nebula, heavy dust lanes
    "corvus": dict(seed=102, bg="#07050a", core_lon=200.0, mw=("#d8c8ff", "#ffd8a0"), mw_amt=0.4,
                   nebulae=[(14, 200, 30, "#ff5a3a", "#f59e0b", "#ffd08a", 1.0), (-40, 90, 20, "#fbbf24", "#ea580c", "#fff1c1", 0.75),
                            (32, 320, 18, "#60a5fa", "#93c5fd", "#e0f2fe", 0.65), (-14, 260, 14, "#f43f5e", "#a855f7", "#fecdd3", 0.7),
                            (58, 140, 12, "#fb923c", "#facc15", "#fef3c7", 0.5)],
                   galaxies=[(-36, 30, 7.0, 70, 125, "s"), (50, 240, 2.6, 30, 60, "s"), (-60, 300, 2.0, 0, 0, "e"),
                             (24, 100, 1.6, 80, 20, "s"), (66, 20, 1.4, 45, 150, "s"), (-22, 150, 1.2, 10, 0, "e")],
                   globular=[(-30, 230, 1.0), (40, 40, 0.8), (-8, 120, 0.7)], open=[(20, 300, 2.0), (-50, 200, 2.4)]),
    # Lyra: deep crimson and violet emission, teal shocks, a thick dark nebula, a faint galaxy band
    "lyra": dict(seed=103, bg="#05030a", core_lon=320.0, mw=("#c0b0ff", "#ffc8d8"), mw_amt=0.26,
                 nebulae=[(4, 150, 34, "#be185d", "#7c3aed", "#f9a8d4", 1.0), (-30, 300, 24, "#14b8a6", "#0e7490", "#99f6e4", 0.8),
                          (44, 60, 20, "#c026d3", "#4c1d95", "#f5d0fe", 0.7), (-52, 120, 14, "#f472b6", "#fb7185", "#ffe4e6", 0.55),
                          (24, 250, 16, "#6366f1", "#ec4899", "#e0e7ff", 0.6)],
                 galaxies=[(42, 330, 6.0, 55, 70, "s"), (-40, 220, 3.4, 78, 140, "s"), (60, 180, 2.0, 25, 30, "s"),
                           (-64, 20, 1.6, 0, 0, "e"), (16, 40, 1.3, 60, 100, "s"), (-14, 90, 1.1, 30, 10, "e")],
                 globular=[(-20, 30, 0.9), (34, 200, 1.0)], open=[(10, 260, 2.0), (-46, 330, 2.2), (56, 110, 1.6)],
                 dark=(30, 90, 26)),
}

STAR_T = [(0.0, "#9bb0ff"), (0.2, "#c4d2ff"), (0.45, "#fff6ee"), (0.65, "#ffe6bc"), (0.82, "#ffc68a"), (1.0, "#ff9e6a")]


def _window(lat, lon, rad, w, h):
    """Rows and wrapped columns of an equirect map around (lat, lon) within angle `rad` (radians)."""
    r0 = max(int((0.5 - (lat + rad) / math.pi) * h) - 1, 0)
    r1 = min(int((0.5 - (lat - rad) / math.pi) * h) + 2, h)
    cl = max(math.cos(min(abs(lat) + rad, math.pi / 2 - 1e-3)), 1e-3)
    half = rad / cl
    if half >= math.pi or r0 == 0 or r1 == h:
        cols = np.arange(w)
    else:
        c0 = int((lon - half) / TAU * w) - 1
        c1 = int((lon + half) / TAU * w) + 2
        cols = np.arange(c0, c1) % w
    return np.arange(r0, r1), cols


def _galaxy(img, P, g, rng, fine):
    """A distant galaxy: spiral (arms, warm core, a dust lane when edge-on) or elliptical."""
    lat, lon, size, incl, pa, kind = g
    c = dir_ll(lat, lon)
    rad = math.radians(size)
    rows, cols = _window(math.radians(lat), math.radians(lon), rad * 1.8, PW, PH)
    sub = P[np.ix_(rows, cols)]
    dist, _, x, y = local(sub, c)
    a = math.radians(pa)
    xr = (x * math.cos(a) + y * math.sin(a)) / rad
    yr = (-x * math.sin(a) + y * math.cos(a)) / rad / max(math.cos(math.radians(incl)), 0.12)
    r = np.sqrt(xr * xr + yr * yr)
    th = np.arctan2(yr, xr)
    f = fine[np.ix_(rows, cols)]
    if kind == "s":
        arm = 0.5 + 0.5 * np.cos(2.0 * th - 5.2 * np.log(r + 0.06) + rng.uniform(0, TAU))
        disk = np.exp(-r * 4.2) * (0.3 + 0.7 * arm ** 2) * (0.75 + 0.5 * f)
        core = np.exp(-(r / 0.11) ** 2)
        col = mix(mix(hexc("#a8c0ff"), hexc("#fff4e0"), np.exp(-r * 3.0)), hexc("#ffd8a0"), core)
        lum = disk * 0.9 + core * 1.1
        if incl > 60:
            yl = (-x * math.sin(a) + y * math.cos(a)) / rad
            lum = lum * (1.0 - 0.75 * np.exp(-(yl / 0.05) ** 2) * sm(0.05, 0.25, r) * (r < 1.0))
    else:
        lum = np.exp(-r * 5.5) * 1.2 + np.exp(-(r / 0.08) ** 2) * 0.6
        col = mix(hexc("#ffe8c8"), hexc("#ffd29a"), np.exp(-r * 4.0))
    lum = lum * (dist < rad * 1.8) * min(1.0, 0.45 + size * 0.12)
    img[np.ix_(rows, cols)] += col * (lum * 0.8)[..., None]


def _splat(img, P, c, sigma_rad, col, amp, halo=0.0):
    la = math.asin(float(np.clip(c[1], -1, 1)))
    lo = math.atan2(float(c[0]), float(c[2])) % TAU
    rows, cols = _window(la, lo, sigma_rad * 6.0 + halo * 4.0, PW, PH)
    sub = P[np.ix_(rows, cols)]
    d = np.arccos(np.clip(sub @ c, -1, 1))
    v = np.exp(-(d / sigma_rad) ** 2) * amp
    if halo > 0.0:
        v += np.exp(-d / halo) * amp * 0.12
    img[np.ix_(rows, cols)] += col * v[..., None]


def bake_pano(name):
    cfg = PANOS[name]
    s = cfg["seed"]

    def build_n(g):
        p = g.P
        a, _ = g.noise(g.warp(p, 1.8, 0.65, 3.0, s + 1) + _off(s + 2), 2.2, 8.0, 0.6)
        b, _ = g.noise(g.warp(p, 3.0, 0.4, 3.0, s + 3) + _off(s + 4), 4.5, 7.0, 0.58)
        d, _ = g.noise(g.warp(p, 2.5, 0.3, 2.0, s + 5) + _off(s + 6), 5.0, 7.0, 0.6, kind="RIDGED_MULTIFRACTAL",
                       offset=1.0, gain=2.5)
        return a, b, d

    Nf = bake(f"pano_{name}_n", PW, PH, build_n, samples=2)
    S1 = bake(f"pano_{name}_s1", PW, PH, lambda g: g.stars(g.P, 200.0, s * 10 + 1), samples=1)
    S2 = bake(f"pano_{name}_s2", PW, PH, lambda g: g.stars(g.P, 60.0, s * 10 + 2), samples=1)

    def build_m(g):
        p = g.P
        bw, _ = g.noise(p + _off(s + 7), 2.5, 3.0, 0.5)
        cl, _ = g.noise(p + _off(s + 8), 14.0, 6.0, 0.6)
        fi, _ = g.noise(p + _off(s + 9), 50.0, 4.0, 0.6)
        return bw, cl, fi

    M = bake(f"pano_{name}_m", PW, PH, build_m, samples=2)
    lon, lat, P = sphere(PW, PH)
    rng = np.random.default_rng(s)
    nebA, nebB = norm01(Nf[..., 0]), norm01(Nf[..., 1])
    dust = norm01(Nf[..., 2])
    bw, clumps, fine = norm01(M[..., 0]), norm01(M[..., 1]), norm01(M[..., 2])
    img = np.zeros((PH, PW, 3), np.float32) + hexc(cfg["bg"])
    img += hexc(cfg["bg"]) * 2.0 * (nebB ** 2)[..., None]
    # Milky Way band along the equator, a bulge at core_lon, star clouds, dust lanes and a rift
    yg = P[..., 1] + (bw - 0.5) * 0.14
    dlon = np.angle(np.exp(1j * (lon - math.radians(cfg["core_lon"]))))
    bulge = np.exp(-((dlon / 0.55) ** 2 + (yg / 0.15) ** 2))
    band = np.exp(-(yg / 0.18) ** 2) * (0.35 + 0.65 * clumps ** 1.6) + bulge * 0.9
    lane = sm(0.35, 0.72, dust) * np.exp(-(yg / 0.09) ** 2)
    rift = np.exp(-((yg - 0.012 * np.sin(lon * 3.0)) / 0.022) ** 2) * (0.5 + 0.5 * fine)
    band = band * (1.0 - 0.8 * lane) * (1.0 - 0.55 * rift)
    mwc = mix(hexc(cfg["mw"][0]), hexc(cfg["mw"][1]), np.clip(bulge * 1.4, 0, 1))
    img += mwc * (band * cfg["mw_amt"] * 1.35)[..., None]
    # nebulae: masked warped clouds, two-colour, bright ionisation rims, dust over them
    for (la, lo, r, c1, c2, rim, amt) in cfg["nebulae"]:
        dist, _, _, _ = local(P, dir_ll(la, lo))
        mask = np.exp(-(dist / math.radians(r * 1.35)) ** 2) * sm(0.2, 0.5, nebB * 0.6 + 0.4 * nebA)
        dens = sm(0.32, 0.85, nebA * 0.75 + nebB * 0.25 + mask * 0.25)
        rims = np.exp(-((nebA - 0.62) / 0.025) ** 2) * sm(0.3, 0.6, nebB)
        col = mix(hexc(c1), hexc(c2), sm(0.3, 0.75, nebB))
        glow = np.exp(-(dist / math.radians(r * 0.9)) ** 2) * 0.12
        neb = col * ((dens * mask * 0.85 + glow) * amt)[..., None] + hexc(rim) * (rims * mask * amt * 0.45)[..., None]
        img += neb * (1.0 - 0.75 * sm(0.45, 0.8, dust))[..., None]
    if "dark" in cfg:
        la, lo, r = cfg["dark"]
        dist, _, _, _ = local(P, dir_ll(la, lo))
        dk = np.exp(-(dist / math.radians(r)) ** 2) * sm(0.35, 0.65, nebB)
        img *= (1.0 - 0.85 * dk)[..., None]
    # stars: faint dense field (denser in the band and in globular clusters), brighter sparse stars
    dens = 0.035 + 0.3 * np.clip(band, 0, 1.2) * (0.4 + 0.6 * clumps)
    glob = np.zeros_like(dens)
    for (la, lo, r) in cfg["globular"]:
        dist, _, _, _ = local(P, dir_ll(la, lo))
        glob += np.exp(-(dist / math.radians(r)) ** 2)
        img += hexc("#ffe2b8") * ((1.0 + (dist / math.radians(r * 0.25)) ** 2) ** -1.5 * 0.35)[..., None]
    dens = np.clip(dens + glob * 0.9, 0, 0.95)
    px1 = S1[..., 0] / 200.0 * (PW / TAU)
    on1 = (S1[..., 2] < dens).astype(np.float32)
    b1 = (0.12 + 0.6 * S1[..., 1] ** 5) * on1 * np.exp(-(px1 / 0.75) ** 2)
    img += ramp(np.mod(S1[..., 1] * 7.31, 1.0), STAR_T) * b1[..., None]
    px2 = S2[..., 0] / 60.0 * (PW / TAU)
    on2 = (S2[..., 2] < 0.03 + 0.05 * np.clip(band, 0, 1)).astype(np.float32)
    mag = S2[..., 1] ** 3
    b2 = on2 * (np.exp(-(px2 / 0.95) ** 2) * (0.35 + 0.65 * mag) + np.exp(-px2 / 2.4) * 0.08 * mag)
    img += ramp(np.mod(S2[..., 1] * 5.17 + 0.3, 1.0), STAR_T) * b2[..., None]
    # open clusters: a handful of bright blue-white stars in a faint blue haze
    for (la, lo, r) in cfg["open"]:
        c = dir_ll(la, lo)
        dist, _, _, _ = local(P, c)
        img += hexc("#7aa0ff") * (np.exp(-(dist / math.radians(r)) ** 2) * sm(0.4, 0.7, nebA) * 0.08)[..., None]
        e, n = frame(c)
        for _ in range(int(r * 14)):
            off = rng.normal(0.0, math.radians(r) * 0.45, 2)
            sd = c + e * off[0] + n * off[1]
            sd /= np.linalg.norm(sd)
            tc = ramp(np.array([rng.uniform(0.0, 0.4)], np.float32), STAR_T)[0]
            _splat(img, P, sd, math.radians(0.07), tc, rng.uniform(0.4, 1.0), math.radians(0.12))
    for g in cfg["galaxies"]:
        _galaxy(img, P, g, rng, fine)
    img = img / (1.0 + 0.35 * img)
    hi = to_unit(img)
    save_png(SKY / f"pano_{name}.png", hi)
    save_png(SKY / f"pano_{name}_low.png", downsample(hi, 2))


# ================================================================== tileable cloud fields
def bake_clouds():
    CW = 1024

    def build(g):
        v, w = g.torus(1.0, 1.0, (3.0, -2.0, 7.0, 1.0))
        cum, _ = g.noise(v, 1.6, 7.0, 0.55, w=w)
        bil = g.voronoi(v, 3.2, "F1", 1.0, w=w).dist
        cum2, _ = g.noise(v + 11.0, 5.0, 5.0, 0.55, w=w + 4.0)
        return cum, bil, cum2

    A = bake("clouds_a", CW, CW, build, samples=2)

    def build2(g):
        v, w = g.torus(0.28, 1.7, (-5.0, 9.0, 2.0, -3.0))
        cir, _ = g.noise(v, 1.6, 8.0, 0.62, dist=0.5, w=w)
        v2, w2 = g.torus(1.0, 1.0, (8.0, 1.0, -6.0, 5.0))
        det, _ = g.noise(v2, 9.0, 5.0, 0.6, w=w2)
        wisp, _ = g.noise(v + 3.0, 3.0, 6.0, 0.6, dist=1.2, w=w + 2.0)
        return cir, det, wisp

    B = bake("clouds_b", CW, CW, build2, samples=2)
    cum = norm01(A[..., 0]) * 0.6 + (1.0 - norm01(A[..., 1])) * 0.25 + norm01(A[..., 2]) * 0.15
    R = equalize(cum)
    Gc = equalize(norm01(B[..., 0]) * 0.75 + norm01(B[..., 2]) * 0.25)
    Bd = norm01(B[..., 1])
    Ath = norm01(blur(R, 6.0, wrap_y=True))
    img = np.dstack([Ath, Gc, Bd, R])   # the sharp cumulus field in alpha (best kept by BC3 / ETC2-EAC)
    save_png(SKY / "clouds.png", img)
    save_png(SKY / "clouds_low.png", downsample(img, 2))


# ================================================================== globes
GW, GH = 1024, 512

# Per world: sea share, ice caps (0..1), surface style and feature switches. Colours come from
# planets.gd (ground bands, liquid colour and glow); the cloud style and amount live in
# game/data/globes.gd (the clouds turn at their own speed in the warp scene and the icons).
STYLE = {
    "novaterra": dict(seed=201, sea=0.56, ice=0.3),
    "aether": dict(seed=202, sea=0.5, ice=0.1, glow_sea=0.55),
    "verdant": dict(seed=203, sea=0.3, ice=0.05, lush=True),
    "solaris": dict(seed=204, sea=0.05, ice=0.0, dunes=True, craters=0.25),
    "pyro": dict(seed=205, sea=0.34, ice=0.0, lava=True),
    "glacies": dict(seed=206, sea=0.25, ice=0.95, frozen=True),
    "architect": dict(seed=207, sea=0.25, ice=0.1, lattice=True),
    "mnemosyne": dict(seed=208, sea=0.3, ice=0.05, canyons=True, craters=0.35),
    "abyssia": dict(seed=209, sea=0.32, ice=0.0, veins=0.35),
    "terminus": dict(seed=210, sea=0.14, ice=0.0, split=True),
    "lumen": dict(seed=211, sea=0.2, ice=0.15, crystal=True, glow_sea=0.7),
    "thalassia": dict(seed=212, sea=0.84, ice=0.12, islands=True),
    "meteora": dict(seed=213, sea=0.04, ice=0.05, craters=1.0),
    "nyx": dict(seed=214, sea=0.22, ice=0.0, veins=0.8),
}


def planet_looks():
    src = PLANETS_GD.read_text(encoding="utf-8")
    out = {}
    for pid in ORDER:
        i = src.index(f'"id": "{pid}"')
        j = src.find('"id": "', i + 5)
        blk = src[i: j if j > 0 else len(src)]
        g = json.loads(re.search(r'"ground": (\{[^{}]*\})', blk).group(1))
        lq = json.loads(re.search(r'"liquid": (\{[^{}]*\})', blk).group(1))
        out[pid] = {"ground": g, "liquid": lq}
    return out


def bake_globe(pid, look):
    st = STYLE[pid]
    s = st["seed"]
    g0 = look["ground"]
    lq = look["liquid"]

    def build(g):
        p = g.P
        h, _ = g.noise(g.warp(p, 1.6, 0.75, 3.0, s + 1) + _off(s + 2), 1.8, 9.0, 0.56)
        ridge, _ = g.noise(g.warp(p, 2.0, 0.3, 2.0, s + 3) + _off(s + 4), 3.2, 8.0, 0.55,
                           kind="RIDGED_MULTIFRACTAL", offset=1.0, gain=2.2)
        moist, _ = g.noise(p + _off(s + 5), 2.2, 4.0, 0.5)
        return h, ridge, moist

    A = bake(f"globe_{pid}_a", GW, GH, build, samples=2)

    def build2(g):
        p = g.P
        det, _ = g.noise(p + _off(s + 6), 24.0, 6.0, 0.6)
        can = g.voronoi(g.warp(p, 2.5, 0.28, 3.0, s + 7) + _off(s + 8), 3.5, "DISTANCE_TO_EDGE", 1.0).dist
        if st.get("dunes"):
            aux, _ = g.noise(g.vmul(g.warp(p, 3.0, 0.15, 2.0, s + 9), (40.0, 4.0, 40.0)) + _off(s + 10), 1.0, 4.0, 0.5)
        elif st.get("crystal"):
            aux = g.voronoi(p + _off(s + 10), 12.0, "F1", 1.0).col.x
        else:
            aux, _ = g.noise(p + _off(s + 10), 7.0, 5.0, 0.55)
        return det, can, aux

    B = bake(f"globe_{pid}_b", GW, GH, build2, samples=3)
    lon, lat, P = sphere(GW, GH)
    wts = area_w(GH, GW)
    rng = np.random.default_rng(s)
    h = norm01(A[..., 0], 0.1, 99.9)
    ridge = norm01(A[..., 1])
    moist = norm01(A[..., 2])
    det = norm01(B[..., 0])
    can = B[..., 1]
    aux = norm01(B[..., 2])
    if st.get("islands"):
        h = h * 0.7 + aux * 0.3          # many small islands, not continents
    t = wquant(h, st["sea"], wts)
    land = sm(t - 0.004, t + 0.004, h)
    e = np.clip((h - t) / max(1.0 - t, 1e-3), 0.0, 1.0)
    mount = ridge ** 2 * sm(0.08, 0.45, e)
    lowc, midc, highc = hexc(g0["low"]), hexc(g0["mid"]), hexc(g0["high"])
    rockc, sandc = hexc(g0["rock"]), hexc(g0["sand"])
    col = mix(sandc, lowc, sm(0.0, 0.04, e))
    col = mix(col, midc, sm(0.15, 0.45, e + (moist - 0.5) * 0.35))
    col = mix(col, highc, sm(0.45, 0.8, e + (moist - 0.5) * 0.2))
    if st.get("lush"):
        col = mix(col, lowc * 0.8, sm(0.4, 0.7, moist) * 0.6)
    col = mix(col, rockc, np.clip(mount * 1.3, 0, 1) * 0.8)
    col = col * (0.88 + 0.24 * det)[..., None]
    sea_c = hexc(lq["color"])
    depth = np.clip((t - h) / max(t, 1e-3) * 3.0, 0.0, 1.0)
    sea = mix(sea_c * 1.12 + 0.025, sea_c * 0.5, sm(0.0, 0.3, depth))
    liquid = 1.0 - land
    glow = np.zeros_like(h)
    if st.get("dunes"):
        col = col * (0.9 + 0.2 * aux)[..., None]
        col = mix(col, hexc("#f4e2bc"), sm(0.75, 0.95, det) * sm(0.2, 0.5, moist) * 0.4)
    if st.get("craters", 0.0) > 0.0:
        fields = crater_fields(f"globe_{pid}", s, (5.0, 11.0, 24.0))
        H, fresh = crater_height(fields, (0.7, 0.8, 0.85), rng)
        k = st["craters"]
        shade = np.clip(np.gradient(H, axis=1) * -18.0 + np.gradient(H, axis=0) * 18.0, -0.5, 0.5)
        col = col * (1.0 + shade * k * 0.8)[..., None]
        col = mix(col, mix(sandc, highc, 0.5) * 1.15, fresh * k * 0.6)
    if st.get("canyons"):
        cn = np.exp(-(can / 0.04) ** 2) * sm(0.4, 0.55, aux) * land
        col = mix(col, rockc * 0.6, cn * 0.85)
    if st.get("lava"):
        sea = mix(hexc("#ffb02a"), hexc("#d02a00"), sm(0.0, 0.6, depth)) * (0.8 + 0.4 * det[..., None])
        rivers = np.exp(-(can / 0.02) ** 2) * land * sm(0.35, 0.6, aux)
        col = mix(col, hexc("#1a100e"), sm(0.5, 0.8, aux) * 0.5)
        col = mix(col, hexc("#6a5a52"), sm(0.6, 0.9, moist) * 0.4)   # ash plains
        col = mix(col, hexc("#ff6a10"), rivers)
        glow = np.maximum(liquid, rivers)
    if st.get("frozen"):
        leads = np.exp(-(can / 0.05) ** 2) * sm(0.3, 0.6, aux)   # open water only in a few leads
        sea = mix(hexc("#cfe0ee") * (0.92 + 0.12 * det[..., None]), sea, leads)
        liquid = liquid * leads
    if st.get("lattice"):
        gu = lon / TAU * 24.0
        gv = (lat / math.pi + 0.5) * 12.0
        wu = 0.04 / np.maximum(np.cos(lat), 0.2)
        mer = np.where(np.abs(np.degrees(lat)) > 75.0, 0.0, sm(0.5 - wu, 0.5, np.abs(np.mod(gu, 1.0) - 0.5)))
        line = np.maximum(mer, sm(0.46, 0.5, np.abs(np.mod(gv, 1.0) - 0.5)))
        line = line * sm(0.3, 0.5, aux)
        col = mix(col, hexc("#c4b5fd"), line * 0.7)
        glow = np.maximum(glow, line * 0.9)
    if st.get("veins"):
        v = np.exp(-(can / 0.018) ** 2) * land * sm(0.3, 0.6, aux)
        col = mix(col, hexc(lq["emissive"]) * 2.2 + 0.05, v * st["veins"] * 0.8)
        glow = np.maximum(glow, v * st["veins"])
    if st.get("crystal"):
        col = col * (0.88 + 0.26 * aux)[..., None]
        col = mix(col, hexc("#c7d2fe"), sm(0.9, 0.99, aux) * land * 0.45)
    if st.get("split"):
        side = np.cos(lon - math.pi) + (moist - 0.5) * 0.25 + (det - 0.5) * 0.06   # the day side faces lon 180°
        dayc = mix(hexc(g0["day"]), hexc(g0["sand"]), det * 0.4) * (0.85 + 0.3 * det[..., None])
        nightc = mix(hexc(g0["night"]), hexc("#b8c8d8"), det * 0.5)
        belt = np.exp(-(side / 0.14) ** 2)
        col = mix(nightc, dayc, sm(-0.1, 0.15, side))
        col = mix(col, mix(lowc, midc, moist), belt * 0.85)
        land = np.maximum(land, 1.0 - belt)      # seas only in the twilight belt
        liquid = 1.0 - land
    if st.get("glow_sea", 0.0) > 0.0:
        sea = mix(sea, hexc(lq["emissive"]) * 1.6 + sea_c * 0.6, st["glow_sea"] * 0.6)
        glow = np.maximum(glow, liquid * st["glow_sea"])
    col = mix(sea, col, land)
    alat = np.abs(np.degrees(lat))
    if st["ice"] > 0.0:
        edge = 90.0 - st["ice"] * 34.0 - (40.0 if st["ice"] > 0.9 else 0.0)
        cap = sm(edge - 3.0, edge + 3.0, alat + (det - 0.5) * 10.0 + (h - 0.5) * 12.0)
        snow = sm(0.84, 0.97, e) * land * sm(0.0, 0.3, st["ice"]) * 0.7
        icec = mix(hexc("#e4eef6"), hexc(g0.get("snow_color", "#f4f8fc")), det)
        col = mix(col, icec, np.clip(cap + snow, 0, 1) * 0.95)
        liquid = liquid * (1.0 - cap)
    if st.get("frozen"):
        col = mix(col, hexc(g0.get("snow_color", "#eef5fb")) * (0.9 + 0.15 * det[..., None]), sm(0.35, 0.65, moist) * land * 0.6)
        col = mix(col, rockc, mount * 0.6)
    a = np.clip(glow if st.get("lava") else np.maximum(liquid, glow), 0.0, 1.0)
    save_png(PLN / f"globe_{pid}.png", np.dstack([to_unit(col), a]))


def bake_globe_clouds():
    def build(g):
        p = g.P
        p1, _ = g.swirl(p, 3.5, 0.35, 3.6, 0.26, 301)
        p2, _ = g.swirl(p1, 8.0, 0.25, 3.0, 0.22, 302)
        cyc, _ = g.noise(g.warp(p2, 3.0, 0.25, 3.0, 303) + _off(304), 3.0, 8.0, 0.6)
        band, _ = g.noise(g.vmul(p1, (2.0, 13.0, 2.0)) + _off(305), 1.0, 7.0, 0.6)
        wisp, _ = g.noise(g.vmul(g.warp(p, 2.0, 0.3, 2.0, 306), (3.0, 16.0, 3.0)) + _off(307), 1.0, 8.0, 0.62, dist=1.0)
        return cyc, band, wisp

    A = bake("globe_clouds_a", GW, GH, build, samples=2)

    def build2(g):
        p = g.P
        bil = g.voronoi(g.warp(p, 4.0, 0.08, 2.0, 310) + _off(308), 8.0, "F1", 1.0).dist
        pat, _ = g.noise(p + _off(309), 6.0, 6.0, 0.6)
        return bil, pat

    B = bake("globe_clouds_b", GW, GH, build2, samples=2)
    lon, lat, P = sphere(GW, GH)
    wts = area_w(GH, GW)
    alat = np.abs(np.degrees(lat))
    tracks = 0.75 + 0.35 * (np.exp(-(alat / 9.0) ** 2) + np.exp(-((alat - 52.0) / 14.0) ** 2)) - 0.25 * np.exp(-((alat - 25.0) / 8.0) ** 2)
    A = blur(A, 1.2)   # soft cloud edges
    R = equalize((norm01(A[..., 0]) * 0.65 + norm01(A[..., 2]) * 0.35) * tracks, wts)
    Gc = equalize(norm01(A[..., 1]), wts)
    Bc = equalize((1.0 - norm01(B[..., 0])) * 0.35 + norm01(B[..., 1]) * 0.65, wts)
    Ac = equalize(norm01(A[..., 2]), wts)
    save_png(PLN / "globe_clouds.png", np.dstack([R, Gc, Bc, Ac]))


# ================================================================== main
def main():
    args = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else sys.argv[1:]
    want = set(args)

    def on(group, name):
        return not want or group in want or name in want

    t0 = time.time()
    for name, cfg in GIANTS.items():
        if on("bodies", name):
            bake_giant(name, cfg)
    for name, cfg in MOONS.items():
        if on("bodies", name):
            bake_moon(name, cfg)
    if on("bodies", "moon_ice"):
        bake_ice("moon_ice", False)
    if on("bodies", "moon_frost"):
        bake_ice("moon_frost", True)
    if on("bodies", "moon_lava"):
        bake_lava_moon()
    if on("bodies", "moon_shattered"):
        bake_shattered()
    if on("bodies", "lattice"):
        bake_lattice()
    if on("rings", "rings"):
        bake_rings()
    for name in PANOS:
        if on("panos", "pano_" + name):
            bake_pano(name)
    if on("clouds", "clouds"):
        bake_clouds()
    if on("globes", "globe_clouds"):
        bake_globe_clouds()
    looks = planet_looks()
    for pid in ORDER:
        if on("globes", "globe_" + pid):
            bake_globe(pid, looks[pid])
    print(f"done in {time.time() - t0:.0f}s")


if __name__ == "__main__":
    main()
