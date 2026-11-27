"""Generate the 10 creature archetypes used by the 20 species (data/species.gd).
Run: /root/tools/bpyenv/bin/python tools/blender/gen_creatures.py
Materials: "Skin" (tinted with the species colour in Godot), "Glow" (emissive, same hue),
"Dark" (eyes/claws, untinted). Wings/tails are separate named objects for animation.
Heads point toward Blender -Y, which the glTF +Y-up export turns into Godot +Z
(so in Godot a creature "looks" along its local +Z).
"""
import math
import sys

sys.path.insert(0, str(__import__("pathlib").Path(__file__).resolve().parent))
import bpy  # noqa: E402
from mathutils import Vector  # noqa: E402

import common as C  # noqa: E402


def skin():
    return C.material("Skin", (0.85, 0.85, 0.85), rough=0.55)


def glow():
    return C.material("Glow", (0.9, 0.95, 1.0), rough=0.3, emit=(0.9, 0.95, 1.0), emit_strength=2.5)


def dark():
    return C.material("Dark", (0.05, 0.05, 0.07), rough=0.3)


def legs(n_pairs, body_len, y0, height, spread, thick=0.06, name="Legs"):
    parts = []
    for i in range(n_pairs):
        y = y0 + (i / max(1, n_pairs - 1) - 0.5) * body_len
        for side in (-1, 1):
            upper = C.add_cyl(r=thick, depth=spread, verts=5, loc=(side * spread * 0.45, y, height + 0.1), rot=(0, side * 1.1, 0))
            lower = C.add_cyl(r=thick * 0.8, depth=height * 1.2, verts=5, loc=(side * spread * 0.9, y, height * 0.5), rot=(0, side * -0.25, 0))
            parts += [upper, lower]
    o = C.join(parts, name)
    C.assign(o, dark())
    return o


def eyes(y, z, sep, r=0.07):
    for side in (-1, 1):
        e = C.add_uv_sphere(r, 8, 6, loc=(side * sep, y, z), name=f"Eye{side}")
        C.assign(e, dark())


def jelly():
    C.reset()
    bell = C.add_uv_sphere(1.0, 20, 10, loc=(0, 0, 1.6), scale=(1.0, 1.0, 0.75), name="Body")
    C.apply_transforms(bell)
    for v in bell.data.vertices:
        if v.co.z < -0.1:
            v.co.z = -0.1 + (v.co.z + 0.1) * 0.15
    C.assign(bell, glow())
    tents = []
    for k in range(8):
        a = k / 8 * math.tau
        pts = [Vector((math.cos(a) * 0.6, math.sin(a) * 0.6, 1.4 - i * 0.35)) for i in range(6)]
        for i in range(5):
            mid = (pts[i] + pts[i + 1]) / 2 + Vector((math.sin(i + k) * 0.08, 0, 0))
            tents.append(C.add_cyl(r=0.05 * (1 - i / 6), depth=0.38, verts=4, loc=mid))
    t = C.join(tents, "Tentacles")
    C.assign(t, skin())
    C.export("creatures", "creature_jelly")


def mantis():
    C.reset()
    abd = C.add_uv_sphere(0.45, 12, 8, loc=(0, 0.75, 1.0), scale=(0.8, 1.6, 0.8), name="Body")
    C.assign(abd, skin())
    thorax = C.add_uv_sphere(0.25, 10, 6, loc=(0, -0.25, 1.3), scale=(0.8, 2.2, 0.8))
    C.assign(thorax, skin())
    head = C.add_uv_sphere(0.28, 10, 6, loc=(0, -0.85, 1.75), scale=(1.3, 0.9, 0.9), name="Head")
    C.assign(head, skin())
    eyes(-1.05, 1.82, 0.26, 0.09)
    for side in (-1, 1):
        arm = C.add_cyl(r=0.06, depth=0.9, verts=5, loc=(side * 0.25, -0.75, 1.3), rot=(0.9, 0, 0), name=f"Arm_{'L' if side < 0 else 'R'}")
        blade = C.add_cyl(r=0.05, depth=0.7, verts=4, r2=0.01, loc=(side * 0.25, -1.05, 0.95), rot=(-0.4, 0, 0))
        a = C.join([arm, blade], f"Arm_{'L' if side < 0 else 'R'}")
        C.assign(a, glow())
    legs(2, 0.7, 0.3, 1.0, 0.9)
    C.export("creatures", "creature_mantis")


