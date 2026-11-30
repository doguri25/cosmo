"""v4.2 rocks (spec v4.2 §4): detailed rocks, stepping stones, the rolling boulder, basalt columns
and the cave's rock pieces, sculpted in Blender and baked.

Run: /root/tools/bpyenv/bin/python tools/blender/gen_v42_rocks.py

How a rock is made:
  * a dense icosphere (82k faces) is cut by 7-11 big fracture planes (the broad flat faces) and a
    dozen small ones near the edges (chipped corners), then softened a touch;
  * strata: a groove along every bedding plane (stronger on steep faces), plus vertical weathering
    rills where rain ran down, and a fine grain;
  * the part below ground is flattened; the model sits ~22% deep like the old rocks;
  * the game mesh is the sculpt decimated (near model ~1-2k triangles, LOD ~200); both get
    their own tile of the atlases, baked from the sculpt with Cycles:
      game/assets/textures/rocks/rocks_normal.png  tangent-space normals (OpenGL, +Y)
      game/assets/textures/rocks/rocks_ao.png      ambient occlusion (ground included)
    (1024², 8x8 cells of 128 px: near models 2x2 cells, LOD models and small pieces one cell);
  * vertex colour (attribute "Col"): r = ambient occlusion, g = moss (up-facing, sheltered),
    b = dust (ledges and tops), a = strata bed (0..1, picks the bed colour in the shader).

Models (same names and about the same sizes as before, so every user keeps working):
  props/rock_a|rock_b|rock_c (+ _2, _3 shape variants), each with a *_lod.glb;
  props/stepping_stone (+ _2, _3); props/boulder (+ _lod); props/basalt_columns (+ _lod);
  cave/cave_pillar, cave/cave_stalactites.
All use one material named "RockBaked" (ModelLib.tinted gives it rock.gdshader, tinted per planet;
other models' plain "Rock" materials keep their colour).
Fixed seeds: running it again gives the same files.
"""
import math
import pathlib
import random
import struct
import sys
import zlib

import bpy
import addon_utils  # noqa: E402  (only importable once bpy is loaded)
import bmesh
import numpy as np
from mathutils import Vector, noise
from mathutils.bvhtree import BVHTree

ROOT = pathlib.Path(__file__).resolve().parents[2]
PROPS = ROOT / "game" / "assets" / "models" / "props"
CAVE = ROOT / "game" / "assets" / "models" / "cave"
TEX = ROOT / "game" / "assets" / "textures" / "rocks"
ATLAS = 1024
CELL = 128
GRID = ATLAS // CELL


# ---------------------------------------------------------------- helpers
def write_png(path, arr):
    """arr: [h, w, 3] uint8, row 0 = top."""
    h, w, _ = arr.shape
    raw = b"".join(b"\x00" + arr[y].tobytes() for y in range(h))

    def chunk(tag, data):
        return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF)

    png = b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0))
    png += chunk(b"IDAT", zlib.compress(raw, 9)) + chunk(b"IEND", b"")
    path.write_bytes(png)


def smooth(a, b, x):
    t = min(max((x - a) / (b - a), 0.0), 1.0)
    return t * t * (3 - 2 * t)


def fract(x):
    return x - math.floor(x)


def scene():
    bpy.ops.wm.read_factory_settings(use_empty=True)
    addon_utils.enable("cycles", default_set=True)
    sc = bpy.context.scene
    sc.render.engine = "CYCLES"
    sc.cycles.device = "CPU"
    sc.cycles.samples = 24
    sc.cycles.seed = 0
    sc.render.bake.margin = 3
    sc.render.bake.use_clear = False
    return sc


def to_object(bm, name):
    me = bpy.data.meshes.new(name)
    bm.to_mesh(me)
    ob = bpy.data.objects.new(name, me)
    bpy.context.collection.objects.link(ob)
    return ob


def activate(ob):
    bpy.ops.object.select_all(action="DESELECT")
    ob.select_set(True)
    bpy.context.view_layer.objects.active = ob


def tris(ob):
    ob.data.calc_loop_triangles()
    return len(ob.data.loop_triangles)


