"""v4.1 waterways (spec §4): baked river textures and bank models.

Run: /root/tools/bpyenv/bin/python tools/blender/gen_v41_water.py [textures] [models]
(no argument: both). Fixed seeds: a re-run writes the same files.

Textures (game/assets/textures/water/, seamless 1024² tiles):
  * water_normal.png  RGB = tangent-space ripple normal (x right, y along the flow), A = ripple height.
                      The sum of three ripple scales: long swells stretched along the flow, mid ripples
                      and sharp capillary crests.
  * water_foam.png    R = foam lace (cell edges), G = streaks along the flow, B = small bubbles,
                      A = a broad mask that breaks the foam into patches.
  * reed_atlas.png    alpha-cut reed blades on four 256 px columns (blades rooted at the bottom).
Ripples and foam are Cycles bakes of 4D noise / Voronoi sampled on a torus: (cos u, sin u, cos v, sin v)
loops back on itself, so the tiles have no seams.

Models (game/assets/models/props/):
  * river_rock_a/b/c.glb  water-worn stones; vertex colour R = wet (lower part), G = moss band,
                          B = cavity shade (the river bank shader reads them).
  * reeds.glb             a clump of bent reed cards ("Reed", alpha cut from reed_atlas.png) and
                          cattails ("ReedHead"); vertex colour R = sway weight (0 at the root, 1 at the tip).
"""
import math
import pathlib
import random
import struct
import sys
import zlib

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))
import bpy  # noqa: E402
import numpy as np  # noqa: E402
from mathutils import Vector, noise  # noqa: E402

import common as C  # noqa: E402

TEX = C.ROOT / "game" / "assets" / "textures" / "water"
SIZE = 1024


# ---------------------------------------------------------------- PNG out (no colour management)
def write_png(path, rgba):
    """rgba: uint8 array (h, w, 4), row 0 = top of the image."""
    h, w, _ = rgba.shape
    raw = b"".join(b"\x00" + rgba[y].tobytes() for y in range(h))
    def chunk(tag, data):
        return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF)
    png = b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 6, 0, 0, 0))
    png += chunk(b"IDAT", zlib.compress(raw, 9)) + chunk(b"IEND", b"")
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(png)
    print(f"  {path.relative_to(C.ROOT)}  {w}x{h}")


def to8(a):
    return np.clip(np.round(a * 255.0), 0, 255).astype(np.uint8)


# ---------------------------------------------------------------- Cycles bakes of tiling noise
def _torus(nt, ru, rv, off):
    """Node sockets (vector xyz, w) of the torus point for the plane's UV: radius ru around u, rv around v."""
    uv = nt.nodes.new("ShaderNodeTexCoord").outputs["UV"]
    sep = nt.nodes.new("ShaderNodeSeparateXYZ")
    nt.links.new(uv, sep.inputs[0])

    def trig(src, fn, r, add):
        m = nt.nodes.new("ShaderNodeMath")
        m.operation = "MULTIPLY"
        m.inputs[1].default_value = math.tau
        nt.links.new(src, m.inputs[0])
        f = nt.nodes.new("ShaderNodeMath")
        f.operation = fn
        nt.links.new(m.outputs[0], f.inputs[0])
        s = nt.nodes.new("ShaderNodeMath")
        s.operation = "MULTIPLY_ADD"
        s.inputs[1].default_value = r
        s.inputs[2].default_value = add
        nt.links.new(f.outputs[0], s.inputs[0])
        return s.outputs[0]

    x = trig(sep.outputs["X"], "COSINE", ru, off[0])
    y = trig(sep.outputs["X"], "SINE", ru, off[1])
    z = trig(sep.outputs["Y"], "COSINE", rv, off[2])
    w = trig(sep.outputs["Y"], "SINE", rv, off[3])
    comb = nt.nodes.new("ShaderNodeCombineXYZ")
    nt.links.new(x, comb.inputs[0])
    nt.links.new(y, comb.inputs[1])
    nt.links.new(z, comb.inputs[2])
    return comb.outputs[0], w