def beetle():
    C.reset()
    shell = C.add_uv_sphere(1.0, 18, 10, loc=(0, 0, 0.75), scale=(0.9, 1.25, 0.6), name="Body")
    C.assign(shell, skin())
    seam = C.add_cube((0.04, 2.3, 0.05), loc=(0, 0.05, 1.33), name="Seam")
    C.assign(seam, glow())
    head = C.add_uv_sphere(0.4, 10, 6, loc=(0, -1.25, 0.65), scale=(1.1, 0.8, 0.7), name="Head")
    C.assign(head, dark())
    horn = C.add_cyl(r=0.12, depth=0.8, verts=6, r2=0.01, loc=(0, -1.6, 0.95), rot=(-0.9, 0, 0), name="Horn")
    C.assign(horn, glow())
    legs(3, 1.4, 0.0, 0.5, 1.2, 0.07)
    C.export("creatures", "creature_beetle")


def manta():
    C.reset()
    body = C.add_uv_sphere(0.6, 14, 8, loc=(0, 0, 0), scale=(1.0, 1.6, 0.35), name="Body")
    C.assign(body, skin())
    for side, nm in ((-1, "Wing_L"), (1, "Wing_R")):
        bpy.ops.mesh.primitive_plane_add(size=1.0, location=(0, 0, 0))
        w = C.active()
        w.name = nm
        me = w.data
        # triangle-ish wing: root at x=0, tip at x=2.4*side
        coords = [(0, -0.7, 0), (0, 0.9, 0), (side * 2.4, 0.2, 0.05), (side * 1.2, -0.4, 0.02)]
        for v, co in zip(me.vertices, coords):
            v.co = Vector(co)
        bpy.ops.object.mode_set(mode="EDIT")
        bpy.ops.mesh.select_all(action="SELECT")
        bpy.ops.mesh.extrude_region_move(TRANSFORM_OT_translate={"value": (0, 0, 0.06)})
        bpy.ops.object.mode_set(mode="OBJECT")
        C.assign(w, glow())
        w.location = (side * 0.45, 0, 0)
    tail = C.add_cyl(r=0.06, depth=1.8, verts=4, r2=0.01, loc=(0, 1.8, 0), rot=(math.pi / 2, 0, 0), name="Tail")
    C.assign(tail, skin())
    eyes(-0.9, 0.12, 0.25)
    C.export("creatures", "creature_manta")


def flower():
    C.reset()
    stem = C.add_cyl(r=0.08, depth=1.6, verts=6, loc=(0, 0, 0.8), name="Stem")
    C.assign(stem, C.material("Stalk", (0.3, 0.55, 0.35), rough=0.8))
    petals = []
    for layer, (n, rad, z, tilt) in enumerate([(8, 0.9, 1.6, 0.5), (6, 0.6, 1.7, 0.9)]):
        for k in range(n):
            a = k / n * math.tau + layer * 0.3
            p = C.add_uv_sphere(0.5, 8, 5, loc=(math.cos(a) * rad * 0.6, math.sin(a) * rad * 0.6, z),
                                scale=(0.9, 0.35, 0.08))
            p.rotation_euler = (0, -tilt, a)
            petals.append(p)
    pe = C.join(petals, "Body")
    C.assign(pe, skin())
    core = C.add_uv_sphere(0.25, 10, 6, loc=(0, 0, 1.75), name="Core")
    C.assign(core, glow())
    pad = C.add_cyl(r=1.1, depth=0.06, verts=12, loc=(0, 0, 0.02), name="Pad")
    C.assign(pad, C.material("Stalk", (0.3, 0.55, 0.35), rough=0.8))
    C.export("creatures", "creature_flower")


def mushroom():
    C.reset()
    import random
    rnd = random.Random(2)
    stalks, caps, spots = [], [], []
    for k in range(5):
        a = k / 5 * math.tau
        d = 0 if k == 0 else rnd.uniform(0.6, 1.1)
        h = 2.2 if k == 0 else rnd.uniform(0.8, 1.5)
        x, y = math.cos(a) * d, math.sin(a) * d
        stalks.append(C.add_cyl(r=0.12 + h * 0.03, depth=h, verts=7, loc=(x, y, h / 2)))
        c = C.add_uv_sphere(0.3 + h * 0.22, 12, 6, loc=(x, y, h), scale=(1, 1, 0.55))
        caps.append(c)
        spots.append(C.add_uv_sphere(0.08, 6, 4, loc=(x + 0.15, y, h + 0.25)))
    C.assign(C.join(stalks, "Stalks"), C.material("Stalk", (0.85, 0.82, 0.75), rough=0.8))
    C.assign(C.join(caps, "Body"), skin())
    C.assign(C.join(spots, "Spots"), glow())
    C.export("creatures", "creature_mushroom")


