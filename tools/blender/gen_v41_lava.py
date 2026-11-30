"""v4.1 lava textures (spec v4.1 §3.1): cooled basalt crust broken into plates, molten cracks
between them, rope-like pahoehoe folds on the plates.

Run with the bpy venv:
    /root/tools/bpyenv/bin/python tools/blender/gen_v41_lava.py
Writes three seamless 1024² tiles into game/assets/textures/lava/:
  lava_crust_albedo.png  RGB basalt colour (sRGB), A = roughness (glassy rope crests are smoother)
  lava_heat.png          (grey) molten mask: 1 in the crack cores, a short glow along the plate
                         rims, 0 in the plate middles. lava.gdshader thresholds it by its `heat`
                         uniform (hot: wide glowing seams, cooling: only the cores, cold: none)
                         and colours it with a temperature ramp.
  lava_normal.png        tangent-space normal (x = +u, y = +v in Godot's image space, z up): raised
                         slabs with torn, partly upturned rims, sunken cracks, rope ridges, pits.

How: Blender procedural textures (4D Noise and 4D Voronoi) are evaluated on a 4D torus
(u, v) -> (R cos 2πu, R sin 2πu, R cos 2πv, R sin 2πv), so every field is periodic in u and v,
and baked with Cycles (EMIT bake) into float buffers: domain-warp noise, grain, rope distortion,
crack widths, masks, hot spots, vesicles and the fine fissures (Voronoi distance to edge). A
4D Voronoi sliced by the torus makes good fine fissures but no clean big plates (cells wrap
round the small torus), so the crust rafts are a periodic 2D Voronoi (jittered 5 × 5 lattice,
wrapped, split by a 12 × 12 net of cracks on only some edges) shaped in numpy from the baked
fields; each raft gets its own rope direction and curvature, each crack its own width. Fixed
seeds: running it again gives the same files.
"""
import math
import pathlib
import struct
import sys
import zlib

import numpy as np
import bpy

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))
import common as C  # noqa: E402

SIZE = 1024
OUT = C.ROOT / "game" / "assets" / "textures" / "lava"
SEED = 4107
PLATES = 5              # crust rafts per tile side (one jittered feature point per grid cell)
PLATES2 = 12            # the finer net of cracks that splits some rafts
ROPE_FREQ = 52.0        # rope folds per tile along a plate's rope direction
TAU = math.pi * 2.0


# ------------------------------------------------------------------ Blender bake
class Nodes:
    """Tiny helper around a material node tree."""

    def __init__(self, nt):
        self.nt = nt
        self.n = nt.nodes
        self.l = nt.links

    def math(self, op, a, b=None, c=None):
        m = self.n.new("ShaderNodeMath")
        m.operation = op
        for k, x in enumerate((a, b, c)):
            if x is None:
                continue
            if isinstance(x, (int, float)):
                m.inputs[k].default_value = float(x)
            else:
                self.l.new(x, m.inputs[k])
        return m.outputs[0]

    def torus(self, seed):
        """4D torus coordinates of the UV (radius 1/2π: one unit of texture space per tile),
        shifted per field so every field is a different slice of the same noise."""
        uv = self.n.new("ShaderNodeTexCoord").outputs["UV"]
        sep = self.n.new("ShaderNodeSeparateXYZ")
        self.l.new(uv, sep.inputs[0])
        r = 1.0 / TAU
        a = self.math("MULTIPLY", sep.outputs[0], TAU)
        b = self.math("MULTIPLY", sep.outputs[1], TAU)
        off = np.random.default_rng(SEED + seed).uniform(-40.0, 40.0, 4)
        x = self.math("MULTIPLY_ADD", self.math("COSINE", a), r, float(off[0]))
        y = self.math("MULTIPLY_ADD", self.math("SINE", a), r, float(off[1]))
        z = self.math("MULTIPLY_ADD", self.math("COSINE", b), r, float(off[2]))
        w = self.math("MULTIPLY_ADD", self.math("SINE", b), r, float(off[3]))
        comb = self.n.new("ShaderNodeCombineXYZ")
        self.l.new(x, comb.inputs[0])
        self.l.new(y, comb.inputs[1])
        self.l.new(z, comb.inputs[2])
        return comb.outputs[0], w

    def noise(self, seed, scale, detail=3.0, rough=0.5, distortion=0.0):
        vec, w = self.torus(seed)
        t = self.n.new("ShaderNodeTexNoise")
        t.noise_dimensions = "4D"
        t.normalize = True
        self.l.new(vec, t.inputs["Vector"])
        self.l.new(w, t.inputs["W"])
        t.inputs["Scale"].default_value = scale
        t.inputs["Detail"].default_value = detail
        t.inputs["Roughness"].default_value = rough
        t.inputs["Distortion"].default_value = distortion
        return t.outputs["Factor"]

    def voronoi(self, seed, scale, feature, randomness=1.0, warp=0.0):
        vec, w = self.torus(seed)
        if warp > 0.0:
            # warp the 4D point with a periodic noise so the cells get ragged, torn edges
            nz = self.n.new("ShaderNodeTexNoise")
            nz.noise_dimensions = "4D"
            self.l.new(vec, nz.inputs["Vector"])
            self.l.new(w, nz.inputs["W"])
            nz.inputs["Scale"].default_value = scale * 0.5
            nz.inputs["Detail"].default_value = 4.0
            off = self.n.new("ShaderNodeVectorMath")
            off.operation = "MULTIPLY_ADD"
            self.l.new(nz.outputs["Color"], off.inputs[0])
            off.inputs[1].default_value = (warp, warp, warp)
            self.l.new(vec, off.inputs[2])
            vec = off.outputs[0]
            w = self.math("MULTIPLY_ADD", nz.outputs["Factor"], warp, w)
        t = self.n.new("ShaderNodeTexVoronoi")
        t.voronoi_dimensions = "4D"
        t.feature = feature
        self.l.new(vec, t.inputs["Vector"])
        self.l.new(w, t.inputs["W"])
        t.inputs["Scale"].default_value = scale
        t.inputs["Randomness"].default_value = randomness
        return t.outputs["Distance"]