def _layer(nt, spec):
    """One tiling greyscale layer: spec = (type, ru, rv, scale, detail/randomness, seed[, feature])."""
    typ, ru, rv, scale, detail, seed = spec[:6]
    rnd = random.Random(seed)
    off = [rnd.uniform(-50, 50) for _ in range(4)]
    vec, w = _torus(nt, ru, rv, off)
    if typ == "noise":
        n = nt.nodes.new("ShaderNodeTexNoise")
        n.noise_dimensions = "4D"
        n.inputs["Scale"].default_value = scale
        n.inputs["Detail"].default_value = detail
        n.inputs["Roughness"].default_value = 0.55
        out = n.outputs["Fac"]
    else:
        n = nt.nodes.new("ShaderNodeTexVoronoi")
        n.voronoi_dimensions = "4D"
        n.feature = spec[6]
        n.inputs["Scale"].default_value = scale
        n.inputs["Randomness"].default_value = detail
        out = n.outputs["Distance"]
    nt.links.new(vec, n.inputs["Vector"])
    nt.links.new(w, n.inputs["W"])
    return out


def bake_layers(specs):
    """Bakes up to three tiling layers into one RGB emission bake. Returns [h, w] float arrays, row 0 = top."""
    C.reset()
    scene = bpy.context.scene
    scene.render.engine = "CYCLES"
    scene.cycles.device = "CPU"
    scene.cycles.samples = 1
    scene.cycles.seed = 0
    scene.render.bake.margin = 0
    bpy.ops.mesh.primitive_plane_add(size=2.0)
    plane = C.active()
    mat = bpy.data.materials.new("Bake")
    mat.use_nodes = True
    nt = mat.node_tree
    nt.nodes.clear()
    outs = [_layer(nt, s) for s in specs]
    comb = nt.nodes.new("ShaderNodeCombineColor")
    for i, o in enumerate(outs):
        nt.links.new(o, comb.inputs[i])
    em = nt.nodes.new("ShaderNodeEmission")
    nt.links.new(comb.outputs[0], em.inputs["Color"])
    mo = nt.nodes.new("ShaderNodeOutputMaterial")
    nt.links.new(em.outputs[0], mo.inputs["Surface"])
    img = bpy.data.images.new("bake", SIZE, SIZE, float_buffer=True, alpha=False)
    img.colorspace_settings.name = "Non-Color"
    tn = nt.nodes.new("ShaderNodeTexImage")
    tn.image = img
    nt.nodes.active = tn
    plane.data.materials.append(mat)
    bpy.ops.object.select_all(action="DESELECT")
    plane.select_set(True)
    bpy.context.view_layer.objects.active = plane
    bpy.ops.object.bake(type="EMIT")
    px = np.array(img.pixels[:], dtype=np.float32).reshape(SIZE, SIZE, 4)[::-1]   # Blender rows run bottom-up
    return [px[:, :, i].copy() for i in range(len(specs))]


def norm01(a):
    lo, hi = np.percentile(a, 0.5), np.percentile(a, 99.5)
    return np.clip((a - lo) / max(hi - lo, 1e-6), 0.0, 1.0)


def stretch(a):
    """Full-range 0..1 without clipping (no flat plateaus in a height field)."""
    return (a - a.min()) / max(float(a.max() - a.min()), 1e-6)


def ridged(a):
    return 1.0 - np.abs(norm01(a) * 2.0 - 1.0)


def make_water_normal():
    swell, mid, fine = bake_layers([
        ("noise", 1.0, 0.62, 0.9, 1.0, 11),    # long swells, stretched along the flow (v)
        ("noise", 1.0, 1.0, 2.2, 1.0, 12),     # mid ripples
        ("noise", 1.0, 1.0, 5.0, 1.0, 13),     # capillary ripples (sharpened below)
    ])
    # weights fall with the frequency so each scale adds about the same slope
    h = stretch(swell) * 1.0 + stretch(mid) * 0.34 + (1.0 - np.abs(stretch(fine) * 2.0 - 1.0)) ** 1.5 * 0.08
    h = stretch(h)
    # periodic central differences (the tile wraps), in height per tile width
    dx = (np.roll(h, -1, axis=1) - np.roll(h, 1, axis=1)) * 0.5 * SIZE
    dy = (np.roll(h, -1, axis=0) - np.roll(h, 1, axis=0)) * 0.5 * SIZE
    k = 0.75 / max(np.percentile(np.hypot(dx, dy), 95), 1e-6)   # 95% of the surface tilts < ~37°
    # image rows run down while the tile's v (along the flow) runs down too: y = -d/drow keeps +y "up the image"
    n = np.stack([-dx * k, dy * k, np.ones_like(h)], axis=-1)
    n /= np.linalg.norm(n, axis=-1, keepdims=True)
    rgba = np.concatenate([to8(n * 0.5 + 0.5), to8(h)[..., None]], axis=-1)
    write_png(TEX / "water_normal.png", rgba)