def cactus():
    C.reset()
    parts = [C.add_cyl(r=0.35, depth=2.2, verts=6, loc=(0, 0, 1.1))]
    for side, h in ((1, 1.0), (-1, 1.4)):
        parts.append(C.add_cyl(r=0.22, depth=0.8, verts=6, loc=(side * 0.55, 0, h), rot=(0, math.pi / 2, 0)))
        parts.append(C.add_cyl(r=0.22, depth=0.9, verts=6, loc=(side * 0.9, 0, h + 0.45)))
    b = C.join(parts, "Body")
    C.shade_flat(b)
    C.assign(b, skin())
    tips = [C.add_uv_sphere(0.16, 8, 5, loc=loc) for loc in ((0, 0, 2.25), (0.9, 0, 1.9), (-0.9, 0, 2.3))]
    C.assign(C.join(tips, "Tips"), glow())
    C.export("creatures", "creature_cactus")


def worm():
    C.reset()
    import random
    rnd = random.Random(7)
    tubes, plumes = [], []
    for k in range(7):
        a = rnd.uniform(0, math.tau)
        d = 0 if k == 0 else rnd.uniform(0.3, 0.9)
        h = rnd.uniform(1.0, 2.2)
        x, y = math.cos(a) * d, math.sin(a) * d
        tubes.append(C.add_cyl(r=0.11, depth=h, verts=7, loc=(x, y, h / 2)))
        plumes.append(C.add_uv_sphere(0.2, 8, 5, loc=(x, y, h + 0.12), scale=(1, 1, 1.4)))
    C.assign(C.join(tubes, "Tubes"), C.material("Stalk", (0.9, 0.88, 0.82), rough=0.6))
    C.assign(C.join(plumes, "Body"), glow())
    C.export("creatures", "creature_worm")


def ooze():
    C.reset()
    b = C.add_ico(1.0, 3, loc=(0, 0, 0.55), scale=(1.2, 1.0, 0.6), name="Body")
    C.apply_transforms(b)
    C.displace(b, 0.18, 1.4, 5)
    C.decimate(b, 0.5)
    C.shade_smooth(b)
    C.assign(b, C.material("Skin", (0.9, 0.9, 0.9), rough=0.15))
    core = C.add_ico(0.3, 1, loc=(0, 0, 0.6), name="Core")
    C.assign(core, glow())
    C.export("creatures", "creature_ooze")


def drake():
    C.reset()
    body = C.add_uv_sphere(0.6, 14, 8, loc=(0, 0, 0), scale=(0.8, 1.8, 0.7), name="Body")
    C.assign(body, skin())
    neck = C.add_cyl(r=0.22, depth=1.0, verts=7, loc=(0, -1.2, 0.35), rot=(-1.1, 0, 0))
    head = C.add_uv_sphere(0.32, 10, 6, loc=(0, -1.75, 0.6), scale=(0.8, 1.5, 0.7), name="Head")
    C.assign(C.join([neck, head], "Head"), skin())
    eyes(-2.05, 0.7, 0.16, 0.06)
    for side, nm in ((-1, "Wing_L"), (1, "Wing_R")):
        bpy.ops.mesh.primitive_plane_add(size=1.0)
        w = C.active()
        w.name = nm
        coords = [(0, -0.6, 0), (0, 0.6, 0), (side * 3.0, 0.9, 0.1), (side * 2.2, -0.5, 0.05)]
        for v, co in zip(w.data.vertices, coords):
            v.co = Vector(co)
        bpy.ops.object.mode_set(mode="EDIT")
        bpy.ops.mesh.select_all(action="SELECT")
        bpy.ops.mesh.extrude_region_move(TRANSFORM_OT_translate={"value": (0, 0, 0.05)})
        bpy.ops.object.mode_set(mode="OBJECT")
        C.assign(w, glow())
        w.location = (side * 0.4, -0.1, 0.25)
    tail = C.add_cyl(r=0.2, depth=2.4, verts=6, r2=0.02, loc=(0, 2.1, 0), rot=(math.pi / 2, 0, 0), name="Tail")
    C.assign(tail, skin())
    C.export("creatures", "creature_drake")


if __name__ == "__main__":
    for fn in (jelly, mantis, beetle, manta, flower, mushroom, cactus, worm, ooze, drake):
        fn()