def _bake_rgb(obj, build):
    """Bakes one emission pass whose R, G, B come from build(nodes) -> (r, g, b) sockets."""
    mat = obj.data.materials[0]
    nt = mat.node_tree
    nt.nodes.clear()
    N = Nodes(nt)
    r, g, b = build(N)
    comb = nt.nodes.new("ShaderNodeCombineColor")
    for k, s in enumerate((r, g, b)):
        nt.links.new(s, comb.inputs[k])
    em = nt.nodes.new("ShaderNodeEmission")
    nt.links.new(comb.outputs[0], em.inputs["Color"])
    em.inputs["Strength"].default_value = 1.0
    out = nt.nodes.new("ShaderNodeOutputMaterial")
    nt.links.new(em.outputs[0], out.inputs["Surface"])
    img = bpy.data.images.new("bake", SIZE, SIZE, alpha=False, float_buffer=True)
    img.colorspace_settings.name = "Non-Color"
    tex = nt.nodes.new("ShaderNodeTexImage")
    tex.image = img
    nt.nodes.active = tex
    bpy.ops.object.bake(type="EMIT", margin=0, use_clear=True)
    px = np.empty(SIZE * SIZE * 4, np.float32)
    img.pixels.foreach_get(px)
    bpy.data.images.remove(img)
    # Blender's rows run bottom-up; the PNG (and Godot's UV) runs top-down
    return px.reshape(SIZE, SIZE, 4)[::-1, :, :3].copy()


