"""Generate environment props (rocks, plants, crystals, ruins, bridges, vents).
Run: /root/tools/bpyenv/bin/python tools/blender/gen_props.py
Neutral "Skin" colours are tinted per planet in Godot; "Glow" is recoloured too.
"""
import math
import random
import sys

sys.path.insert(0, str(__import__("pathlib").Path(__file__).resolve().parent))
import bpy  # noqa: E402
from mathutils import Vector  # noqa: E402

import common as C  # noqa: E402

SKIN = lambda: C.material("Skin", (0.75, 0.75, 0.75), rough=0.85)  # noqa: E731
GLOW = lambda: C.material("Glow", (0.6, 0.9, 1.0), rough=0.3, emit=(0.6, 0.9, 1.0), emit_strength=3.0)  # noqa: E731


def rock(name, seed, scale):
    C.reset()
    o = C.add_ico(1.0, 3, scale=scale)
    C.apply_transforms(o)
    C.displace(o, strength=0.32, scale=1.6, seed=seed)
    C.displace(o, strength=0.08, scale=5.0, seed=seed + 5)
    C.decimate(o, 0.55)
    C.shade_flat(o)
    C.assign(o, SKIN())
    o.location.z = scale[2] * 0.55
    C.export("props", name)


def crystal_cluster():
    C.reset()
    rnd = random.Random(3)
    parts = []
    for i in range(9):
        h = rnd.uniform(1.2, 3.6)
        a = rnd.uniform(0, math.tau)
        d = rnd.uniform(0, 0.9)
        o = C.add_cyl(r=rnd.uniform(0.18, 0.4), depth=h, verts=6, r2=0.02, loc=(math.cos(a) * d, math.sin(a) * d, h * 0.45),
                      rot=(rnd.uniform(-0.45, 0.45), rnd.uniform(-0.45, 0.45), 0))
        parts.append(o)
    o = C.join(parts, "Crystals")
    C.shade_flat(o)
    C.assign(o, GLOW())
    base = C.add_ico(0.9, 1, loc=(0, 0, 0.1), scale=(1.2, 1.2, 0.4), name="Base")
    C.shade_flat(base)
    C.assign(base, SKIN())
    C.export("props", "crystal_cluster")


def tree_jungle():
    C.reset()
    rnd = random.Random(5)
    pts = C.bend_points(8, 14.0, 1.6, 2)
    segs = []
    for i in range(len(pts) - 1):
        a, b = pts[i], pts[i + 1]
        mid = (a + b) / 2
        d = b - a
        r = 0.75 * (1 - i / len(pts)) + 0.22
        o = C.add_cyl(r=r, depth=d.length * 1.08, verts=7, loc=mid)
        o.rotation_mode = "QUATERNION"
        o.rotation_quaternion = Vector((0, 0, 1)).rotation_difference(d.normalized())
        segs.append(o)
    trunk = C.join(segs, "Trunk")
    C.assign(trunk, C.material("Bark", (0.35, 0.27, 0.2), rough=0.95))
    top = pts[-1]
    leaves = []
    for k in range(3):
        o = C.add_uv_sphere(1.0, 12, 6, loc=(top.x + rnd.uniform(-1, 1), top.y + rnd.uniform(-1, 1), top.z - k * 1.3),
                            scale=(4.5 - k * 0.8, 4.5 - k * 0.8, 1.1))
        leaves.append(o)
    can = C.join(leaves, "Canopy")
    C.apply_transforms(can)
    C.displace(can, 0.35, 0.8, 9)
    C.shade_flat(can)
    C.assign(can, SKIN())
    for k in range(5):
        a = k / 5 * math.tau
        g = C.add_uv_sphere(0.28, 8, 5, loc=(top.x + math.cos(a) * 3.2, top.y + math.sin(a) * 3.2, top.z - 1.6), name=f"Pod{k}")
        C.assign(g, GLOW())
    C.export("props", "alien_tree_jungle")


def tree_mushroom():
    C.reset()
    stalk = C.add_cyl(r=0.55, depth=7.0, verts=10, r2=0.35, loc=(0, 0, 3.5), name="Stalk")
    C.assign(stalk, C.material("Bark", (0.78, 0.74, 0.66), rough=0.9))
    cap = C.add_uv_sphere(1.0, 18, 8, loc=(0, 0, 7.2), scale=(3.4, 3.4, 1.5), name="Cap")
    C.apply_transforms(cap)
    bm_verts = [v for v in cap.data.vertices if v.co.z < -0.2]
    for v in bm_verts:
        v.co.z = -0.2 + (v.co.z + 0.2) * 0.25
    C.displace(cap, 0.15, 1.2, 4)
    C.assign(cap, SKIN())
    for k in range(10):
        a = k / 10 * math.tau
        s = C.add_uv_sphere(0.22, 8, 5, loc=(math.cos(a) * 2.2, math.sin(a) * 2.2, 8.1), name=f"Spot{k}")
        C.assign(s, GLOW())
    C.export("props", "alien_tree_mushroom")


