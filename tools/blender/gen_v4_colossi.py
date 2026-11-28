"""v4 colossi (spec v4 §5): cosmic-horror giants, each at least 100x the 1.75 m explorer.

Run: /root/tools/bpyenv/bin/python tools/blender/gen_v4_colossi.py [name ...]
Names: horizon_strider tide_chorister eye_cluster   (no arguments = all)
Output: game/assets/models/creatures/creature_<name>.glb (near LOD) and creature_<name>_far.glb
(far LOD: same part names, a third of the triangles). Built at true size in metres (species
scale 1.0), +Z up, facing Blender -Y (Godot +Z).

Parts the game animates (game/scripts/creatures/colossus.gd):
  horizon_strider  Body (origin at the body centre), Neck (origin at the neck root, carries the head),
                   LegUpper_0..5 (origin at the hip) and LegLower_0..5 (origin at the knee; the lowest
                   vertex is the foot), Tentacle_0..7 (origin at the root). Legs: even = left (+X),
                   odd = right (-X); 0/1 front, 2/3 middle, 4/5 back. 260 m tall.
  tide_chorister   Body (origin at the waterline it sings from), Crown (origin at the mouth).
                   90 m below the waterline, 120 m above: 210 m.
  eye_cluster      Body (origin at the centre of the mass), EyeTemplate (one eye at the origin,
                   pupil toward -Y), Eye_0..N markers (an octahedron per eye: centre = eye centre,
                   size = eye diameter). The game draws the eyes as one MultiMesh that follows the
                   player. 320 m across.
Materials: Skin (flesh), Glow (emissive), Bone, Crystal, EyeWhite, Pupil, Dark.
All designs are original.
"""
import math
import random
import sys

sys.path.insert(0, str(__import__("pathlib").Path(__file__).resolve().parent))
import bpy  # noqa: E402
import bmesh  # noqa: E402
from mathutils import Vector, noise  # noqa: E402

import common as C  # noqa: E402
import gen_v3_assets as V  # noqa: E402
from charkit import MB, flat, shell  # noqa: E402

TAU = math.tau
REPORT = []


def mat(name, col, rough=0.7, metal=0.0):
    return C.material(name, col, rough=rough, metal=metal)


def finish(name, far):
    tris = C.tri_count()
    nm = f"creature_{name}{'_far' if far else ''}"
    print(f"[colossi] {nm}: tris={tris}")
    REPORT.append((nm, tris))
    C.export("creatures", nm)


def lump(mb, c, r, material, sub=2, amp=0.25, freq=1.4, seed=0, squash=(1, 1, 1)):
    """Displaced icosphere: a fleshy lobe."""
    bm = bmesh.new()
    bmesh.ops.create_icosphere(bm, subdivisions=sub, radius=1.0)
    off = Vector((seed * 3.1, seed * 1.7, seed * 2.3))
    for v in bm.verts:
        n = v.co.normalized()
        d = noise.noise(n * freq + off) * 0.7 + noise.noise(n * freq * 2.7 + off) * 0.3
        v.co = Vector((n.x * squash[0], n.y * squash[1], n.z * squash[2])) * (1.0 + amp * d)
    return V.add_bm(mb, bm, material, V.xform(c, (0, 0, 0), (r, r, r)))


def octa(mb, c, r, material):
    """An 8-triangle marker (eye positions)."""
    c = Vector(c)
    P = [c + Vector(d) * r for d in ((1, 0, 0), (-1, 0, 0), (0, 1, 0), (0, -1, 0), (0, 0, 1), (0, 0, -1))]
    F = [(0, 2, 4), (2, 1, 4), (1, 3, 4), (3, 0, 4), (2, 0, 5), (1, 2, 5), (3, 1, 5), (0, 3, 5)]
    return mb.add(P, F, material)


# ================================================================== horizon strider
STRIDER_HIPS = [(1, -22.0), (-1, -22.0), (1, 0.0), (-1, 0.0), (1, 22.0), (-1, 22.0)]   # (side, y)


