"""v4.2 market and shops (spec v4.2 §7b): detailed replacements for the Nova Terra market props and new
models for the plaza's shop facilities, in the Arcadia's design language (layered panels, greebles,
glow trim) where they are machines, in wood and cloth where they are stalls.

Run: /root/tools/bpyenv/bin/python tools/blender/gen_v42_market.py [name ...]
  stall crate_stack fruit_basket holo_sign workshop specimen_lab mission_board   (no names = all)
Output: game/assets/models/market/<name>.glb

Same file names, size, origin and footprint as the v3 props (market.gd's obstacle lists and the crowd
tests depend on them; the script checks each bounding box against the v3 one):
  stall         x +-1.68, y -1.93 .. 1.27, z 0 .. 2.71   (the counter faces -Y = Godot +Z)
  crate_stack   x -0.83 .. 1.41, y -0.91 .. 0.51, z 0 .. 1.51
  fruit_basket  x, y +-0.41, z 0 .. 0.76
  holo_sign     x +-0.75, y +-0.32, z 0 .. 2.99
The market recolours each stall (ModelLib.recolor: every surface becomes a flat colour of its material;
"Cloth" takes the stall's colour, "Glow" the lantern glow), so the stall's detail is in its geometry:
plank counters, a draped striped awning with sagging stripes and a scalloped valance, goods, lamps.
The other props keep their materials: they carry small textures generated here (wood planks, painted
metal panels, holo screens; 512 x 512, VRAM-compressed on import) and Godot generates their mesh LODs.
Shop facilities (new, placed by novaterra.gd next to the NPCs):
  mission_board  Elena's mission board: a holo board on posts with a console and a canopy (2.6 x 0.9 m)
  workshop       Victor's workshop: an open booth, workbench, tool wall, crane arm, barrels (3.2 x 2.0 m)
  specimen_lab   the specimen lab: a round counter of specimen tanks under the hovering drone (r 1.25 m)
Deterministic: fixed seeds. All designs are original.
"""
import math
import pathlib
import random
import sys

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))
import bpy  # noqa: E402
import numpy as np  # noqa: E402
from mathutils import Matrix, Vector  # noqa: E402

import common as C  # noqa: E402
import gen_v3_assets as V  # noqa: E402
from gen_v3_assets import MB, beam, box, cyl, ico, lathe, sphere, tube, xform  # noqa: E402

TEX = pathlib.Path("/tmp/market_tex")
TAU = math.tau
V1_BOX = {   # the v3 props' bounding boxes (Blender x, y, z min / max)
    "stall": ((-1.68, -1.929, 0.0), (1.68, 1.273, 2.707)),
    "crate_stack": ((-0.832, -0.906, 0.0), (1.406, 0.509, 1.505)),
    "fruit_basket": ((-0.41, -0.41, 0.0), (0.41, 0.41, 0.755)),
    "holo_sign": ((-0.75, -0.32, 0.0), (0.75, 0.32, 2.99)),
}
REPORT = []


# ================================================================== textures (numpy, seeded)
def _save(name, arr, non_color=False):
    TEX.mkdir(parents=True, exist_ok=True)
    h, w = arr.shape[:2]
    img = bpy.data.images.new(name, w, h, alpha=False)
    if non_color:
        img.colorspace_settings.name = "Non-Color"
    rgba = np.ones((h, w, 4), dtype=np.float32)
    rgba[:, :, :3] = np.clip(arr[::-1], 0, 1)
    img.pixels.foreach_set(rgba.ravel())
    img.filepath_raw = str(TEX / f"{name}.png")
    img.file_format = "PNG"
    img.save()
    img.pack()
    return img