def bake_fields():
    C.reset()
    sc = bpy.context.scene
    sc.render.engine = "CYCLES"
    sc.cycles.device = "CPU"
    sc.cycles.samples = 6        # a little anti-aliasing for the sharp Voronoi seams
    sc.cycles.seed = 0
    sc.render.bake.margin = 0
    bpy.ops.mesh.primitive_plane_add(size=1.0)
    obj = C.active()
    obj.data.materials.append(bpy.data.materials.new("LavaBake"))
    obj.select_set(True)
    bpy.context.view_layer.objects.active = obj
    f = {}
    a = _bake_rgb(obj, lambda N: (N.noise(1, 3.0, 4.0), N.noise(2, 3.0, 4.0), N.noise(3, 1.6, 2.0)))
    f["warp_x"], f["warp_y"], f["macro"] = a[..., 0], a[..., 1], a[..., 2]
    b = _bake_rgb(obj, lambda N: (N.noise(4, 46.0, 6.0, 0.62), N.noise(5, 7.0, 3.0), N.noise(6, 5.0, 2.0)))
    f["grain"], f["rope_warp"], f["crack_w"] = b[..., 0], b[..., 1], b[..., 2]
    c = _bake_rgb(obj, lambda N: (N.voronoi(7, 90.0, "F1"), N.voronoi(8, 24.0, "DISTANCE_TO_EDGE", 0.9, warp=0.012),
                                  N.noise(9, 4.0, 3.0)))
    f["vesicle"], f["sub_edge"], f["hot"] = c[..., 0], c[..., 1], c[..., 2]
    d = _bake_rgb(obj, lambda N: (N.noise(10, 16.0, 3.0), N.noise(11, 16.0, 3.0), N.noise(12, 9.0, 2.0)))
    f["fine_x"], f["fine_y"], f["sub_mask"] = d[..., 0], d[..., 1], d[..., 2]
    e = _bake_rgb(obj, lambda N: (N.noise(13, 5.0, 2.0), N.noise(14, 9.0, 2.0), N.noise(15, 2.5, 2.0)))
    f["l2_mask"], f["crack_w2"], f["macro2"] = e[..., 0], e[..., 1], e[..., 2]
    return f


# ------------------------------------------------------------------ periodic plates (numpy)
def cells(f, grid, jitter, seed, warp, fine):
    """Periodic 2D Voronoi (one jittered point per cell of a grid × grid lattice, wrapped) on
    noise-warped coordinates. Per pixel: distance to the cell edge (texture units), own and
    nearest-neighbour cell ids (the edge's two sides) and the offset from the own point."""
    rng = np.random.default_rng(SEED + seed)
    jit = rng.uniform(-jitter, jitter, (grid, grid, 2)).astype(np.float32)
    ys, xs = np.mgrid[0:SIZE, 0:SIZE].astype(np.float32)
    px = ((xs + 0.5) / SIZE + (f["warp_x"] - 0.5) * warp + (f["fine_x"] - 0.5) * fine) % 1.0
    py = ((ys + 0.5) / SIZE + (f["warp_y"] - 0.5) * warp + (f["fine_y"] - 0.5) * fine) % 1.0
    cx = np.floor(px * grid).astype(np.int32)
    cy = np.floor(py * grid).astype(np.int32)
    fx, fy, ids = [], [], []
    for dj in range(-2, 3):
        for di in range(-2, 3):
            gi = cx + di
            gj = cy + dj
            wi = gi % grid
            wj = gj % grid
            fx.append((gi + 0.5 + jit[wj, wi, 0]) / grid)
            fy.append((gj + 0.5 + jit[wj, wi, 1]) / grid)
            ids.append(wj * grid + wi)
    fx = np.stack(fx, -1).astype(np.float32)
    fy = np.stack(fy, -1).astype(np.float32)
    ids = np.stack(ids, -1)
    k = np.argmin((fx - px[..., None]) ** 2 + (fy - py[..., None]) ** 2, -1)[..., None]
    ax = np.take_along_axis(fx, k, -1)
    ay = np.take_along_axis(fy, k, -1)
    own_id = np.take_along_axis(ids, k, -1)[..., 0]
    # distance to the bisector between the own point a and each other candidate b
    bx = fx - ax
    by = fy - ay
    ln = np.sqrt(bx * bx + by * by)
    own = ln < 1e-7
    dist = np.where(own, np.inf, (((fx + ax) * 0.5 - px[..., None]) * bx + ((fy + ay) * 0.5 - py[..., None]) * by)
                    / np.where(own, 1.0, ln))
    kb = np.argmin(dist, -1)[..., None]
    edge = np.take_along_axis(dist, kb, -1)[..., 0]
    other = np.take_along_axis(ids, kb, -1)[..., 0]
    return edge, own_id, other, px - ax[..., 0], py - ay[..., 0]


def pair_rand(a, b, n, seed):
    """A random value per cell edge (unordered pair of cells)."""
    t = np.random.default_rng(SEED + seed).uniform(0.0, 1.0, (n, n)).astype(np.float32)
    return t[np.minimum(a, b), np.maximum(a, b)]


def smoothstep(a, b, x):
    t = np.clip((x - a) / (b - a), 0.0, 1.0)
    return t * t * (3.0 - 2.0 * t)