def horizon_strider(far=False):
    """Six needle legs arching above a hanging, ribbed body; a long neck lifts an eyeless crowned head
    into the clouds; tentacles droop beneath. 260 m."""
    C.reset()
    k = 0.5 if far else 1.0
    seg = lambda n: max(4, int(round(n * k)))   # noqa: E731
    sk = C.material("Skin", (0.34, 0.31, 0.4), rough=0.6)
    dk = mat("Dark", (0.08, 0.07, 0.1), 0.5)
    bone = mat("Bone", (0.62, 0.6, 0.66), 0.5)
    gl = V.glow((0.55, 0.85, 1.0), 4.0)
    # body: a sagging ribbed pod hung from a ring of hips
    b = MB()
    ctrl = [(0, 46, 126), (0, 28, 136), (0, 6, 141), (0, -16, 140), (0, -34, 134), (0, -44, 128)]
    sp = V.smooth(ctrl, 3 if not far else 2)
    rr = V.interp([4.0, 16.0, 21.0, 20.0, 14.0, 7.0], len(sp))
    V.tube(b, sp, rr, sk, n=seg(16), up=(0, 0, 1), sx=1.0, sy=0.85, prof=lambda j, i: 1.0 if i % 2 == 0 else 0.93)
    for i in range(2, len(sp) - 2, 2 if not far else 3):
        for s in (-1, 1):
            p = sp[i] + Vector((s * rr[i] * 0.8, 0, -rr[i] * 0.35))
            V.ico(b, p, 1.6 + 0.6 * math.sin(i), gl, sub=1)
    # hip ring
    V.lathe(b, [(0.0, 147.0), (17.0, 147.0), (19.0, 151.0), (12.0, 155.0), (0.0, 156.0)], bone, n=seg(14),
            M=V.xform((0, 0, 0), (0, 0, 0), (1.0, 2.0, 1.0)))
    b.build("Body", origin=(0, 0, 138))
    # neck and crowned head (head in the clouds)
    nb = MB()
    nctrl = [(0, -30, 143), (0, -42, 168), (0, -48, 196), (0, -45, 222), (0, -38, 240), (0, -34, 247)]
    npts = V.smooth(nctrl, 3 if not far else 2)
    V.tube(nb, npts, V.interp([6.5, 5.0, 4.0, 3.6, 3.4, 3.0], len(npts)), sk, n=seg(10),
           prof=lambda j, i: 1.0 if i % 3 else 1.08)
    hc = Vector((0, -36, 249))
    V.sphere(nb, hc, (7.5, 13.0, 6.5), sk, seg=seg(12), rings=seg(8), rot=(0.35, 0, 0))
    V.sphere(nb, hc + Vector((0, -9, -2.5)), (5.0, 6.0, 3.0), dk, seg=seg(10), rings=seg(6), rot=(0.35, 0, 0))
    for j in range(5 if far else 9):   # a ring of pale glowing pits in place of a face
        a = (j / (5 if far else 9) - 0.5) * 2.2
        V.ico(nb, hc + Vector((math.sin(a) * 6.0, -10.5 + abs(math.sin(a)) * 3.5, -1.5 + math.cos(a) * 2.0)), 0.9, gl, sub=1)
    for j in range(6 if far else 10):  # crown filaments rising to 260 m
        a = j / (6 if far else 10) * TAU
        p0 = hc + Vector((math.cos(a) * 5.0, math.sin(a) * 8.0 + 2.0, 4.0))
        tip = p0 + Vector((math.cos(a) * 4.0, math.sin(a) * 4.0 + 2.0, 260.0 - p0.z - 0.4))
        pts = V.smooth([p0, p0 * 0.5 + tip * 0.5 + Vector((math.cos(a) * 3.0, math.sin(a) * 2.0, 0)), tip], 2)
        V.tube(nb, pts, V.interp([0.9, 0.6, 0.0], len(pts)), bone, n=seg(5))
    nb.build("Neck", origin=nctrl[0])
    # legs
    for i, (s, y) in enumerate(STRIDER_HIPS):
        hip = Vector((s * 14.0, y, 150.0))
        knee = Vector((s * 62.0, y * 1.8, 222.0))
        foot = Vector((s * 118.0, y * 3.2, 0.0))
        ub = MB()
        mid = hip * 0.5 + knee * 0.5 + Vector((0, 0, 5.0))
        V.tube(ub, V.smooth([hip, mid, knee], 2), V.interp([3.4, 3.0, 2.7], 5), sk, n=seg(8))
        V.sphere(ub, knee, 4.6, bone, seg=seg(10), rings=seg(6))
        V.ico(ub, knee + Vector((s * 3.0, 0, 3.4)), 1.3, gl, sub=1)
        for t in (0.3, 0.6):   # spines along the upper leg
            p = hip + (knee - hip) * t
            V.cyl(ub, p, p + Vector((s * 2.0, 0, 7.0)), 1.0, 0.0, dk, n=4)
        ub.build(f"LegUpper_{i}", origin=hip)
        lb = MB()
        bow = Vector((s * 12.0, y * 0.25, 0))
        lpts = V.smooth([knee, knee * 0.7 + foot * 0.3 + bow, knee * 0.35 + foot * 0.65 + bow * 0.9, foot], 3 if not far else 2)
        V.tube(lb, lpts, V.interp([2.7, 2.1, 1.5, 0.0], len(lpts)), sk, n=seg(8))
        for t in (0.25, 0.5, 0.75):   # bone rings down the needle
            j = int(t * (len(lpts) - 1))
            d = (lpts[j + 1] - lpts[j]).normalized()
            r = V.interp([2.7, 2.1, 1.5, 0.0], len(lpts))[j] * 1.25
            V.tube(lb, [lpts[j] - d * 1.2, lpts[j] + d * 1.2], [r, r], bone, n=seg(8))
        lb.build(f"LegLower_{i}", origin=knee)
    # drooping tentacles under the body
    for j in range(4 if far else 8):
        a = (j / (4 if far else 8)) * TAU + 0.3
        root = Vector((math.cos(a) * 9.0, 6.0 + math.sin(a) * 26.0, 124.0))
        L = 62.0 + 18.0 * math.sin(j * 2.1)
        tb = MB()
        cc = [root, root + Vector((math.cos(a) * 6, math.sin(a) * 3, -L * 0.35)),
              root + Vector((math.cos(a) * 9, math.sin(a) * 5 - 3, -L * 0.7)),
              root + Vector((math.cos(a) * 7 + 3 * math.sin(j), math.sin(a) * 6, -L)),
              root + Vector((math.cos(a) * 3, math.sin(a) * 4 + 5, -L * 1.06))]
        pts = V.smooth(cc, 3 if not far else 2)
        V.tube(tb, pts, V.interp([2.4, 1.8, 1.2, 0.7, 0.2], len(pts)), sk, n=seg(6))
        V.ico(tb, pts[-1], 1.1, gl, sub=1)
        tb.build(f"Tentacle_{j}", origin=root)
    finish("horizon_strider", far)