def make_water_foam():
    lace, streak, mask = bake_layers([
        ("voronoi", 1.0, 1.0, 2.6, 1.0, 21, "DISTANCE_TO_EDGE"),   # foam lace along the cell edges
        ("noise", 1.0, 0.16, 3.4, 4.0, 22),                        # long streaks along the flow
        ("noise", 1.0, 1.0, 1.1, 3.0, 23),                         # broad patch mask
    ])
    bubbles, grain, _ = bake_layers([
        ("voronoi", 1.0, 1.0, 9.0, 1.0, 24, "F1"),
        ("noise", 1.0, 1.0, 8.0, 2.0, 25),
        ("noise", 1.0, 1.0, 1.0, 1.0, 26),
    ])
    g = norm01(grain)
    lace_v = (1.0 - np.clip(norm01(lace) * 3.2, 0.0, 1.0)) ** 1.4          # bright thin lines at the cell edges
    lace_v = np.clip(lace_v * (0.55 + 0.45 * g) + (g - 0.5) * 0.25, 0.0, 1.0)
    streak_v = ridged(streak) ** 3.0
    bub = (1.0 - np.clip(norm01(bubbles) * 2.2, 0.0, 1.0)) ** 2.0
    rgba = np.stack([to8(lace_v), to8(norm01(streak_v)), to8(norm01(bub)), to8(norm01(mask))], axis=-1)
    write_png(TEX / "water_foam.png", rgba)


def make_reed_atlas():
    """Four 256 px columns, each a fan of tapered, curving blades rooted at the bottom row."""
    w, h = 1024, 1024
    rgba = np.zeros((h, w, 4), dtype=np.float32)
    rnd = random.Random(31)
    ys = np.arange(h, dtype=np.float32)
    for col in range(4):
        x0 = col * 256
        blades = 7 if col < 3 else 11
        for b in range(blades):
            base = x0 + 128 + rnd.uniform(-60, 60)
            lean = rnd.uniform(-70, 70) * (1.3 if col == 3 else 1.0)
            top = rnd.uniform(0.02, 0.35) * h if col < 3 else rnd.uniform(0.35, 0.6) * h
            width = rnd.uniform(7.0, 12.0) if col < 3 else rnd.uniform(4.0, 7.0)
            shade = rnd.uniform(0.75, 1.0)
            t = np.clip((h - 1 - ys) / (h - 1 - top), 0.0, 1.0)       # 0 at the root, 1 at the tip
            live = ys >= top
            cx = base + lean * t ** 2
            hw = width * (1.0 - t) ** 0.8 + 0.6
            for y in np.nonzero(live)[0]:
                lo, hi = int(cx[y] - hw[y] - 2), int(cx[y] + hw[y] + 2)
                xs = np.arange(max(lo, x0), min(hi, x0 + 256))
                if xs.size == 0:
                    continue
                cov = np.clip(hw[y] - np.abs(xs + 0.5 - cx[y]), 0.0, 1.0)
                mid = 1.0 - np.abs(xs + 0.5 - cx[y]) / max(hw[y], 0.5)       # midrib highlight
                tt = t[y]
                col_rgb = np.array([0.55 + 0.25 * tt, 0.66 + 0.18 * tt, 0.42 + 0.1 * tt]) * shade
                col_rgb = col_rgb[None, :] * (0.82 + 0.18 * mid[:, None])
                a = rgba[y, xs, 3:4]
                rgba[y, xs, :3] = rgba[y, xs, :3] * (1.0 - cov[:, None]) + col_rgb * cov[:, None]
                rgba[y, xs, 3] = np.maximum(a[:, 0], cov)
    # darker, wetter roots
    root = np.clip((ys - h * 0.8) / (h * 0.2), 0.0, 1.0)[:, None, None]
    rgba[..., :3] *= 1.0 - 0.35 * root
    write_png(TEX / "reed_atlas.png", to8(rgba))