def cactus_prism():
    C.reset()
    parts = [C.add_cyl(r=0.5, depth=4.2, verts=6, loc=(0, 0, 2.1))]
    for side, h in [(1, 2.2), (-1, 2.8)]:
        arm = C.add_cyl(r=0.32, depth=1.4, verts=6, loc=(side * 0.9, 0, h), rot=(0, math.pi / 2, 0))
        up = C.add_cyl(r=0.32, depth=1.8, verts=6, loc=(side * 1.5, 0, h + 0.85))
        parts += [arm, up]
    o = C.join(parts, "Cactus")
    C.shade_flat(o)
    C.assign(o, C.material("Glow", (0.95, 0.9, 0.5), rough=0.2, emit=(0.9, 0.8, 0.3), emit_strength=1.2))
    C.export("props", "cactus_prism")


def obsidian_pillar():
    C.reset()
    rnd = random.Random(8)
    parts = []
    for i in range(7):
        a = rnd.uniform(0, math.tau)
        d = 0.0 if i == 0 else rnd.uniform(0.8, 1.6)
        h = rnd.uniform(4, 9) if i == 0 else rnd.uniform(2, 6)
        parts.append(C.add_cyl(r=0.7, depth=h, verts=6, loc=(math.cos(a) * d, math.sin(a) * d, h / 2)))
    o = C.join(parts, "Pillars")
    C.shade_flat(o)
    C.assign(o, C.material("Skin", (0.12, 0.1, 0.12), rough=0.25, metal=0.2))
    C.export("props", "obsidian_pillar")


def ice_spire():
    C.reset()
    rnd = random.Random(11)
    parts = []
    for i in range(5):
        h = rnd.uniform(5, 14)
        a = rnd.uniform(0, math.tau)
        d = 0 if i == 0 else rnd.uniform(0.8, 2.0)
        parts.append(C.add_cyl(r=rnd.uniform(0.8, 1.6), depth=h, verts=5, r2=0.05, loc=(math.cos(a) * d, math.sin(a) * d, h / 2),
                               rot=(rnd.uniform(-0.2, 0.2), rnd.uniform(-0.2, 0.2), 0)))
    o = C.join(parts, "Spire")
    C.shade_flat(o)
    C.assign(o, C.material("Skin", (0.75, 0.88, 0.98), rough=0.15))
    C.export("props", "ice_spire")


def ruin_arch():
    C.reset()
    import bmesh
    stone = C.material("Skin", (0.55, 0.52, 0.6), rough=0.8)
    parts = []
    for side in (-1, 1):
        parts.append(C.add_cube((1.6, 1.6, 9.0), loc=(side * 6, 0, 4.5)))
    bpy.ops.mesh.primitive_torus_add(major_radius=6.0, minor_radius=0.8, major_segments=24, minor_segments=6)
    tor = C.active()
    bm = bmesh.new()
    bm.from_mesh(tor.data)
    bmesh.ops.delete(bm, geom=[v for v in bm.verts if v.co.y < -0.05], context="VERTS")
    bm.to_mesh(tor.data)
    bm.free()
    tor.rotation_euler = (math.pi / 2, 0, 0)  # half ring now spans +Z
    tor.location = (0, 0, 9.0)
    C.apply_transforms(tor)
    bpy.ops.object.transform_apply(location=True, rotation=False, scale=False)
    parts.append(tor)
    o = C.join(parts, "Arch")
    C.displace(o, 0.12, 1.5, 3)
    C.shade_flat(o)
    C.assign(o, stone)
    for side in (-1, 1):
        g = C.add_cube((0.12, 1.7, 6.0), loc=(side * 5.15, 0, 4.2), name=f"Glyph{side}")
        C.assign(g, GLOW())
    C.export("props", "ruin_arch")