def compose(f):
    # big crust rafts, split by a second, finer net of cracks on only some of its edges (cracks
    # that run partway and stop), plus Blender's fine fissures: plates of every size
    e1, id1, nb1, dx, dy = cells(f, PLATES, 0.46, 20, 0.06, 0.012)
    e2, id2, nb2, _, _ = cells(f, PLATES2, 0.46, 30, 0.035, 0.012)
    n1 = PLATES * PLATES
    n2 = PLATES2 * PLATES2
    on2 = smoothstep(0.42, 0.62, pair_rand(id2, nb2, n2, 31) * 0.55 + f["l2_mask"] * 0.75 - 0.1)
    rng = np.random.default_rng(SEED + 1)
    theta = rng.uniform(0.0, math.pi, n1)[id1]            # rope direction of each raft
    curve = rng.choice([-1.0, 1.0], n1)[id1] * rng.uniform(3.0, 8.0, n1)[id1]
    freq = rng.uniform(0.75, 1.25, n1)[id1] * ROPE_FREQ
    phase0 = rng.uniform(0.0, 1.0, n1)[id1]
    rope_amt = np.clip(rng.uniform(-0.3, 1.3, n1), 0.12, 1.0)[id1]
    tone = (rng.uniform(0.0, 1.0, n1)[id1] * 0.7 + np.random.default_rng(SEED + 2).uniform(0.0, 1.0, n2)[id2] * 0.3)
    tint = rng.uniform(0.0, 1.0, n1)[id1]
    tilt_a = np.random.default_rng(SEED + 3).uniform(0.0, TAU, n2)[id2]
    tilt = np.random.default_rng(SEED + 4).uniform(0.0, 1.2, n2)[id2]

    # crack openness: each edge its own width (some barely open, some wide molten seams) that
    # also swells and pinches along its length
    open1 = pair_rand(id1, nb1, n1, 21) ** 1.6
    w1 = (0.0022 + 0.0150 * open1) * (0.45 + 1.1 * smoothstep(0.2, 0.8, f["crack_w"]))
    open2 = pair_rand(id2, nb2, n2, 32)
    w2 = (0.0016 + 0.0050 * open2) * (0.5 + smoothstep(0.25, 0.75, f["crack_w2"]))
    c1 = np.exp(-(e1 / w1) ** 2)
    c2 = np.exp(-(e2 / w2) ** 2) * on2
    sub_on = smoothstep(0.55, 0.68, f["sub_mask"]) * smoothstep(0.006, 0.02, np.minimum(e1, e2 + (1.0 - on2)))
    c3 = np.exp(-(f["sub_edge"] / 0.03) ** 2) * sub_on
    core = np.maximum(np.maximum(c1, c2 * 0.85), c3 * 0.6)
    near = np.minimum(e1 / (w1 * 2.5 + 0.006), np.where(on2 > 0.01, e2 / (w2 * 2.5 + 0.004) / np.maximum(on2, 0.01), 9.0))

    # pahoehoe ropes: arcs across each raft's rope direction, distorted, fading at the rims
    along = dx * np.cos(theta) + dy * np.sin(theta)
    across = -dx * np.sin(theta) + dy * np.cos(theta)
    ph = freq * (along + curve * across * across) + (f["rope_warp"] - 0.5) * 3.2 + phase0
    rope = (0.5 + 0.5 * np.cos(TAU * ph)) ** 1.5
    rope_mask = smoothstep(0.6, 3.0, near) * rope_amt

    # molten mask: crack cores, a short glow along the rims, a few thin-crust hot spots
    rim = np.exp(-np.maximum(near - 0.4, 0.0) / 0.9)
    hot = smoothstep(0.68, 0.84, f["hot"]) * smoothstep(1.5, 4.0, near) * 0.3
    heat = np.clip(core + 0.34 * rim * (1.0 - core) + hot, 0.0, 1.0)

    # height: thin flat slabs with sharp torn edges (some rims pushed up), tilted fragments,
    # sunken cracks, ropes, grain and vesicle pits
    slab = smoothstep(0.25, 0.9, near)
    upturn = pair_rand(id1, nb1, n1, 22)
    lip = np.exp(-np.maximum(near - 0.7, 0.0) / 0.6) * slab * smoothstep(0.6, 0.95, upturn)
    tilt_h = (dx * np.cos(tilt_a) + dy * np.sin(tilt_a)) * tilt
    pit = 1.0 - smoothstep(0.0, 0.12, f["vesicle"])
    height = (slab * (0.5 + tilt_h + 0.08 * (f["macro"] - 0.5)) + 0.3 * lip + 0.14 * rope * rope_mask
              + 0.06 * (f["grain"] - 0.5) - 0.25 * c3 - 0.06 * pit * slab)

    # basalt colour (linear): dark grey slabs, some rusty, some blue-black glassy; lighter
    # glassy rope crests; scorched red-brown rims; near-black cracks (the shader lights them)
    lum = 0.026 + 0.034 * tone
    rust = np.stack([1.3, 0.9, 0.74])
    glass = np.stack([0.88, 0.95, 1.1])
    rw = smoothstep(0.6, 1.0, tint)[..., None]           # weights never overlap: rust, glass, plain
    gw = 1.0 - smoothstep(0.0, 0.4, tint)[..., None]
    col = lum[..., None] * (rust * rw + glass * gw + (1.0 - rw - gw))
    col *= (1.0 + 1.0 * (rope - 0.45) * rope_mask)[..., None]
    col *= (0.74 + 0.52 * f["grain"])[..., None]
    col *= (0.8 + 0.4 * f["macro"])[..., None]
    col *= (1.0 - 0.5 * pit * slab)[..., None]
    col *= (1.0 + 0.5 * lip)[..., None]
    scorch = np.stack([0.075, 0.026, 0.018])
    col = col * (1.0 - 0.6 * rim[..., None]) + scorch * 0.6 * rim[..., None]
    col = col * (1.0 - core[..., None]) + np.stack([0.04, 0.011, 0.007]) * core[..., None]
    rough = np.clip(0.88 - 0.34 * rope * rope_mask - 0.12 * (1.0 - slab) + 0.08 * (f["grain"] - 0.5), 0.35, 1.0)

    # normal from the height with wrap-around differences (seamless like the fields)
    strength = 16.0
    hx = (np.roll(height, -1, 1) - np.roll(height, 1, 1)) * 0.5 * strength
    hy = (np.roll(height, -1, 0) - np.roll(height, 1, 0)) * 0.5 * strength
    nrm = np.stack([-hx, -hy, np.ones_like(hx)], -1)
    nrm /= np.linalg.norm(nrm, axis=-1, keepdims=True)
    return {"albedo": col, "rough": rough, "heat": heat, "normal": nrm, "height": height}