# ---------------------------------------------------------------- models
def export_glb(name):
    out = C.MODELS / "props"
    out.mkdir(parents=True, exist_ok=True)
    path = out / f"{name}.glb"
    bpy.ops.object.select_all(action="SELECT")
    bpy.ops.export_scene.gltf(filepath=str(path), export_format="GLB", use_selection=True, export_apply=True,
                              export_yup=True, export_vertex_color="ACTIVE")
    print(f"  props/{name}.glb  tris={C.tri_count()}")


def colour_layer(obj, fn):
    """Per-vertex colour attribute 'Col' (point domain) from fn(co, normal, hz) -> (r, g, b)."""
    me = obj.data
    attr = me.color_attributes.new("Col", "FLOAT_COLOR", "POINT")
    me.color_attributes.active_color = attr
    zs = [v.co.z for v in me.vertices]
    zmin, zmax = min(zs), max(zs)
    for v in me.vertices:
        hz = (v.co.z - zmin) / max(zmax - zmin, 1e-6)
        r, g, b = fn(v.co, v.normal, hz)
        attr.data[v.index].color = (r, g, b, 1.0)


def vc_material(name, color, rough):
    """Material that reads the colour attribute (so any glTF exporter keeps it)."""
    m = C.material(name, color, rough=rough)
    nt = m.node_tree
    ca = nt.nodes.new("ShaderNodeVertexColor")
    ca.layer_name = "Col"
    mix = nt.nodes.new("ShaderNodeMix")
    mix.data_type = "RGBA"
    mix.blend_type = "MULTIPLY"
    mix.inputs["Factor"].default_value = 0.0      # the shape's colour, the attribute only rides along
    mix.inputs["A"].default_value = (*color, 1.0)
    nt.links.new(ca.outputs["Color"], mix.inputs["B"])
    nt.links.new(mix.outputs["Result"], nt.nodes["Principled BSDF"].inputs["Base Color"])
    return m


def smoothstep(a, b, x):
    t = min(max((x - a) / (b - a), 0.0), 1.0)
    return t * t * (3 - 2 * t)


def rock_colours(seed):
    off = Vector((seed * 3.1, seed * 1.7, seed * 2.3))

    def fn(co, nrm, hz):
        n1 = noise.noise(co * 2.4 + off)
        n2 = noise.noise(co * 5.0 + off * 2.0)
        wet = 1.0 - smoothstep(0.26, 0.40, hz + n1 * 0.08)
        band = smoothstep(0.30, 0.42, hz + n1 * 0.05) * (1.0 - smoothstep(0.50, 0.66, hz + n2 * 0.06))
        top = smoothstep(0.55, 0.9, nrm.z) * 0.55
        moss = min(1.0, (band + top) * smoothstep(-0.25, 0.25, n1 + n2 * 0.5))
        cavity = 0.78 + 0.22 * smoothstep(-0.4, 0.4, n2)
        return wet, moss, cavity
    return fn


def worn_stone(r, scale, seed, loc=(0, 0, 0)):
    o = C.add_ico(r, 4, loc=loc)
    o.scale = scale
    C.apply_transforms(o)
    C.displace(o, strength=0.16 * r, scale=0.8 / r, seed=seed)
    C.displace(o, strength=0.035 * r, scale=2.4 / r, seed=seed + 7)
    me = o.data
    for v in me.vertices:   # a flatter, sanded underside
        if v.co.z < loc[2] - scale[2] * r * 0.45:
            v.co.z = loc[2] - scale[2] * r * 0.45 + (v.co.z - (loc[2] - scale[2] * r * 0.45)) * 0.35
    me.update()
    return o


def river_rock(name, parts, seed):
    """parts: [(radius, (sx, sy, sz), (x, y, z))]: one or more smooth stones, sunk 25% into the ground."""
    C.reset()
    objs = [worn_stone(r, sc, seed + i * 5, loc) for i, (r, sc, loc) in enumerate(parts)]
    o = C.join(objs, "Rock") if len(objs) > 1 else objs[0]
    o.name = "Rock"
    C.decimate(o, 0.35)
    C.shade_smooth(o)
    zs = [v.co.z for v in o.data.vertices]
    sink = min(zs) + (max(zs) - min(zs)) * 0.22
    for v in o.data.vertices:
        v.co.z -= sink
    o.data.update()
    colour_layer(o, rock_colours(seed))
    C.assign(o, vc_material("RiverRock", (0.62, 0.6, 0.56), 0.6))
    export_glb(name)