# ================================================================== tide chorister
def tide_chorister(far=False):
    """A tube rising 120 m out of the sea (90 m below), ribbed and studded with hundreds of glowing
    pores in spiral rows, its open mouth fringed with fronds. 210 m."""
    C.reset()
    k = 0.5 if far else 1.0
    seg = lambda n: max(5, int(round(n * k)))   # noqa: E731
    sk = C.material("Skin", (0.2, 0.3, 0.36), rough=0.45)
    pale = mat("Bone", (0.6, 0.72, 0.74), 0.5)
    gl = V.glow((0.35, 1.0, 0.85), 4.5)
    b = MB()
    ctrl = [(0, 0, -90), (2, 3, -40), (6, 6, 10), (4, 2, 55), (-3, -4, 95), (-6, -8, 117)]
    sp = V.smooth(ctrl, 4 if not far else 2)
    rr = V.interp([20.0, 17.0, 15.0, 13.0, 11.5, 12.5], len(sp))
    V.tube(b, sp, rr, sk, n=seg(18), prof=lambda j, i: 1.0 if i % 2 == 0 else 0.95, cap1=False)
    # pores: spiral rows of glowing pits, denser near the top
    rng = random.Random(7)
    count = 120 if far else 380
    for n in range(count):
        t = (n + 0.5) / count
        h = t ** 0.8
        idx = min(len(sp) - 2, int(h * (len(sp) - 1)))
        f = h * (len(sp) - 1) - idx
        c = sp[idx] * (1 - f) + sp[idx + 1] * f
        r = rr[idx] * (1 - f) + rr[idx + 1] * f
        a = n * 2.39996 + rng.uniform(-0.1, 0.1)   # golden angle spiral
        d = Vector((math.cos(a), math.sin(a), 0))
        pr = (1.9 if far else 1.1) * (0.8 + 0.4 * rng.random())
        p = c + d * (r * 0.97)
        with flat(b):
            octa(b, p, pr, gl)
    # mouth ring and fronds
    top = sp[-1]
    b.build("Body", origin=(0, 0, 0))
    cb = MB()
    V.lathe(cb, [(10.0, top.z - 4), (14.0, top.z - 2), (15.5, top.z + 2), (12.0, top.z + 3), (10.0, top.z + 1)], pale,
            n=seg(18), M=V.xform((top.x, top.y, 0)), cap=False, loop=True)
    for j in range(8 if far else 14):
        a = j / (8 if far else 14) * TAU
        p0 = top + Vector((math.cos(a) * 13.0, math.sin(a) * 13.0, 2.0))
        tip = p0 + Vector((math.cos(a) * 12.0, math.sin(a) * 12.0, 3.0 - 2.0 * (j % 3)))
        pts = V.smooth([p0, p0 * 0.5 + tip * 0.5 + Vector((0, 0, 4.5)), tip], 2)
        V.tube(cb, pts, V.interp([1.6, 1.2, 0.2], len(pts)), sk, n=seg(5))
        V.ico(cb, tip, 0.9, gl, sub=1)
    cb.build("Crown", origin=top)
    finish("tide_chorister", far)