def rand_dir(rnd, zlo=-0.35, zhi=0.85):
    z = rnd.uniform(zlo, zhi)
    a = rnd.uniform(0, math.tau)
    r = math.sqrt(max(0.0, 1 - z * z))
    return Vector((math.cos(a) * r, math.sin(a) * r, z))


# ---------------------------------------------------------------- sculpts
class Spec:
    """A rock's look: half sizes (x, y, z), fracture planes, strata, rills, how much is buried."""

    def __init__(self, dims, seed, big=(7, 11), chips=12, cut=(0.62, 0.86), band=0.34, groove=0.035,
                 rill=0.03, grain=0.008, soften=2, sink=0.45, flat_top=None, zrange=(-0.35, 0.85)):
        self.dims = Vector(dims)
        self.seed = seed
        self.big = big
        self.chips = chips
        self.cut = cut
        self.band = band
        self.groove = groove
        self.rill = rill
        self.grain = grain
        self.soften = soften
        self.sink = sink
        self.flat_top = flat_top
        self.zrange = zrange


def support(d, n):
    return math.sqrt((d.x * n.x) ** 2 + (d.y * n.y) ** 2 + (d.z * n.z) ** 2)


def sculpt(sp):
    """The high-poly rock (bmesh), centred, z up, bottom flattened, sunk by sp.sink x half-height."""
    rnd = random.Random(sp.seed)
    bm = bmesh.new()
    bmesh.ops.create_icosphere(bm, subdivisions=6, radius=1.0)
    d = sp.dims
    off = Vector((sp.seed * 3.17, sp.seed * 1.71, sp.seed * 2.29))
    for v in bm.verts:
        # a lumpy ellipsoid first
        n = noise.noise(v.co * 1.3 + off) * 0.12 + noise.noise(v.co * 2.7 + off * 2) * 0.05
        v.co = Vector((v.co.x * d.x, v.co.y * d.y, v.co.z * d.z)) * (1.0 + n)
    planes = []
    for _ in range(rnd.randint(*sp.big)):
        nn = rand_dir(rnd, *sp.zrange)
        planes.append((nn, support(d, nn) * rnd.uniform(*sp.cut)))
    for _ in range(sp.chips):
        nn = rand_dir(rnd, -0.2, 0.95)
        planes.append((nn, support(d, nn) * rnd.uniform(0.84, 0.95)))
    if sp.flat_top is not None:
        planes.append((Vector((0, 0, 1)), sp.flat_top))
    for v in bm.verts:
        for nn, dd in planes:
            s = v.co.dot(nn) - dd
            if s > 0.0:
                v.co -= nn * s
    for _ in range(sp.soften):
        bmesh.ops.smooth_vert(bm, verts=bm.verts, factor=0.35, use_axis_x=True, use_axis_y=True, use_axis_z=True)
    bm.normal_update()
    zs = [v.co.z for v in bm.verts]
    z0, z1 = min(zs), max(zs)
    band = sp.band * (z1 - z0)
    for v in bm.verts:
        nrm = v.normal.copy()
        side = 1.0 - abs(nrm.z)
        p = v.co
        f = fract((p.z + 0.18 * band * noise.noise(p * 0.9 + off)) / band)
        bed = math.exp(-((f - 0.5) / 0.07) ** 2) + 0.4 * math.exp(-((fract(f * 3.0) - 0.5) / 0.08) ** 2)
        r = 1.0 - abs(noise.noise(Vector((p.x * 2.4, p.y * 2.4, p.z * 0.45)) + off * 3))
        dz = -(bed * sp.groove * side + (r ** 8) * sp.rill * side * (0.5 + 0.5 * nrm.z ** 2 if nrm.z > 0 else 0.5))
        dz += noise.noise(p * 9.0 + off * 5) * sp.grain + noise.noise(p * 23.0 + off) * sp.grain * 0.4
        v.co += nrm * dz
    # the buried part: flatten the underside, then sink the rock
    zs = [v.co.z for v in bm.verts]
    z0, z1 = min(zs), max(zs)
    ground = z0 + (z1 - z0) * 0.12
    for v in bm.verts:
        if v.co.z < ground:
            v.co.z = ground + (v.co.z - ground) * 0.3
    # the old rock's size: 2 x the half sizes across, 2.1 x the half height tall, sp.sink of it buried
    xs = [v.co.x for v in bm.verts]
    ys = [v.co.y for v in bm.verts]
    zs = [v.co.z for v in bm.verts]
    cx, cy = (min(xs) + max(xs)) / 2, (min(ys) + max(ys)) / 2
    kx = 2.0 * d.x / max(max(xs) - min(xs), 1e-6)
    ky = 2.0 * d.y / max(max(ys) - min(ys), 1e-6)
    kz = 2.1 * d.z / max(max(zs) - min(zs), 1e-6)
    z0 = min(zs)
    for v in bm.verts:
        v.co = Vector(((v.co.x - cx) * kx, (v.co.y - cy) * ky, (v.co.z - z0) * kz - sp.sink * d.z))
    bm.normal_update()
    return bm