def bridge():
    C.reset()
    deck = C.add_cube((4.0, 34.0, 0.6), loc=(0, 0, 0), name="Deck")
    C.assign(deck, C.material("Skin", (0.45, 0.42, 0.52), rough=0.6, metal=0.4))
    rails = []
    for side in (-1, 1):
        rails.append(C.add_cube((0.2, 34.0, 0.25), loc=(side * 1.9, 0, 1.0)))
        for k in range(7):
            rails.append(C.add_cube((0.18, 0.18, 1.0), loc=(side * 1.9, -15 + k * 5, 0.5)))
    r = C.join(rails, "Rails")
    C.assign(r, C.material("Skin", (0.45, 0.42, 0.52), rough=0.6, metal=0.4))
    for side in (-1, 1):
        g = C.add_cube((0.08, 34.0, 0.08), loc=(side * 1.98, 0, 0.32), name=f"Edge{side}")
        C.assign(g, GLOW())
    C.export("props", "bridge_architect")


def stepping_stone():
    C.reset()
    o = C.add_cyl(r=1.4, depth=1.2, verts=9, loc=(0, 0, 0.0))
    C.apply_transforms(o)
    C.displace(o, 0.15, 1.5, 2)
    C.shade_flat(o)
    C.assign(o, SKIN())
    C.export("props", "stepping_stone")


def geyser_vent():
    C.reset()
    o = C.add_cyl(r=3.2, depth=1.6, verts=14, r2=1.1, loc=(0, 0, 0.6), name="Mound")
    C.apply_transforms(o)
    C.displace(o, 0.25, 1.0, 6)
    C.shade_flat(o)
    C.assign(o, C.material("Skin", (0.85, 0.92, 1.0), rough=0.3))
    hole = C.add_cyl(r=0.9, depth=0.1, verts=12, loc=(0, 0, 1.42), name="Hole")
    C.assign(hole, C.material("Glow", (0.4, 0.8, 1.0), emit=(0.3, 0.7, 1.0), emit_strength=1.5))
    C.export("props", "geyser_vent")


def fumarole():
    C.reset()
    o = C.add_cyl(r=2.6, depth=1.3, verts=12, r2=0.8, loc=(0, 0, 0.5), name="Mound")
    C.apply_transforms(o)
    C.displace(o, 0.3, 1.2, 12)
    C.shade_flat(o)
    C.assign(o, C.material("Skin", (0.35, 0.3, 0.25), rough=0.9))
    sulfur = []
    rnd = random.Random(4)
    for k in range(8):
        a = rnd.uniform(0, math.tau)
        sulfur.append(C.add_ico(0.35, 1, loc=(math.cos(a) * 1.4, math.sin(a) * 1.4, 0.9), scale=(1, 1, 0.6)))
    s = C.join(sulfur, "Sulfur")
    C.assign(s, C.material("Glow", (0.98, 0.85, 0.2), rough=0.5, emit=(0.9, 0.7, 0.1), emit_strength=0.6))
    C.export("props", "fumarole")


def core_altar():
    C.reset()
    ped = C.add_cyl(r=2.2, depth=1.2, verts=8, r2=1.6, loc=(0, 0, 0.6), name="Pedestal")
    C.assign(ped, C.material("Skin", (0.35, 0.33, 0.42), rough=0.5, metal=0.5))
    ring = C.add_cyl(r=1.7, depth=0.15, verts=8, loc=(0, 0, 1.25), name="Ring")
    C.assign(ring, GLOW())
    bpy.ops.mesh.primitive_ico_sphere_add(radius=0.9, subdivisions=0, location=(0, 0, 3.0))
    core = C.active()
    core.name = "Core"
    core.scale = (1, 1, 1.5)
    C.shade_flat(core)
    C.assign(core, C.material("Glow", (1.0, 0.95, 0.55), emit=(1.0, 0.85, 0.3), emit_strength=4.0))
    C.export("props", "core_altar")


def monolith():
    C.reset()
    o = C.add_cube((2.2, 0.8, 7.5), loc=(0, 0, 3.75), name="Monolith")
    C.apply_transforms(o)
    C.displace(o, 0.05, 2.0, 7)
    C.assign(o, C.material("Skin", (0.18, 0.17, 0.22), rough=0.35, metal=0.3))
    for k in range(6):
        g = C.add_cube((1.4, 0.05, 0.12), loc=(0, -0.42, 1.5 + k * 0.9), name=f"Glyph{k}")
        C.assign(g, GLOW())
    C.export("props", "monolith")


if __name__ == "__main__":
    rock("rock_a", 1, (1.4, 1.2, 0.9))
    rock("rock_b", 2, (2.2, 1.6, 1.4))
    rock("rock_c", 3, (1.0, 1.0, 1.8))
    crystal_cluster()
    tree_jungle()
    tree_mushroom()
    cactus_prism()
    obsidian_pillar()
    ice_spire()
    ruin_arch()
    bridge()
    stepping_stone()
    geyser_vent()
    fumarole()
    core_altar()
    monolith()