# ================================================================== eye cluster
def eye_cluster(far=False):
    """A floating mass of flesh lobes and crystal spars, 320 m across, with dozens of eyes and
    hanging feelers."""
    C.reset()
    sk = C.material("Skin", (0.52, 0.36, 0.4), rough=0.5)
    vein = mat("Dark", (0.22, 0.1, 0.14), 0.5)
    cry = mat("Crystal", (0.62, 0.8, 0.95), 0.15, 0.3)
    gl = V.glow((1.0, 0.72, 0.35), 4.0)
    white = mat("EyeWhite", (0.88, 0.84, 0.72), 0.25)
    pupil = mat("Pupil", (0.02, 0.01, 0.02), 0.2)
    rng = random.Random(11)
    b = MB()
    lump(b, (0, 0, 0), 96.0, sk, sub=4 if far else 5, amp=0.22, freq=1.2, seed=1, squash=(1.1, 1.0, 0.82))
    lobes = []
    for n in range(12):   # the same lobes, spars and eyes in both models (the eyes sit on the lobes)
        d = Vector((rng.uniform(-1, 1), rng.uniform(-1, 1), rng.uniform(-0.6, 0.7))).normalized()
        r = rng.uniform(34, 62)
        c = d * (96 * 0.95 + r * 0.25)
        lump(b, c, r, sk if n % 3 else vein, sub=2 if far else 3, amp=0.3, freq=1.8, seed=n + 3)
        lobes.append((c, r))
    for n in range(18):   # crystal spars breaking out of the flesh
        d = Vector((rng.uniform(-1, 1), rng.uniform(-1, 1), rng.uniform(-0.3, 1.0))).normalized()
        p0 = d * 80.0
        L = rng.uniform(40, 95)
        with flat(b):
            V.cyl(b, p0, p0 + d * L, rng.uniform(5, 10), 0.0, cry, n=5)
    for n in range(10):   # feelers hanging below
        a = n / 10 * TAU + 0.2
        root = Vector((math.cos(a) * 60, math.sin(a) * 60, -70))
        L = rng.uniform(80, 140)
        pts = V.smooth([root, root + Vector((math.cos(a) * 12, math.sin(a) * 12, -L * 0.5)),
                        root + Vector((math.cos(a) * 6, math.sin(a) * 20, -L))], 3 if not far else 2)
        V.tube(b, pts, V.interp([5.0, 3.0, 0.4], len(pts)), sk, n=6 if not far else 4)
        V.ico(b, pts[-1], 2.0, gl, sub=1)
    b.build("Body", origin=(0, 0, 0))
    # the eye template: sclera, a glowing amber iris and a slit pupil looking along -Y
    e = MB()
    V.sphere(e, (0, 0, 0), 1.0, white, seg=10 if far else 16, rings=6 if far else 10)
    V.sphere(e, (0, -0.86, 0), (0.62, 0.22, 0.62), gl, seg=8 if far else 12, rings=4 if far else 6)
    V.sphere(e, (0, -1.02, 0), (0.12, 0.1, 0.46), pupil, seg=6 if far else 8, rings=4)
    e.build("EyeTemplate", origin=(0, 0, 0))
    # eye markers on the surface of the mass and its lobes
    placed = []
    for n in range(40):
        for attempt in range(30):
            if rng.random() < 0.55 or not lobes:
                d = Vector((rng.uniform(-1, 1), rng.uniform(-1, 1), rng.uniform(-0.9, 0.8))).normalized()
                c, rad = d * 96 * 0.92, rng.uniform(7, 16)
                c = Vector((c.x * 1.1, c.y, c.z * 0.82))
            else:
                lc, lr = lobes[rng.randrange(len(lobes))]
                d = Vector((rng.uniform(-1, 1), rng.uniform(-1, 1), rng.uniform(-1, 1))).normalized()
                c, rad = lc + d * lr * 0.95, rng.uniform(5, 11)
            if c.length < 100 and n > 4 and rng.random() < 0.3:
                continue
            if all((c - q).length > (rad + qr) * 1.1 for q, qr in placed):
                placed.append((c, rad))
                break
    for i, (c, rad) in enumerate(placed):
        mm = MB()
        with flat(mm):
            octa(mm, c, rad, white)
        mm.build(f"Eye_{i}", origin=c)
    finish("eye_cluster", far)


NAMES = {"horizon_strider": horizon_strider, "tide_chorister": tide_chorister, "eye_cluster": eye_cluster}

if __name__ == "__main__":
    wanted = sys.argv[1:] or list(NAMES)
    for nm in wanted:
        if nm not in NAMES:
            sys.exit(f"unknown colossus {nm!r}; choose from {', '.join(NAMES)}")
    for nm in wanted:
        NAMES[nm](False)
        NAMES[nm](True)
    print("\nsummary")
    for nm, tris in REPORT:
        print(f"  {nm:34s} tris={tris:6d}")