def columns_sculpt(seed, lod=False):
    """Basalt columns: a cluster of hexagonal prisms of different heights, cross-jointed, chipped;
    the low model is the plain prisms (the bake gives it the bevels and joints)."""
    rnd = random.Random(seed)
    bm = bmesh.new()
    r = 0.42
    cells = []
    for q in range(-3, 4):
        for s in range(-3, 4):
            x = r * 1.5 * q
            y = r * math.sqrt(3) * (s + q / 2.0)
            dd = math.hypot(x, y)
            if dd < 2.0 + rnd.uniform(-0.3, 0.3):
                cells.append((x, y, dd))
    for x, y, dd in cells:
        top = (3.2 - dd * 1.05) * rnd.uniform(0.75, 1.15) + rnd.uniform(-0.15, 0.15)
        if top < 0.25:
            continue
        rr = r * rnd.uniform(0.9, 0.97)
        tilt = Vector((rnd.uniform(-0.12, 0.12), rnd.uniform(-0.12, 0.12), 1.0)).normalized()
        ring_b = [Vector((x + math.cos(math.pi / 3 * k + 0.1) * rr, y + math.sin(math.pi / 3 * k + 0.1) * rr, -1.4)) for k in range(6)]
        segs = 1 if lod else max(2, int(top / 0.6))
        rings = [ring_b]
        for i in range(1, segs + 1):
            zt = -1.4 + (top + 1.4) * i / segs
            shrink = 1.0 if i < segs else rnd.uniform(0.9, 1.0)
            rings.append([Vector((x + (p.x - x) * shrink, y + (p.y - y) * shrink, zt)) for p in ring_b])
        # the top face leans a little (columns break unevenly)
        cx, cy = x, y
        top_ring = rings[-1]
        for p in top_ring:
            p.z += ((p.x - cx) * tilt.x + (p.y - cy) * tilt.y) * 0.8
        vs = [[bm.verts.new(p) for p in ring] for ring in rings]
        for a, b in zip(vs, vs[1:]):
            for k in range(6):
                bm.faces.new((a[k], a[(k + 1) % 6], b[(k + 1) % 6], b[k]))
        bm.faces.new(vs[-1])
    bm.normal_update()
    if not lod:
        bmesh.ops.subdivide_edges(bm, edges=bm.edges[:], cuts=3, use_grid_fill=True)
        off = Vector((seed * 1.3, seed * 2.1, 0.0))
        bm.normal_update()
        for v in bm.verts:
            p = v.co
            j = fract(p.z / 0.55 + 0.3 * noise.noise(p * 1.7 + off))
            joint = math.exp(-((j - 0.5) / 0.05) ** 2) * (1.0 - abs(v.normal.z))
            v.co += v.normal * (-0.03 * joint + noise.noise(p * 7.0 + off) * 0.012)
        bm.normal_update()
    return bm