def _noise2(n, seed, scale):
    """Tileable smooth value noise on an n x n grid, cells of `scale` px."""
    rng = np.random.default_rng(seed)
    g = max(2, n // scale)
    v = rng.random((g, g))
    y, x = np.mgrid[0:n, 0:n] / n * g
    x0, y0 = np.floor(x).astype(int), np.floor(y).astype(int)
    fx, fy = x - x0, y - y0
    fx, fy = fx * fx * (3 - 2 * fx), fy * fy * (3 - 2 * fy)
    a, b = v[y0 % g, x0 % g], v[y0 % g, (x0 + 1) % g]
    c, d = v[(y0 + 1) % g, x0 % g], v[(y0 + 1) % g, (x0 + 1) % g]
    return (a * (1 - fx) + b * fx) * (1 - fy) + (c * (1 - fx) + d * fx) * fy


def _normal_from_height(h, strength=2.0):
    gy, gx = np.gradient(h)
    nx, ny = -gx * strength, gy * strength
    nz = np.ones_like(h)
    L = np.sqrt(nx * nx + ny * ny + nz * nz)
    return np.stack([nx / L * 0.5 + 0.5, ny / L * 0.5 + 0.5, nz / L * 0.5 + 0.5], axis=2)


def tex_wood(seed=1, n=512, base=(0.50, 0.33, 0.19)):
    """Planks with grain, knots and gaps: albedo (sRGB) and a tangent-space normal map."""
    y, x = np.mgrid[0:n, 0:n] / n
    planks = 4
    pid = np.floor(y * planks)
    rng = np.random.default_rng(seed)
    tone = rng.uniform(0.78, 1.12, planks)[pid.astype(int)]
    warp = _noise2(n, seed + 1, 64) * 0.08
    grain = np.sin((y * planks * 9.0 + warp * 60 + _noise2(n, seed + 2, 16) * 0.6) * TAU) * 0.5 + 0.5
    fine = _noise2(n, seed + 3, 4)
    gap = np.abs((y * planks) % 1.0 - 0.5) > 0.485
    alb = np.array(base)[None, None, :] * (tone * (0.82 + 0.18 * grain) * (0.9 + 0.1 * fine))[:, :, None]
    alb[gap] *= 0.35
    h = grain * 0.4 + fine * 0.2 - gap.astype(float) * 2.0
    return alb, _normal_from_height(h, 3.0)


def tex_metal(seed=2, n=512, base=(0.42, 0.45, 0.5), stripe=None):
    """Painted metal panels: panel seams, rivets, chipped edges, grime; optional hazard stripe band."""
    y, x = np.mgrid[0:n, 0:n] / n
    rng = np.random.default_rng(seed)
    cells = 4
    cx, cy = (x * cells) % 1.0, (y * cells) % 1.0
    seam = (np.minimum(cx, 1 - cx) < 0.012) | (np.minimum(cy, 1 - cy) < 0.012)
    riv = ((np.abs(cx - 0.05) < 0.012) | (np.abs(cx - 0.95) < 0.012)) & ((np.abs(cy - 0.1) < 0.012) | (np.abs(cy - 0.9) < 0.012))
    tone = rng.uniform(0.9, 1.08, (cells, cells))[(y * cells).astype(int) % cells, (x * cells).astype(int) % cells]
    grime = _noise2(n, seed + 1, 96)
    chip = _noise2(n, seed + 2, 12) > 0.82
    alb = np.array(base)[None, None, :] * (tone * (0.85 + 0.2 * grime))[:, :, None]
    if stripe is not None:
        band = (y > 0.86)
        diag = (((x + y) * 10) % 1.0) < 0.5
        alb[band & diag] = (0.85, 0.55, 0.1)
        alb[band & ~diag] = (0.05, 0.05, 0.05)
    alb[chip] = alb[chip] * 0.4 + 0.35
    alb[seam] *= 0.3
    alb[riv] = (0.6, 0.6, 0.62)
    h = -seam.astype(float) * 1.5 + riv.astype(float) * 1.0 + grime * 0.1
    return alb, _normal_from_height(h, 2.5)


def tex_screen(kind, seed=3, n=512):
    """Emissive screen: 'board' = mission cards, 'holo' = a shop sign's glyph bars, 'lab' = readouts."""
    y, x = np.mgrid[0:n, 0:n] / n
    rng = np.random.default_rng(seed)
    out = np.zeros((n, n, 3))
    scan = 0.85 + 0.15 * (np.sin(y * n * 1.2) > 0)
    if kind == "board":
        out[:] = (0.0, 0.03, 0.05)
        for i in range(3):
            for j in range(2):
                x0, y0 = 0.05 + i * 0.31, 0.08 + j * 0.46
                card = (x > x0) & (x < x0 + 0.28) & (y > y0) & (y < y0 + 0.4)
                col = np.array([(0.2, 0.85, 1.0), (1.0, 0.72, 0.2), (0.4, 1.0, 0.6)][(i + j) % 3])
                out[card] = col * 0.25
                edge = card & ((x < x0 + 0.006) | (x > x0 + 0.274) | (y < y0 + 0.006) | (y > y0 + 0.394))
                out[edge] = col
                for k in range(5):
                    ln = card & (y > y0 + 0.05 + k * 0.065) & (y < y0 + 0.075 + k * 0.065) & \
                        (x < x0 + 0.03 + rng.uniform(0.12, 0.24))
                    out[ln] = col * 0.9
    elif kind == "holo":
        out[:] = (0.0, 0.05, 0.07)
        for k in range(4):
            y0 = 0.15 + k * 0.2
            w = rng.uniform(0.35, 0.8)
            bar = (y > y0) & (y < y0 + 0.08) & (x > 0.1) & (x < 0.1 + w)
            out[bar] = (0.25, 0.9, 1.0)
        ring = np.abs(np.hypot(x - 0.83, y - 0.5) - 0.1) < 0.012
        out[ring] = (1.0, 0.75, 0.3)
    else:
        out[:] = (0.0, 0.04, 0.03)
        t = x * 6
        wave = np.abs(y - (0.7 + 0.12 * np.sin(t * 3.0 + 1.0) * np.cos(t))) < 0.008
        out[wave] = (0.3, 1.0, 0.6)
        for k in range(6):
            bar = (x > 0.08 + k * 0.14) & (x < 0.18 + k * 0.14) & (y < 0.1 + 0.4 * rng.random())
            out[bar & (y > 0.08)] = (0.25, 0.8, 1.0)
    return out * scan[:, :, None]


# ================================================================== materials
def tex_material(name, alb, nrm, rough=0.7, metal=0.0, emit=None, emit_strength=1.0):
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    nt = m.node_tree
    b = nt.nodes["Principled BSDF"]
    ta = nt.nodes.new("ShaderNodeTexImage")
    ta.image = alb
    nt.links.new(ta.outputs["Color"], b.inputs["Base Color"])
    if nrm is not None:
        tn = nt.nodes.new("ShaderNodeTexImage")
        tn.image = nrm
        nm = nt.nodes.new("ShaderNodeNormalMap")
        nt.links.new(tn.outputs["Color"], nm.inputs["Color"])
        nt.links.new(nm.outputs[0], b.inputs["Normal"])
    b.inputs["Roughness"].default_value = rough
    b.inputs["Metallic"].default_value = metal
    if emit is not None:
        te = nt.nodes.new("ShaderNodeTexImage")
        te.image = emit
        nt.links.new(te.outputs["Color"], b.inputs["Emission Color"])
        b.inputs["Emission Strength"].default_value = emit_strength
    return m


def mat(name, col, rough=0.7, metal=0.0):
    return C.material(name, col, rough=rough, metal=metal)


def glowm(name, col, strength=2.5):
    return C.material(name, col, rough=0.35, emit=col, emit_strength=strength)


class Tex:
    """The shared textures, made once per run."""
    _cache = {}

    @classmethod
    def get(cls, key):
        if key not in cls._cache:
            if key == "wood":
                a, n = tex_wood(1)
            elif key == "wood_dark":
                a, n = tex_wood(4, base=(0.30, 0.19, 0.11))
            elif key == "metal":
                a, n = tex_metal(2)
            elif key == "metal_stripe":
                a, n = tex_metal(5, base=(0.38, 0.40, 0.44), stripe=True)
            elif key == "metal_teal":
                a, n = tex_metal(6, base=(0.12, 0.36, 0.40))
            else:
                a, n = tex_screen(key.split("_")[1]), None
            cls._cache[key] = (_save(f"{key}_albedo", a), _save(f"{key}_normal", n, True) if n is not None else None)
        return cls._cache[key]


def wood_mat(name="Wood", dark=False, rough=0.75):
    a, n = Tex.get("wood_dark" if dark else "wood")
    return tex_material(name, a, n, rough)


def metal_mat(name="Metal", kind="metal", rough=0.45, metal=0.6):
    a, n = Tex.get(kind)
    return tex_material(name, a, n, rough, metal)


def screen_mat(name, kind, strength=2.2):
    a, _ = Tex.get("screen_" + kind)
    m = tex_material(name, a, None, 0.25, 0.0, emit=a, emit_strength=strength)
    return m


# ================================================================== helpers
def plank_panel(b, c, w, h, t, material, n, axis="x", gap=0.006, rng=None, rot=0.0):
    """A panel of n planks side by side (vertical planks along x when axis == 'x')."""
    for i in range(n):
        f = (i + 0.5) / n - 0.5
        jit = rng.uniform(-0.004, 0.004) if rng else 0.0
        if axis == "x":
            p = Vector((c[0] + f * w, c[1] + jit, c[2]))
            s = (w / n - gap, t, h + (rng.uniform(-0.01, 0.01) if rng else 0))
        else:
            p = Vector((c[0], c[1] + jit, c[2] + f * h))
            s = (w, t, h / n - gap)
        box(b, Matrix.Rotation(rot, 4, "Z") @ (p - Vector(c)) + Vector(c), s, material, rot=(0, 0, rot))


def crate(b, c, s, rz, wood, metal, rng, label=None, bev=0.0):
    """A plank crate: frame boards on the edges, planks between, metal corner brackets."""
    R = Matrix.Rotation(rz, 4, "Z")
    c = Vector(c)
    sx, sy, sz = s
    box(b, c, (sx - 0.03, sy - 0.03, sz - 0.03), wood, rot=(0, 0, rz), bev=bev)
    for side in (-1, 1):   # planks on the two big faces
        for i in range(3):
            z = c.z - sz / 2 + sz * (i + 0.5) / 3
            off = R @ Vector((0, side * (sy / 2 - 0.01), z - c.z))
            box(b, c + off, (sx - 0.08, 0.025, sz / 3 - 0.012), wood, rot=(0, 0, rz), bev=bev * 0.6)
            off = R @ Vector((side * (sx / 2 - 0.01), 0, z - c.z))
            box(b, c + off, (0.025, sy - 0.08, sz / 3 - 0.012), wood, rot=(0, 0, rz), bev=bev * 0.6)
    for dx in (-1, 1):   # frame boards on the vertical edges
        for dy in (-1, 1):
            off = R @ Vector((dx * (sx / 2 - 0.02), dy * (sy / 2 - 0.02), 0))
            box(b, c + off, (0.05, 0.05, sz), wood, rot=(0, 0, rz), bev=bev)
            for dz in (-1, 1):   # corner brackets
                off2 = R @ Vector((dx * (sx / 2 - 0.015), dy * (sy / 2 - 0.015), dz * (sz / 2 - 0.05)))
                box(b, c + off2, (0.07, 0.07, 0.1), metal, rot=(0, 0, rz), bev=bev)
    box(b, c + Vector((0, 0, sz / 2 - 0.004)), (sx - 0.06, sy - 0.06, 0.02), wood, rot=(0, 0, rz), bev=bev * 0.6)
    if label is not None:
        box(b, c + R @ Vector((0, -sy / 2 - 0.006, 0.02)), (sx * 0.42, 0.01, sz * 0.2), label, rot=(0, 0, rz))


def sack(b, c, r, h, cloth, fill, rng):
    """A filled cloth sack with a rolled rim and a heap of spice."""
    def k(j, i):
        return 1.0 + 0.06 * math.sin(j * 1.7 + i * 2.3 + rng.uniform(0, 3))
    prof = [(0.0, 0.0), (r * 0.8, 0.0), (r, h * 0.12), (r * 1.05, h * 0.5), (r * 0.98, h * 0.85), (r * 1.1, h * 0.95),
            (r * 1.12, h * 1.02), (r * 0.98, h * 1.0), (r * 0.9, h * 0.92), (0.0, h * 0.92)]
    lathe(b, prof, cloth, n=10, M=xform(c), k=k)
    sphere(b, Vector(c) + Vector((0, 0, h * 0.93)), (r * 0.9, r * 0.9, r * 0.35), fill, seg=8, rings=3)


def jar(b, c, r, h, glass_m, fill_m, lid_m, n=8):
    lathe(b, [(0.0, 0.0), (r, 0.0), (r, h * 0.8), (r * 0.7, h * 0.9), (r * 0.7, h), (0.0, h)], glass_m, n=n, M=xform(c))
    lathe(b, [(r * 1.01, h * 0.12), (r * 1.01, h * 0.6)], fill_m, n=n, M=xform(c), cap=False)
    lathe(b, [(0.0, h - 0.002), (r * 0.78, h - 0.002), (r * 0.8, h + 0.03), (0.0, h + 0.035)], lid_m, n=n, M=xform(c))


def finish(name, budget=None, check=None, tol=0.03):
    objs = [o for o in bpy.context.scene.objects if o.type == "MESH"]
    tris = C.tri_count()
    lo = Vector((1e9, 1e9, 1e9))
    hi = Vector((-1e9, -1e9, -1e9))
    for o in objs:
        for v in o.data.vertices:
            w = o.matrix_world @ v.co
            lo = Vector(map(min, lo, w))
            hi = Vector(map(max, hi, w))
    print(f"[market] {name}: tris={tris} bbox ({lo.x:.3f},{lo.y:.3f},{lo.z:.3f})..({hi.x:.3f},{hi.y:.3f},{hi.z:.3f})")
    if check:
        a, b_ = check
        err = max(max(abs(lo[i] - a[i]), abs(hi[i] - b_[i])) for i in range(3))
        assert err <= tol, f"{name}: bounding box moved by {err:.3f} m (the crowd and the obstacle lists depend on it)"
    if budget:
        assert tris <= budget, f"{name}: {tris} triangles over {budget}"
    REPORT.append((name, tris))
    for o in objs:
        for p in o.data.polygons:
            p.use_smooth = False
        uvs = o.data.uv_layers
        if len(uvs) == 0:
            bpy.ops.object.select_all(action="DESELECT")
            o.select_set(True)
            bpy.context.view_layer.objects.active = o
            bpy.ops.object.mode_set(mode="EDIT")
            bpy.ops.mesh.select_all(action="SELECT")
            bpy.ops.uv.cube_project(cube_size=0.8, correct_aspect=True, scale_to_bounds=False)
            bpy.ops.object.mode_set(mode="OBJECT")
        bpy.ops.object.select_all(action="DESELECT")
        o.select_set(True)
        bpy.context.view_layer.objects.active = o
        bpy.ops.object.shade_smooth_by_angle(angle=math.radians(35))
    out = C.MODELS / "market"
    out.mkdir(parents=True, exist_ok=True)
    bpy.ops.object.select_all(action="SELECT")
    bpy.ops.export_scene.gltf(filepath=str(out / f"{name}.glb"), export_format="GLB", use_selection=True, export_apply=True,
                              export_yup=True, export_tangents=True, export_image_format="AUTO")


# ================================================================== the stall (flat colours: the market recolours it)
def stall():
    """3.4 x 3.2 m stall: timber posts on steel feet, a plank counter with a glowing lip, a back shelf of
    goods, a draped striped awning ("Cloth" stripes take the stall colour, "Canvas" stays cream) that
    sags between its ribs, a scalloped valance, hanging lamps, a sign board, crates, sacks and jars."""
    C.reset()
    rng = random.Random(7)
    wood = mat("Wood", (0.20, 0.105, 0.05), 0.8)
    wood_d = mat("WoodDark", (0.085, 0.045, 0.02), 0.8)
    metal = mat("Metal", (0.30, 0.32, 0.35), 0.4, 0.6)
    dark = mat("Dark", (0.025, 0.025, 0.03), 0.6)
    panel = mat("Panel", (0.04, 0.13, 0.18), 0.6)
    cloth = mat("Cloth", (0.92, 0.36, 0.28), 0.85)
    canvas = mat("Canvas", (0.78, 0.72, 0.58), 0.85)
    sackm = mat("Sack", (0.42, 0.30, 0.16), 0.95)
    jarm = mat("Jar", (0.25, 0.45, 0.55), 0.15)
    spices = [mat("Spice", (0.80, 0.25, 0.03), 0.95), mat("SpiceRed", (0.45, 0.03, 0.02), 0.95),
              mat("SpiceGreen", (0.15, 0.27, 0.04), 0.95), mat("SpiceGold", (0.75, 0.50, 0.06), 0.95)]
    gl = glowm("Glow", (1.0, 0.82, 0.45), 2.5)
    fruit = glowm("GlowFruit", (1.0, 0.6, 0.25), 1.6)
    b = MB()
    # posts on steel feet, beams, braces
    for x in (-1.42, 1.42):
        for y, h in ((-1.12, 2.22), (1.12, 2.62)):
            box(b, (x, y, h / 2), (0.1, 0.1, h), wood, bev=0.012)
            box(b, (x, y, 0.025), (0.22, 0.22, 0.05), metal)
            for dx in (-1, 1):
                for dy in (-1, 1):
                    cyl(b, (x + dx * 0.08, y + dy * 0.08, 0.05), (x + dx * 0.08, y + dy * 0.08, 0.07), 0.012, 0.012, dark, n=4)
            box(b, (x, y, 0.3), (0.12, 0.12, 0.08), metal)
        beam(b, (x, -1.12, 2.18), (x, 1.12, 2.58), 0.08, 0.08, wood, bev=0.01)
        beam(b, (x, 0.6, 2.4), (x, 1.12, 1.8), 0.05, 0.05, wood_d, bev=0.006)        # back brace
    beam(b, (-1.47, -1.12, 2.18), (1.47, -1.12, 2.18), 0.09, 0.09, wood, bev=0.01)
    beam(b, (-1.47, 1.12, 2.58), (1.47, 1.12, 2.58), 0.09, 0.09, wood, bev=0.01)
    # counter: plank front, side panels, top slab with a rounded lip, glowing strip, foot rail
    plank_panel(b, (0, -1.08, 0.47), 2.8, 0.9, 0.04, wood, 9, rng=rng)
    for x in (-1.36, 1.36):
        box(b, (x, -0.85, 0.47), (0.06, 0.48, 0.94), wood_d)
    box(b, (0, -0.86, 0.985), (2.96, 0.62, 0.06), wood_d, bev=0.02)
    cyl(b, (-1.46, -1.17, 1.0), (1.46, -1.17, 1.0), 0.035, 0.035, wood_d, n=8)
    box(b, (0, -1.13, 0.9), (2.7, 0.02, 0.035), gl)
    cyl(b, (-1.3, -1.2, 0.12), (1.3, -1.2, 0.12), 0.02, 0.02, metal, n=6)
    for x in (-1.3, 1.3):
        cyl(b, (x, -1.2, 0.12), (x, -1.1, 0.12), 0.018, 0.018, metal, n=6)
    box(b, (0, -0.84, 0.1), (2.7, 0.42, 0.04), wood_d)      # under-shelf
    for i in range(2):
        sack(b, (-0.7 + i * 1.2, -0.84, 0.12), 0.11, 0.24, sackm, spices[i % 4], rng)
    # back shelving: two shelves on brackets, jars, boxes, bottles
    for z in (0.95, 1.45):
        box(b, (0, 1.02, z), (2.7, 0.32, 0.04), wood)
        for x in (-1.2, 0.0, 1.2):
            box(b, (x, 1.1, z - 0.07), (0.04, 0.16, 0.1), metal)
    box(b, (0, 1.12, 0.45), (2.7, 0.2, 0.9), wood_d, bev=0.02)
    for i in range(5):
        x = -1.1 + i * 0.55
        jar(b, (x, 1.0, 0.97), 0.06, rng.uniform(0.14, 0.2), jarm, spices[i % 4], metal, n=6)
    for i in range(5):
        x = -1.0 + i * 0.5
        box(b, (x, 1.02, 1.47 + 0.08), (0.26, 0.2, 0.16), (wood, panel, canvas)[i % 3], rot=(0, 0, rng.uniform(-0.15, 0.15)))
        cyl(b, (x + 0.2, 1.0, 1.47), (x + 0.2, 1.0, 1.72), 0.035, 0.03, jarm, n=8)
    # goods on the counter: fruit bowl, spice sacks, a scale, jars, crystals, a cash box
    top = 1.015
    lathe(b, [(0.0, 0.0), (0.12, 0.0), (0.24, 0.09), (0.25, 0.11), (0.22, 0.1), (0.1, 0.035), (0.0, 0.035)], wood_d, n=14,
          M=xform((-0.95, -0.85, top)))
    for dx, dy, dz, r in ((0, 0, 0.1, 0.075), (0.1, 0.05, 0.085, 0.065), (-0.1, 0.04, 0.085, 0.065), (0.02, -0.1, 0.085, 0.065),
                          (0.0, 0.02, 0.19, 0.06), (-0.06, -0.06, 0.16, 0.055)):
        sphere(b, (-0.95 + dx, -0.85 + dy, top + dz), r, fruit, seg=7, rings=4)
    for i, x in enumerate((-0.45, -0.18)):
        sack(b, (x, -0.8, top), 0.1, 0.18, sackm, spices[i], rng)
    # weighing scale
    cyl(b, (0.25, -0.85, top), (0.25, -0.85, top + 0.03), 0.09, 0.09, metal, n=12)
    cyl(b, (0.25, -0.85, top + 0.03), (0.25, -0.85, top + 0.22), 0.012, 0.012, metal, n=6)
    beam(b, (0.08, -0.85, top + 0.22), (0.42, -0.85, top + 0.22), 0.015, 0.015, metal)
    for x in (0.1, 0.4):
        lathe(b, [(0.0, 0.0), (0.07, 0.0), (0.08, 0.02), (0.0, 0.02)], metal, n=10, M=xform((x, -0.85, top + 0.12)))
        cyl(b, (x, -0.85, top + 0.14), (x, -0.85, top + 0.215), 0.003, 0.003, dark, n=3)
    for i in range(3):
        jar(b, (0.6 + i * 0.16, -0.78, top), 0.055, 0.16 + 0.03 * (i % 2), jarm, spices[(i + 2) % 4], metal)
    box(b, (1.15, -0.8, top + 0.06), (0.28, 0.2, 0.12), metal, bev=0.01)
    box(b, (1.15, -0.9, top + 0.08), (0.12, 0.01, 0.04), gl)
    for i in range(3):
        ico(b, (-0.62 + i * 0.07, -0.95, top + 0.05), 0.04, gl, sub=1, scale=(0.6, 0.6, 1.4), rot=(0.3 * i, 0.2, 0))
    # awning: a draped surface from the front beam to the back beam, stripes sagging between ribs
    W, nst = 3.36, 6
    yf, zf, yb, zb = -1.46, 2.22, 1.265, 2.66
    nx, ny = 4 * nst, 8
    def awn(u, v):   # u across 0..1, v front->back 0..1
        x = -W / 2 + u * W
        y = yf + (yb - yf) * v
        z = zf + (zb - zf) * v
        sag = 0.07 * math.sin(math.pi * v) * (0.6 + 0.4 * abs(math.sin(math.pi * u * nst)))
        rip = 0.012 * math.sin(u * nst * TAU * 2 + v * 5.0) * math.sin(math.pi * v)
        return Vector((x, y, z - sag + rip + 0.045))
    verts = [awn(i / nx, j / ny) for j in range(ny + 1) for i in range(nx + 1)]
    th = 0.012
    faces, fm = [], []
    for j in range(ny):
        for i in range(nx):
            a = j * (nx + 1) + i
            faces.append((a, a + 1, a + nx + 2, a + nx + 1))
            fm.append(cloth if (i * nst // nx) % 2 == 0 else canvas)
    base = len(verts)
    verts += [p - Vector((0, 0, th)) for p in verts[:base]]
    faces += [tuple(base + k for k in reversed(f)) for f in faces[:len(fm)]]
    fm += fm[:]
    b.add(verts, faces, fm)
    for k in range(nst + 1):   # ribs under the awning
        x = -W / 2 + k * W / nst
        pts = [awn(k / nst, j / 4) - Vector((0, 0, th + 0.012)) for j in range(5)]
        tube(b, pts, 0.012, metal, n=4)
    # scalloped valance along the front edge, each tongue with a soft fold, and a fringe of tassels
    for k in range(nst):
        x0 = -W / 2 + k * W / nst
        x1 = x0 + W / nst
        m = cloth if k % 2 == 0 else canvas
        pts = [(x0 + (x1 - x0) * i / 6, i / 6) for i in range(7)]
        top_row = [Vector((x, yf - 0.005, zf + 0.04)) for x, _ in pts]
        bot_row = [Vector((x, yf - 0.02 - 0.02 * math.sin(math.pi * t), zf + 0.04 - (0.2 + 0.1 * math.sin(math.pi * t))))
                   for x, t in pts]
        vv = top_row + bot_row
        ff = [(i, i + 1, 7 + i + 1, 7 + i) for i in range(6)]
        b.add(vv, ff, m)
        b.add(vv, [tuple(reversed(f)) for f in ff], m)
        tb = bot_row[3]
        cyl(b, tb, tb - Vector((0, 0, 0.06)), 0.012, 0.004, canvas if k % 2 == 0 else cloth, n=5)
    for x in (-W / 2 - 0.005, W / 2 + 0.005):   # side flaps (short)
        pts = [awn(0.0 if x < 0 else 1.0, j / 6) for j in range(7)]
        vv = pts + [p - Vector((0, 0, 0.16)) for p in pts]
        ff = [(i, i + 1, 7 + i + 1, 7 + i) for i in range(6)]
        b.add(vv, ff, canvas)
        b.add(vv, [tuple(reversed(f)) for f in ff], canvas)
    # hanging lamps and a sign board on the front beam
    for x in (-0.75, 0.75):
        cyl(b, (x, -1.0, 2.2), (x, -1.0, 1.95), 0.006, 0.006, dark, n=3)
        lathe(b, [(0.0, 0.0), (0.09, 0.0), (0.06, 0.1), (0.02, 0.12), (0.0, 0.12)], metal, n=10, M=xform((x, -1.0, 1.83)))
        sphere(b, (x, -1.0, 1.82), 0.055, gl, seg=10, rings=6)
    for x in (-0.36, 0.36):
        cyl(b, (x, -1.17, 2.13), (x, -1.17, 1.98), 0.005, 0.005, dark, n=3)
    box(b, (0, -1.17, 1.9), (0.9, 0.035, 0.2), wood_d, bev=0.01)
    box(b, (0, -1.19, 1.9), (0.8, 0.008, 0.14), canvas)
    for i, w in enumerate((0.18, 0.3, 0.12)):
        box(b, (-0.2 + i * 0.22, -1.196, 1.9), (w * 0.7, 0.006, 0.05), (cloth, dark, cloth)[i])
    # crates by the counter (the front one sets the stall's -Y extent)
    crate(b, (1.15, -1.62, 0.25), (0.5, 0.5, 0.5), 0.2, wood, metal, rng, gl)
    crate(b, (-1.05, 0.3, 0.23), (0.46, 0.46, 0.46), -0.15, wood, metal, rng)
    crate(b, (-1.02, 0.3, 0.63), (0.34, 0.34, 0.32), 0.3, wood_d, metal, rng)
    sack(b, (1.0, 0.25, 0.0), 0.16, 0.42, sackm, spices[3], rng)
    b.build("Stall")
    finish("stall", 6500, V1_BOX["stall"])


# ================================================================== textured props (no recolour)
def crate_stack():
    C.reset()
    rng = random.Random(3)
    wood = wood_mat("Wood")
    metal = metal_mat("Metal")
    gl = glowm("Glow", (0.5, 1.0, 0.8), 2.0)
    b = MB()
    crate(b, (-0.42, 0.0, 0.4), (0.8, 0.8, 0.8), 0.0, wood, metal, rng, gl, bev=0.006)
    crate(b, (0.43, 0.05, 0.4), (0.8, 0.8, 0.8), 0.12, wood, metal, rng, bev=0.006)
    crate(b, (0.0, 0.05, 1.155), (0.7, 0.7, 0.7), -0.25, wood, metal, rng, gl, bev=0.006)
    crate(b, (1.05, -0.55, 0.25), (0.5, 0.5, 0.5), 0.5, wood, metal, rng, bev=0.006)
    # a strap over the top crate and a rope coil on the side
    tube(b, [(-0.37, 0.05, 0.8), (-0.37, 0.05, 1.49), (0.37, 0.05, 1.49), (0.37, 0.05, 0.8)], 0.012,
         mat("Strap", (0.55, 0.3, 0.1), 0.8), n=4, up=(0, 1, 0), sx=0.3, sy=1.6)
    for k in range(4):
        z = 0.06 + k * 0.045
        tube(b, [Vector((0.95 + math.cos(a) * 0.16, -0.05 + math.sin(a) * 0.16, z)) for a in np.linspace(0, TAU, 17)], 0.022,
             mat("Rope", (0.62, 0.5, 0.3), 0.95), n=5, cap0=False, cap1=False)
    b.build("Crates")
    finish("crate_stack", 5500, V1_BOX["crate_stack"])


def fruit_basket():
    """A woven basket (over-under strands round upright stakes) heaped with glowing fruit and leaves."""
    C.reset()
    rng = random.Random(4)
    wick = mat("Wicker", (0.45, 0.26, 0.09), 0.85)
    wick_d = mat("WickerDark", (0.22, 0.12, 0.04), 0.85)
    leaf = mat("Leaf", (0.06, 0.32, 0.08), 0.6)
    gl = glowm("Glow", (1.0, 0.7, 0.3), 2.0)
    gl2 = glowm("GlowB", (1.0, 0.45, 0.6), 1.6)
    b = MB()
    def rad(z):
        return 0.21 + (0.39 - 0.21) * min(1.0, z / 0.3) ** 0.8
    for k in range(16):   # stakes
        a = k / 16 * TAU
        pts = [Vector((math.cos(a) * rad(z), math.sin(a) * rad(z), z)) for z in (0.02, 0.15, 0.3, 0.34)]
        tube(b, pts, 0.008, wick_d, n=4)
    for r_i in range(8):   # woven rows
        z = 0.035 + r_i * 0.038
        pts = []
        for j in range(41):
            a = j / 40 * TAU
            wv = 0.012 * math.sin(a * 8 + r_i * math.pi)
            rr = rad(z) + wv
            pts.append(Vector((math.cos(a) * rr, math.sin(a) * rr, z)))
        tube(b, pts, 0.016, wick if r_i % 2 else wick_d, n=4, up=(0, 0, 1), sx=1.1, sy=0.6, cap0=False, cap1=False)
    lathe(b, [(0.0, 0.0), (0.21, 0.0), (0.22, 0.02), (0.0, 0.03)], wick_d, n=16)
    rim = [Vector((math.cos(a) * 0.392, math.sin(a) * 0.392, 0.34)) for a in np.linspace(0, TAU, 25)]
    tube(b, rim, 0.02, wick, n=5, cap0=False, cap1=False)
    hp = [Vector((-0.38 * math.cos(t), 0, 0.34 + 0.4 * math.sin(t))) for t in np.linspace(0, math.pi, 13)]
    tube(b, hp, 0.02, wick, n=6)
    for c, r in (((0, 0, 0.3), 0.13), ((0.15, 0.08, 0.27), 0.11), ((-0.14, 0.1, 0.27), 0.11), ((0.06, -0.15, 0.28), 0.1),
                 ((-0.1, -0.12, 0.3), 0.09)):
        sphere(b, c, r, gl if r > 0.1 else gl2, seg=10, rings=6)
        sphere(b, (c[0], c[1], c[2] + r * 0.95), 0.012, wick_d, seg=5, rings=3)
    for c in ((0.05, 0.16, 0.38), (-0.04, -0.02, 0.43)):
        ico(b, c, 0.085, gl2, sub=2)
    for a in (0.6, 2.8, 4.4):
        d = Vector((math.cos(a), math.sin(a), 0))
        tube(b, [d * 0.05 + Vector((0, 0, 0.42)), d * 0.18 + Vector((0, 0, 0.5)), d * 0.3 + Vector((0, 0, 0.47))],
             [0.01, 0.06, 0.0], leaf, n=6, up=(0, 0, 1), sx=0.15, sy=1.0)
    b.build("Basket")
    finish("fruit_basket", 4500, V1_BOX["fruit_basket"], tol=0.03)


def holo_sign():
    """A shop sign: a weighted foot, a post with cable runs, a framed holo panel (glyph bars on a dark
    translucent screen, not a blown-out quad), corner emitters."""
    C.reset()
    metal = metal_mat("Metal")
    dark = mat("Dark", (0.02, 0.022, 0.025), 0.5)
    scr = screen_mat("Screen", "holo", 1.6)
    gl = glowm("Glow", (0.4, 0.9, 1.0), 2.5)
    b = MB()
    lathe(b, [(0.0, 0.0), (0.32, 0.0), (0.32, 0.04), (0.28, 0.08), (0.12, 0.12), (0.0, 0.12)], metal, n=16)
    for k in range(6):
        a = k / 6 * TAU
        cyl(b, (math.cos(a) * 0.26, math.sin(a) * 0.26, 0.04), (math.cos(a) * 0.26, math.sin(a) * 0.26, 0.06), 0.015, 0.015, dark, n=6)
    cyl(b, (0, 0, 0.1), (0, 0, 2.1), 0.05, 0.045, metal, n=10)
    cyl(b, (0.055, 0, 0.12), (0.055, 0, 2.05), 0.012, 0.012, dark, n=5)
    for z in (0.6, 1.2, 1.8):
        cyl(b, (0, 0, z), (0, 0, z + 0.05), 0.06, 0.06, dark, n=10)
    zc, w, h, t = 2.5, 1.4, 0.8, 0.07
    for zz in (zc - h / 2, zc + h / 2):
        box(b, (0, 0, zz), (w - t, 0.1, t), metal, bev=0.012)
    for s in (-1, 1):
        box(b, (s * w / 2, 0, zc), (t, 0.1, h + t), metal, bev=0.012)
        box(b, (s * w / 2, 0, zc + h / 2 + 0.06), (0.1, 0.12, 0.06), dark, bev=0.01)
        sphere(b, (s * w / 2, 0, zc + h / 2 + 0.065), 0.025, gl, seg=8, rings=5)
    mid = b.add([(-w / 2 + t / 2, 0.0, zc - h / 2 + t / 2), (w / 2 - t / 2, 0.0, zc - h / 2 + t / 2), (w / 2 - t / 2, 0.0, zc + h / 2 - t / 2),
                 (-w / 2 + t / 2, 0.0, zc + h / 2 - t / 2)], [(0, 1, 2, 3), (3, 2, 1, 0)], scr)
    del mid
    box(b, (0, 0.0, zc - h / 2 - 0.07), (0.3, 0.12, 0.08), dark, bev=0.01)
    b.build("Sign")
    ob = bpy.context.scene.objects["Sign"]
    me = ob.data
    uv = me.uv_layers.new(name="UVMap")
    # map the screen quads 0..1, everything else by a cube projection
    bpy.ops.object.select_all(action="DESELECT")
    ob.select_set(True)
    bpy.context.view_layer.objects.active = ob
    bpy.ops.object.mode_set(mode="EDIT")
    bpy.ops.mesh.select_all(action="SELECT")
    bpy.ops.uv.cube_project(cube_size=1.0)
    bpy.ops.object.mode_set(mode="OBJECT")
    me = ob.data
    uv = me.uv_layers["UVMap"]
    si = me.materials.find("Screen")
    for poly in me.polygons:
        if poly.material_index == si:
            for li in poly.loop_indices:
                co = me.vertices[me.loops[li].vertex_index].co
                uv.data[li].uv = ((co.x + w / 2) / w, (co.z - (zc - h / 2)) / h)
    finish("holo_sign", 2500, V1_BOX["holo_sign"])


# ================================================================== shop facilities (new)
def mission_board():
    """Elena's mission board: two steel posts, a framed holo board of mission cards, a console desk,
    a small canopy, cable runs and a beacon (faces -Y)."""
    C.reset()
    metal = metal_mat("Metal", "metal_stripe")
    teal = metal_mat("Panel", "metal_teal", 0.5, 0.3)
    dark = mat("Dark", (0.02, 0.022, 0.025), 0.5)
    scr = screen_mat("Screen", "board", 1.8)
    gl = glowm("Glow", (0.3, 0.85, 1.0), 2.5)
    b = MB()
    for x in (-1.15, 1.15):
        box(b, (x, 0.1, 0.03), (0.32, 0.4, 0.06), dark, bev=0.01)
        box(b, (x, 0.1, 1.45), (0.12, 0.12, 2.8), metal, bev=0.015)
        box(b, (x, 0.18, 1.45), (0.04, 0.03, 2.6), dark)
    box(b, (0, 0.1, 2.0), (2.5, 0.12, 1.4), teal, bev=0.02)
    box(b, (0, 0.03, 2.0), (2.3, 0.02, 1.2), dark)
    b.add([(-1.12, 0.015, 1.42), (1.12, 0.015, 1.42), (1.12, 0.015, 2.58), (-1.12, 0.015, 2.58)], [(0, 1, 2, 3), (3, 2, 1, 0)], scr)
    box(b, (0, 0.02, 2.72), (2.6, 0.24, 0.05), metal, bev=0.01)
    box(b, (0, 0.0, 2.8), (2.7, 0.9, 0.04), teal, rot=(0.12, 0, 0), bev=0.01)
    box(b, (0, -0.44, 2.75), (2.6, 0.03, 0.03), gl)
    # console desk
    box(b, (0, -0.32, 0.5), (1.1, 0.45, 1.0), teal, bev=0.02)
    box(b, (0, -0.4, 1.04), (1.2, 0.55, 0.06), metal, rot=(-0.3, 0, 0), bev=0.01)
    box(b, (0, -0.45, 1.075), (0.9, 0.36, 0.01), gl, rot=(-0.3, 0, 0))
    for i in range(5):
        cyl(b, (-0.36 + i * 0.18, -0.53, 1.06), (-0.36 + i * 0.18, -0.53, 1.08), 0.02, 0.02, dark, n=8)
    tube(b, [(0.3, -0.2, 0.9), (0.6, 0.0, 0.6), (1.1, 0.12, 0.3)], 0.025, dark, n=6)
    cyl(b, (1.15, 0.1, 2.85), (1.15, 0.1, 3.15), 0.02, 0.02, metal, n=6)
    sphere(b, (1.15, 0.1, 3.18), 0.05, gl, seg=8, rings=5)
    b.build("Board")
    _uv_screens("Board", "Screen", (-1.12, 1.12), (1.42, 2.58))
    finish("mission_board", 5000)


def _uv_screens(obname, matname, xr, zr):
    ob = bpy.context.scene.objects[obname]
    me = ob.data
    uv = me.uv_layers.new(name="UVMap")
    bpy.ops.object.select_all(action="DESELECT")
    ob.select_set(True)
    bpy.context.view_layer.objects.active = ob
    bpy.ops.object.mode_set(mode="EDIT")
    bpy.ops.mesh.select_all(action="SELECT")
    bpy.ops.uv.cube_project(cube_size=1.0)
    bpy.ops.object.mode_set(mode="OBJECT")
    me = ob.data
    uv = me.uv_layers["UVMap"]
    si = me.materials.find(matname)
    for poly in me.polygons:
        if poly.material_index == si:
            for li in poly.loop_indices:
                co = me.vertices[me.loops[li].vertex_index].co
                uv.data[li].uv = ((co.x - xr[0]) / (xr[1] - xr[0]), (co.z - zr[0]) / (zr[1] - zr[0]))


def workshop():
    """Victor's workshop: an open booth (back wall of panels and a tool pegboard, a slanted roof with a
    hazard-striped edge), a heavy workbench with a vise and parts, a small crane arm with a hook, a
    drum and a parts rack (faces -Y)."""
    C.reset()
    rng = random.Random(9)
    metal = metal_mat("Metal")
    stripe = metal_mat("Stripe", "metal_stripe")
    teal = metal_mat("Panel", "metal_teal", 0.5, 0.3)
    wood = wood_mat("Wood", dark=True)
    dark = mat("Dark", (0.07, 0.07, 0.08), 0.5)
    orange = mat("Orange", (0.85, 0.42, 0.1), 0.45)
    chrome = mat("Chrome", (0.75, 0.77, 0.8), 0.2, 1.0)
    gl = glowm("Glow", (1.0, 0.7, 0.3), 2.5)
    b = MB()
    W, D = 3.2, 2.0
    # back wall and side posts
    box(b, (0, D / 2 - 0.05, 1.3), (W, 0.1, 2.6), teal, bev=0.02)
    for x in (-W / 2, W / 2):
        box(b, (x, D / 2 - 0.05, 1.35), (0.14, 0.14, 2.7), metal, bev=0.015)
        box(b, (x, -D / 2 + 0.12, 1.2), (0.12, 0.12, 2.4), metal, bev=0.015)
        beam(b, (x, -D / 2 + 0.12, 2.4), (x, D / 2 - 0.05, 2.7), 0.1, 0.1, metal, bev=0.01)
    box(b, (0, 0.0, 2.6), (W + 0.25, D + 0.1, 0.06), stripe, rot=(-0.15, 0, 0), bev=0.01)
    # pegboard with tools
    box(b, (0, D / 2 - 0.12, 1.6), (2.2, 0.03, 1.0), wood, bev=0.005)
    for i in range(9):
        x = -0.95 + i * 0.24
        kind = i % 3
        if kind == 0:   # wrench
            beam(b, (x, D / 2 - 0.15, 1.3 + rng.uniform(0, 0.4)), (x, D / 2 - 0.15, 1.75 + rng.uniform(0, 0.2)), 0.03, 0.01, chrome)
        elif kind == 1:   # screwdriver
            cyl(b, (x, D / 2 - 0.15, 1.45), (x, D / 2 - 0.15, 1.62), 0.02, 0.02, orange, n=6)
            cyl(b, (x, D / 2 - 0.15, 1.62), (x, D / 2 - 0.15, 1.85), 0.006, 0.006, chrome, n=4)
        else:   # hammer
            cyl(b, (x, D / 2 - 0.15, 1.35), (x, D / 2 - 0.15, 1.75), 0.012, 0.012, wood, n=6)
            box(b, (x, D / 2 - 0.15, 1.78), (0.12, 0.04, 0.05), dark, bev=0.008)
    # workbench
    box(b, (0, 0.25, 0.92), (2.6, 0.8, 0.08), wood, bev=0.015)
    for x in (-1.2, 1.2):
        for y in (-0.1, 0.6):
            box(b, (x, y, 0.45), (0.08, 0.08, 0.9), metal, bev=0.01)
    box(b, (0, 0.25, 0.25), (2.4, 0.7, 0.04), metal)
    for i in range(3):
        box(b, (-0.8 + i * 0.8, 0.25, 0.55), (0.6, 0.6, 0.36), teal, bev=0.015)
        box(b, (-0.8 + i * 0.8, -0.06, 0.6), (0.2, 0.02, 0.03), chrome)
    # vise, gears, a motor block, a glowing lamp
    box(b, (-0.9, -0.05, 1.05), (0.2, 0.18, 0.14), dark, bev=0.01)
    cyl(b, (-0.9, -0.16, 1.05), (-0.9, -0.3, 1.05), 0.012, 0.012, chrome, n=6)
    for k, (x, r) in enumerate(((-0.3, 0.12), (-0.1, 0.08), (0.45, 0.1))):
        lathe(b, [(0.0, 0.0), (r, 0.0), (r, 0.03), (0.0, 0.03)], metal, n=16, M=xform((x, 0.2, 0.96)),
              k=lambda j, i: 1.15 if j % 2 else 1.0)
    box(b, (0.9, 0.3, 1.12), (0.4, 0.3, 0.32), orange, bev=0.02)
    cyl(b, (0.7, 0.3, 1.12), (0.62, 0.3, 1.12), 0.08, 0.08, metal, n=10)
    beam(b, (1.3, 0.5, 0.96), (1.1, 0.2, 1.5), 0.03, 0.03, metal)
    lathe(b, [(0.0, 0.0), (0.1, 0.0), (0.06, 0.12), (0.0, 0.14)], dark, n=10, M=xform((1.05, 0.15, 1.42), rot=(0.6, 0, 0.4)))
    sphere(b, (1.03, 0.12, 1.4), 0.04, gl, seg=8, rings=5)
    # crane arm with a hook and a cable
    cyl(b, (W / 2 - 0.15, -0.5, 0.0), (W / 2 - 0.15, -0.5, 2.3), 0.07, 0.06, orange, n=10)
    beam(b, (W / 2 - 0.15, -0.5, 2.25), (0.2, -0.6, 2.35), 0.1, 0.12, orange, bev=0.01)
    cyl(b, (0.25, -0.6, 2.3), (0.25, -0.6, 1.5), 0.006, 0.006, dark, n=4)
    tube(b, [(0.25, -0.6, 1.5), (0.25, -0.6, 1.4), (0.3, -0.6, 1.36), (0.33, -0.6, 1.42)], 0.015, chrome, n=6)
    # drum and a parts rack
    lathe(b, [(0.0, 0.0), (0.28, 0.0), (0.29, 0.05), (0.28, 0.45), (0.29, 0.5), (0.28, 0.85), (0.0, 0.86)], orange, n=16,
          M=xform((-W / 2 + 0.25, -0.55, 0.0)))
    for z in (0.3, 0.7):
        cyl(b, (-W / 2 + 0.25, -0.55, z), (-W / 2 + 0.25, -0.55, z + 0.03), 0.295, 0.295, dark, n=16)
    b.build("Workshop")
    finish("workshop", 7000)


def specimen_lab():
    """The specimen lab: a round counter ring of specimen tanks (glass cylinders of glowing fluid with a
    specimen inside), a microscope, a holo readout, cables (faces -Y)."""
    C.reset()
    rng = random.Random(11)
    teal = metal_mat("Panel", "metal_teal", 0.45, 0.4)
    metal = metal_mat("Metal")
    dark = mat("Dark", (0.07, 0.08, 0.09), 0.5)
    glass = C.material("Glass", (0.5, 0.75, 0.85), rough=0.05, metal=0.0)
    if hasattr(glass, "surface_render_method"):
        glass.surface_render_method = "BLENDED"
    gb = glass.node_tree.nodes["Principled BSDF"]
    gb.inputs["Alpha"].default_value = 0.22
    fluids = [glowm("Fluid", (0.05, 0.6, 0.25), 0.7), glowm("FluidB", (0.04, 0.3, 0.8), 0.7), glowm("FluidC", (0.8, 0.3, 0.05), 0.6)]
    spec = mat("Specimen", (0.35, 0.25, 0.3), 0.6)
    scr = screen_mat("Screen", "lab", 1.6)
    gl = glowm("Glow", (0.3, 0.9, 1.0), 2.5)
    b = MB()
    # counter: a ring (open toward -Y) with a top slab
    R0, R1 = 0.75, 1.2
    n = 28
    a0, a1 = math.radians(-60), math.radians(240)
    def arc_ring(r, z):
        return [Vector((math.cos(a0 + (a1 - a0) * i / n) * r, math.sin(a0 + (a1 - a0) * i / n) * r, z)) for i in range(n + 1)]
    for (ra, rb, z0, z1, m) in ((R0, R1, 0.0, 0.9, teal), (R0 - 0.05, R1 + 0.05, 0.9, 0.96, metal)):
        outer0, outer1, inner0, inner1 = arc_ring(rb, z0), arc_ring(rb, z1), arc_ring(ra, z0), arc_ring(ra, z1)
        vv = outer0 + outer1 + inner0 + inner1
        N = n + 1
        ff = []
        for i in range(n):
            ff.append((i, i + 1, N + i + 1, N + i))                          # outside
            ff.append((2 * N + i + 1, 2 * N + i, 3 * N + i, 3 * N + i + 1))  # inside
            ff.append((N + i, N + i + 1, 3 * N + i + 1, 3 * N + i))         # top
            ff.append((i + 1, i, 2 * N + i, 2 * N + i + 1))                  # bottom
        ff.append((0, N, 3 * N, 2 * N))
        ff.append((N - 1, 2 * N + N - 1, 3 * N + N - 1, N + N - 1))
        b.add(vv, ff, m)
    # glow trim on the counter's outer face
    tube(b, arc_ring(R1 + 0.01, 0.8), 0.012, gl, n=5)
    # specimen tanks on the counter
    for k in range(5):
        a = a0 + (a1 - a0) * (k + 0.5) / 5
        c = Vector((math.cos(a) * 0.97, math.sin(a) * 0.97, 0.96))
        h = rng.uniform(0.45, 0.65)
        lathe(b, [(0.0, 0.0), (0.14, 0.0), (0.14, 0.06), (0.0, 0.06)], metal, n=14, M=xform(c))
        lathe(b, [(0.0, 0.06), (0.12, 0.06), (0.12, 0.06 + h), (0.0, 0.06 + h)], fluids[k % 3], n=14, M=xform(c))
        lathe(b, [(0.125, 0.06), (0.13, 0.06), (0.13, 0.08 + h), (0.125, 0.08 + h)], glass, n=14, M=xform(c), cap=False)
        lathe(b, [(0.0, 0.07 + h), (0.14, 0.07 + h), (0.14, 0.13 + h), (0.06, 0.16 + h), (0.0, 0.16 + h)], metal, n=14, M=xform(c))
        sphere(b, c + Vector((0, 0, 0.06 + h * 0.5)), (0.05, 0.05, 0.08), spec, seg=8, rings=6, rot=(rng.uniform(0, 1), 0, 0))
        for t in range(3):
            tube(b, [c + Vector((0.02 * t - 0.02, 0, 0.06 + h * 0.45)), c + Vector((0.03 * t - 0.03, 0.02, 0.06 + h * 0.3)),
                     c + Vector((0.05 * t - 0.05, 0.0, 0.08))], 0.008, spec, n=4)
    # microscope at the front-left, holo readout at the front-right
    c = Vector((math.cos(a1 - 0.15) * 0.97, math.sin(a1 - 0.15) * 0.97, 0.96))
    box(b, c + Vector((0, 0, 0.02)), (0.2, 0.25, 0.04), dark, bev=0.01)
    beam(b, c + Vector((0, 0.08, 0.04)), c + Vector((0, 0.05, 0.36)), 0.05, 0.05, metal)
    cyl(b, c + Vector((0, 0.0, 0.42)), c + Vector((0, -0.05, 0.22)), 0.03, 0.025, dark, n=8)
    c2 = Vector((math.cos(a0 + 0.15) * 0.97, math.sin(a0 + 0.15) * 0.97, 0.96))
    cyl(b, c2, c2 + Vector((0, 0, 0.35)), 0.02, 0.02, metal, n=6)
    b.add([c2 + Vector((-0.22, -0.01, 0.35)), c2 + Vector((0.22, -0.01, 0.35)), c2 + Vector((0.22, -0.01, 0.65)),
           c2 + Vector((-0.22, -0.01, 0.65))], [(0, 1, 2, 3), (3, 2, 1, 0)], scr)
    # central pillar with cables and a top ring (the drone's dock)
    cyl(b, (0, 0.35, 0.0), (0, 0.35, 1.6), 0.08, 0.07, metal, n=12)
    lathe(b, [(0.0, 1.6), (0.22, 1.6), (0.24, 1.65), (0.0, 1.67)], dark, n=16, M=xform((0, 0.35, 0)))
    tube(b, [Vector((math.cos(a) * 0.24, 0.35 + math.sin(a) * 0.24, 1.66)) for a in np.linspace(0, TAU, 25)], 0.012, gl, n=5)
    for k in range(3):
        a = k * TAU / 3
        tube(b, [(0, 0.35, 1.2), (math.cos(a) * 0.4, 0.35 + math.sin(a) * 0.4, 0.95), (math.cos(a) * 0.9, math.sin(a) * 0.9, 0.95)],
             0.018, dark, n=5)
    b.build("Lab")
    _uv_screens("Lab", "Screen", (c2.x - 0.22, c2.x + 0.22), (c2.z + 0.35, c2.z + 0.65))
    finish("specimen_lab", 9000)


ALL = {"stall": stall, "crate_stack": crate_stack, "fruit_basket": fruit_basket, "holo_sign": holo_sign,
       "mission_board": mission_board, "workshop": workshop, "specimen_lab": specimen_lab}

if __name__ == "__main__":
    names = [a for a in sys.argv[1:] if not a.startswith("--")] or list(ALL)
    for n in names:
        if n not in ALL:
            sys.exit(f"unknown {n!r}; choose from {', '.join(ALL)}")
    for n in names:
        Tex._cache.clear()
        ALL[n]()
    print("\nsummary")
    for name, tris in REPORT:
        print(f"  {name:14s} tris={tris}")