def to_srgb(x):
    x = np.clip(x, 0.0, 1.0)
    return np.where(x <= 0.0031308, x * 12.92, 1.055 * np.power(x, 1.0 / 2.4) - 0.055)


def save_png(name, px):
    """px: (SIZE, SIZE) or (SIZE, SIZE, 3|4) floats 0..1, top-down rows, written as-is (no colour
    transform) as an 8-bit grey / RGB / RGBA PNG. Written directly (no timestamps or metadata),
    so the same input gives the same bytes; the grey heat mask stays one channel (Godot keeps it
    as an L8 texture: a quarter of the memory)."""
    a = np.clip(np.round(np.asarray(px, np.float64) * 255.0), 0, 255).astype(np.uint8)
    if a.ndim == 2:
        a = a[..., None]
    h, w, ch = a.shape
    kind = {1: 0, 3: 2, 4: 6}[ch]
    # PNG filter 1 ("Sub": each byte minus the same channel of the pixel to its left) on every
    # row: smooth tiles compress far better than unfiltered
    sub = a.astype(np.int16)
    sub[:, 1:, :] -= a[:, :-1, :].astype(np.int16)
    sub = (sub % 256).astype(np.uint8)
    raw = b"".join(b"\x01" + sub[y].tobytes() for y in range(h))

    def chunk(tag, data):
        return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF)

    png = (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, kind, 0, 0, 0))
           + chunk(b"IDAT", zlib.compress(raw, 9)) + chunk(b"IEND", b""))
    OUT.mkdir(parents=True, exist_ok=True)
    (OUT / f"{name}.png").write_bytes(png)
    print(f"  textures/lava/{name}.png")


def main():
    t = compose(bake_fields())
    save_png("lava_crust_albedo", np.dstack([to_srgb(t["albedo"]), t["rough"]]))
    save_png("lava_heat", t["heat"])
    save_png("lava_normal", t["normal"] * 0.5 + 0.5)


if __name__ == "__main__":
    main()