def pillar_sculpt(seed):
    """Cave pillar: a fractured, banded column 10 m tall, flared at foot and head (origin at its foot)."""
    rnd = random.Random(seed)
    bm = bmesh.new()
    bmesh.ops.create_cone(bm, cap_ends=True, segments=48, radius1=1.0, radius2=1.0, depth=1.0)
    bmesh.ops.subdivide_edges(bm, edges=[e for e in bm.edges if abs(e.verts[0].co.z - e.verts[1].co.z) > 0.5], cuts=60)
    bmesh.ops.triangulate(bm, faces=bm.faces[:])
    off = Vector((seed, seed * 0.7, 0))
    for v in bm.verts:
        t = v.co.z + 0.5   # 0 foot .. 1 head
        flare = 1.0 + 0.55 * smooth(0.25, 0.0, t) + 0.4 * smooth(0.8, 1.0, t)
        a = math.atan2(v.co.y, v.co.x)
        lump = 1.0 + 0.16 * noise.noise(Vector((math.cos(a) * 1.5, math.sin(a) * 1.5, t * 4.0)) + off)
        rad = 1.3 * flare * lump
        v.co = Vector((math.cos(a) * rad * (abs(v.co.x) + abs(v.co.y) > 0.01), math.sin(a) * rad * (abs(v.co.x) + abs(v.co.y) > 0.01), t * 10.0))
    planes = []
    for _ in range(9):
        nn = rand_dir(rnd, -0.2, 0.2)
        planes.append((nn, rnd.uniform(1.05, 1.3)))
    for v in bm.verts:
        for nn, dd in planes:
            hn = Vector((nn.x, nn.y, 0.0)).normalized()
            s = v.co.dot(hn) - dd * (1.0 + 0.5 * smooth(0.2, 0.0, v.co.z / 10) + 0.35 * smooth(0.8, 1.0, v.co.z / 10))
            if s > 0:
                v.co -= hn * s
    bm.normal_update()
    for v in bm.verts:
        p = v.co
        side = 1.0 - abs(v.normal.z)
        f = fract((p.z + 0.25 * noise.noise(p * 0.5 + off)) / 0.9)
        v.co += v.normal * (-0.06 * math.exp(-((f - 0.5) / 0.08) ** 2) * side + noise.noise(p * 3.0 + off) * 0.05)
    bm.normal_update()
    return bm


def stalactite_sculpt(seed):
    """Hanging cones with drip rings (origin at the top, they hang down -z)."""
    rnd = random.Random(seed)
    bm = bmesh.new()
    for _ in range(8):
        h = rnd.uniform(1.0, 3.2)
        r0 = rnd.uniform(0.22, 0.48)
        x, y = rnd.uniform(-2, 2), rnd.uniform(-2, 2)
        res = bmesh.ops.create_cone(bm, cap_ends=True, segments=16, radius1=r0, radius2=0.015, depth=h)
        for v in res["verts"]:
            v.co.z = -(v.co.z + h / 2)   # 0 at the top, -h at the tip
            v.co.x += x
            v.co.y += y
    bmesh.ops.subdivide_edges(bm, edges=bm.edges[:], cuts=4)
    bmesh.ops.triangulate(bm, faces=bm.faces[:])
    bm.normal_update()
    off = Vector((seed, 0, seed))
    for v in bm.verts:
        p = v.co
        ring = math.exp(-((fract(-p.z / 0.35) - 0.5) / 0.12) ** 2)
        v.co += v.normal * (0.025 * ring + noise.noise(p * 4.0 + off) * 0.03)
    bm.normal_update()
    return bm


# ---------------------------------------------------------------- game meshes, colours, bakes
def decimated(ob_high, name, target):
    me = ob_high.data.copy()
    ob = bpy.data.objects.new(name, me)
    bpy.context.collection.objects.link(ob)
    ratio = min(1.0, target / max(tris(ob_high), 1))
    if ratio < 1.0:
        m = ob.modifiers.new("dec", "DECIMATE")
        m.ratio = ratio
        activate(ob)
        bpy.ops.object.modifier_apply(modifier="dec")
    for p in ob.data.polygons:
        p.use_smooth = True
    return ob