def reed_card(rnd, col, height, width, yaw, lean, base):
    """A vertical card (4 bands, bent outward with height) using atlas column col."""
    me = bpy.data.meshes.new("card")
    verts, faces, uvs = [], [], []
    seg = 4
    d = Vector((math.cos(yaw), math.sin(yaw), 0.0))      # along the card
    out = Vector((-math.sin(yaw), math.cos(yaw), 0.0))   # the way it leans
    for i in range(seg + 1):
        t = i / seg
        c = Vector(base) + out * lean * t * t + Vector((0, 0, height * t))
        verts += [c - d * width * 0.5, c + d * width * 0.5]
        uvs += [(col * 0.25, t), ((col + 1) * 0.25, t)]
    for i in range(seg):
        k = i * 2
        faces.append((k, k + 1, k + 3, k + 2))
    me.from_pydata([tuple(v) for v in verts], [], faces)
    uv = me.uv_layers.new(name="UVMap")
    for poly in me.polygons:
        for li in poly.loop_indices:
            uv.data[li].uv = uvs[me.loops[li].vertex_index]
    o = bpy.data.objects.new("card", me)
    bpy.context.collection.objects.link(o)
    return o


def reeds():
    C.reset()
    rnd = random.Random(41)
    cards = []
    for k in range(8):
        yaw = k / 8 * math.pi + rnd.uniform(-0.2, 0.2)
        base = (rnd.uniform(-0.18, 0.18), rnd.uniform(-0.18, 0.18), -0.05)
        col = 3 if k % 4 == 3 else k % 3
        h = rnd.uniform(1.15, 1.7) if col < 3 else rnd.uniform(0.6, 0.85)
        cards.append(reed_card(rnd, col, h, rnd.uniform(0.5, 0.7), yaw, rnd.uniform(0.08, 0.28) * rnd.choice((-1, 1)), base))
    o = C.join(cards, "Reeds")
    o.name = "Reeds"
    mat = bpy.data.materials.new("Reed")
    mat.use_nodes = True
    o.data.materials.append(mat)
    heads = []
    for k in range(3):
        a = rnd.uniform(0, math.tau)
        x, y = math.cos(a) * rnd.uniform(0.05, 0.22), math.sin(a) * rnd.uniform(0.05, 0.22)
        h = rnd.uniform(1.45, 1.9)
        tilt = (rnd.uniform(-0.12, 0.12), rnd.uniform(-0.12, 0.12), 0)
        stalk = C.add_cyl(r=0.012, depth=h, verts=4, loc=(x, y, h * 0.5), rot=tilt)
        head = C.add_cyl(r=0.038, depth=0.24, verts=6, loc=(x + tilt[1] * (h - 0.2), y - tilt[0] * (h - 0.2), h - 0.2), rot=tilt)
        tip = C.add_cyl(r=0.006, depth=0.16, verts=3, loc=(x + tilt[1] * h, y - tilt[0] * h, h + 0.02), rot=tilt)
        heads += [stalk, head, tip]
    ho = C.join(heads, "Cattails")
    C.shade_smooth(ho)
    C.assign(ho, C.material("ReedHead", (0.36, 0.22, 0.12), rough=0.85))
    zmax = max(max(v.co.z for v in o.data.vertices), max(v.co.z for v in ho.data.vertices))
    for ob in (o, ho):
        colour_layer(ob, lambda co, nrm, hz: (max(0.0, co.z / zmax) ** 1.6, 0.0, 0.0))
    export_glb("reeds")


def make_models():
    river_rock("river_rock_a", [(0.55, (1.0, 0.85, 0.62), (0, 0, 0))], 3)
    river_rock("river_rock_b", [(0.7, (1.25, 0.82, 0.38), (0, 0, 0))], 7)
    river_rock("river_rock_c", [(0.42, (1.0, 0.9, 0.7), (-0.25, 0.05, 0)), (0.3, (1.1, 0.85, 0.6), (0.38, 0.12, -0.04)),
                                (0.2, (1.0, 1.0, 0.65), (0.05, -0.42, -0.06))], 11)
    reeds()


def make_textures():
    make_water_normal()
    make_water_foam()
    make_reed_atlas()


if __name__ == "__main__":
    want = set(sys.argv[1:]) or {"textures", "models"}
    if "textures" in want:
        make_textures()
    if "models" in want:
        make_models()