def unwrap(ob, cell, span):
    """Smart UV project, then fit the islands into atlas cells [cell .. cell + span) (x, y)."""
    activate(ob)
    bpy.ops.object.mode_set(mode="EDIT")
    bpy.ops.mesh.select_all(action="SELECT")
    bpy.ops.uv.smart_project(angle_limit=math.radians(62), island_margin=0.03, scale_to_bounds=True)
    bpy.ops.object.mode_set(mode="OBJECT")
    uv = ob.data.uv_layers.active.data
    inset = 3.0 / ATLAS
    x0 = cell[0] * CELL / ATLAS + inset
    y0 = cell[1] * CELL / ATLAS + inset
    w = span * CELL / ATLAS - 2 * inset
    for d in uv:
        u, v = d.uv
        d.uv = (x0 + u * w, y0 + v * w)


def colours(ob, bvh, seed, top_z, ground=True):
    """Vertex colour 'Col': r ambient occlusion (the sculpt and the ground), g moss, b dust, a strata bed."""
    me = ob.data
    attr = me.color_attributes.new("Col", "FLOAT_COLOR", "POINT")
    me.color_attributes.active_color = attr
    rnd = random.Random(seed)
    dirs = []
    while len(dirs) < 32:
        v = Vector((rnd.uniform(-1, 1), rnd.uniform(-1, 1), rnd.uniform(-1, 1)))
        if 0.05 < v.length <= 1.0:
            dirs.append(v.normalized())
    off = Vector((seed * 0.37, seed * 0.11, seed * 0.53))
    for v in me.vertices:
        n = v.normal
        p = v.co
        hits = 0.0
        cnt = 0.0
        o = p + n * 0.1   # off the sculpt (the decimated surface wanders a few cm from it)
        for dv in dirs:
            q = dv if dv.dot(n) > 0 else -dv
            w = q.dot(n)   # cosine weight
            cnt += w
            hit = bvh.ray_cast(o, q, 2.5)
            if hit[0] is not None or (ground and q.z < 0 and o.z / max(-q.z, 1e-3) < 2.5):
                hits += w
        ao = 1.0 - 0.85 * hits / max(cnt, 1e-6)
        up = max(0.0, n.z)
        hz = (p.z + 0.4) / max(top_z + 0.4, 0.1)
        n1 = noise.noise(p * 1.1 + off)
        n2 = noise.noise(p * 3.3 + off * 2)
        moss = smooth(0.35, 0.75, up) * smooth(-0.15, 0.35, n1 + 0.4 * n2) * (0.6 + 0.4 * (1.0 - ao))
        moss = max(moss, 0.7 * smooth(0.55, 0.2, ao) * smooth(-0.1, 0.3, n1))   # in crevices
        dust = smooth(0.6, 0.92, up) * smooth(-0.25, 0.25, n2 - 0.3 * n1) * smooth(0.2, 0.7, hz)
        bed = fract(math.floor(p.z / 0.45 + 0.35 * noise.noise(p * 0.6 + off)) * 0.6180339 + seed * 0.013)
        attr.data[v.index].color = (ao, min(1.0, moss), min(1.0, dust), bed)


def bake_into(sc, low, high, img, kind, size_hint, cage=0.04):
    mat = bpy.data.materials.get("RockBake") or bpy.data.materials.new("RockBake")
    mat.use_nodes = True
    nt = mat.node_tree
    tn = nt.nodes.get("Atlas") or nt.nodes.new("ShaderNodeTexImage")
    tn.name = "Atlas"
    tn.image = img
    nt.nodes.active = tn
    low.data.materials.clear()
    low.data.materials.append(mat)
    bpy.ops.object.select_all(action="DESELECT")
    high.select_set(True)
    low.select_set(True)
    bpy.context.view_layer.objects.active = low
    sc.cycles.samples = 1 if kind == "NORMAL" else 24
    bpy.ops.object.bake(type=kind, use_selected_to_active=True, cage_extrusion=cage * size_hint,
                        max_ray_distance=0.3 * size_hint, normal_space="TANGENT", margin=3, use_clear=False)


def export(ob, folder, name):
    rock = bpy.data.materials.get("RockBaked") or bpy.data.materials.new("RockBaked")
    rock.use_nodes = True
    rock.node_tree.nodes["Principled BSDF"].inputs["Base Color"].default_value = (0.6, 0.58, 0.55, 1.0)
    rock.node_tree.nodes["Principled BSDF"].inputs["Roughness"].default_value = 0.85
    ob.data.materials.clear()
    ob.data.materials.append(rock)
    keep = ob.name
    ob.name = "Rock"
    activate(ob)
    folder.mkdir(parents=True, exist_ok=True)
    bpy.ops.export_scene.gltf(filepath=str(folder / f"{name}.glb"), export_format="GLB", use_selection=True,
                              export_apply=True, export_yup=True, export_vertex_color="ACTIVE", export_normals=True,
                              export_texcoords=True, export_tangents=True, export_image_format="NONE")
    ob.name = keep
    xs = [v.co.x for v in ob.data.vertices]
    ys = [v.co.y for v in ob.data.vertices]
    zs = [v.co.z for v in ob.data.vertices]
    print(f"  {folder.name}/{name}.glb  tris={tris(ob)}  size {max(xs) - min(xs):.2f} x {max(ys) - min(ys):.2f} x {max(zs) - min(zs):.2f} m"
          f"  (z {min(zs):.2f}..{max(zs):.2f})")


# what to make: (folder, name, sculpt fn, near tris, lod tris or 0, near cell, span, lod cell)
def plan():
    out = []
    cells = iter([(x, y) for y in range(0, GRID, 2) for x in range(0, GRID, 2)])
    small = iter([(x, y) for y in range(6, GRID) for x in range(GRID)] + [(x, y) for y in range(4, 6) for x in range(4, GRID)])

    def rock(name, dims, seed, near, lod, **kw):
        out.append((PROPS, name, lambda: sculpt(Spec(dims, seed, **kw)), near, lod, next(cells), 2, next(small) if lod else None, max(dims)))

    # rock_a: low, broad (old 2.8 x 2.4 x 1.8 m)
    rock("rock_a", (1.4, 1.2, 0.9), 11, 1300, 200)
    rock("rock_a_2", (1.5, 1.1, 0.85), 12, 1300, 200, big=(8, 12))
    rock("rock_a_3", (1.3, 1.25, 1.0), 13, 1300, 200, cut=(0.58, 0.8), band=0.28)
    # rock_b: big boulder blocks (old 4.4 x 3.2 x 2.8 m)
    rock("rock_b", (2.2, 1.6, 1.4), 21, 1700, 240)
    rock("rock_b_2", (2.3, 1.5, 1.3), 22, 1700, 240, big=(9, 12), band=0.22)
    rock("rock_b_3", (2.0, 1.75, 1.5), 23, 1700, 240, cut=(0.66, 0.9))
    # rock_c: tall shards (old 2 x 2 x 3.6 m)
    rock("rock_c", (1.0, 1.0, 1.8), 31, 1300, 200, zrange=(-0.15, 0.6), band=0.18)
    rock("rock_c_2", (0.9, 1.1, 1.9), 32, 1300, 200, zrange=(-0.1, 0.55), band=0.15, cut=(0.6, 0.82))
    rock("rock_c_3", (1.1, 0.95, 1.7), 33, 1300, 200, zrange=(-0.2, 0.65), band=0.2)
    # the rolling boulder: rounder, worn (boulder.gd scales it to its radius)
    rock("boulder", (1.0, 0.95, 0.9), 41, 1400, 220, big=(5, 7), chips=6, cut=(0.82, 0.95), soften=5, band=0.4, groove=0.02, sink=0.0)
    out.append((PROPS, "basalt_columns", lambda: columns_sculpt(51), 0, 0, next(cells), 2, next(small), 0.6))   # tight rays: the next column is close
    out.append((CAVE, "cave_pillar", lambda: pillar_sculpt(61), 2200, 0, next(cells), 2, None, 5.0))
    # stepping stones (old: r 1.4 m, 1.2 m tall, centred; the top stays a flat tread at +0.6)
    for k, seed in enumerate((71, 72, 73)):
        name = "stepping_stone" if k == 0 else f"stepping_stone_{k + 1}"
        out.append((PROPS, name, (lambda s=seed: stepping_sculpt(s)), 700, 0, next(small), 1, None, 1.4))
    out.append((CAVE, "cave_stalactites", lambda: stalactite_sculpt(81), 1400, 0, next(small), 1, None, 2.0))
    return out


def stepping_sculpt(seed):
    sp = Spec((1.45, 1.45, 0.7), seed, big=(6, 8), chips=8, cut=(0.82, 0.94), zrange=(-0.3, 0.3), band=0.45,
              groove=0.02, rill=0.015, soften=3, sink=0.0, flat_top=0.6)
    bm = sculpt(sp)
    zs = [v.co.z for v in bm.verts]
    z0, z1 = min(zs), max(zs)
    for v in bm.verts:   # centred like the old stone: from -0.6 to +0.6
        v.co.z = -0.6 + (v.co.z - z0) / max(z1 - z0, 1e-6) * 1.2
    bm.normal_update()
    return bm


def main():
    sc = scene()
    TEX.mkdir(parents=True, exist_ok=True)
    nimg = bpy.data.images.new("rocks_normal", ATLAS, ATLAS, alpha=False, float_buffer=True)
    nimg.colorspace_settings.name = "Non-Color"
    nimg.pixels.foreach_set(np.tile(np.array([0.5, 0.5, 1.0, 1.0], np.float32), ATLAS * ATLAS))
    aimg = bpy.data.images.new("rocks_ao", ATLAS, ATLAS, alpha=False, float_buffer=True)
    aimg.colorspace_settings.name = "Non-Color"
    aimg.pixels.foreach_set(np.ones(ATLAS * ATLAS * 4, np.float32))
    bpy.ops.mesh.primitive_plane_add(size=40, location=(0, 0, 0))   # the ground: shades the feet in the AO bake
    ground = bpy.context.active_object
    ground.name = "Ground"
    for folder, name, make, near, lod, cell, span, lod_cell, size in plan():
        bm = make()
        high = to_object(bm, name + "_high")
        bvh = BVHTree.FromBMesh(bm)
        bm.free()
        zs = [v.co.z for v in high.data.vertices]
        top = max(zs)
        is_cols = name == "basalt_columns"
        rolls = name == "boulder"     # a rolling boulder has no ground under it in its bake
        ground.hide_render = rolls
        cseed = zlib.crc32(name.encode()) % 997
        if is_cols:
            low_bm = columns_sculpt(51, lod=True)
            bmesh.ops.triangulate(low_bm, faces=low_bm.faces[:])
            low = to_object(low_bm, name)
            low_bm.free()
            for p in low.data.polygons:
                p.use_smooth = False
        else:
            low = decimated(high, name, near)
        unwrap(low, cell, span)
        colours(low, bvh, cseed, top, not rolls)
        bake_into(sc, low, high, nimg, "NORMAL", size)
        bake_into(sc, low, high, aimg, "AO", size)
        export(low, folder, name)
        if lod_cell is not None:
            if is_cols:
                lo = decimated(low, name + "_lod", 300)
            else:
                lo = decimated(high, name + "_lod", lod)
            unwrap(lo, lod_cell, 1)
            colours(lo, bvh, cseed, top, not rolls)
            bake_into(sc, lo, high, nimg, "NORMAL", size, 0.14)   # the LOD strays further from the sculpt
            bake_into(sc, lo, high, aimg, "AO", size, 0.14)
            export(lo, folder, name + "_lod")
            bpy.data.objects.remove(lo)
        bpy.data.objects.remove(low)
        bpy.data.objects.remove(high)
    for img, fname, chans in ((nimg, "rocks_normal.png", None), (aimg, "rocks_ao.png", None)):
        a = np.empty(ATLAS * ATLAS * 4, np.float32)
        img.pixels.foreach_get(a)
        a = a.reshape(ATLAS, ATLAS, 4)[::-1, :, :3]
        write_png(TEX / fname, (np.clip(a, 0.0, 1.0) * 255.0 + 0.5).astype(np.uint8))
        print("  textures/rocks/" + fname)


if __name__ == "__main__":
    main()
