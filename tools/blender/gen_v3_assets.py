"""Generate the v3 assets (docs/superpowers/specs/2026-11-27-exolens-v3-design.md §2-4, §9):
cosmic-horror creatures, ruin and alien props, the market kit, crowd citizens and mural textures.

Run: /root/tools/bpyenv/bin/python tools/blender/gen_v3_assets.py [group ...]
Groups: creatures props market citizens murals   (no arguments = all groups)

Conventions (see common.py): metres, +Z up, models face Blender -Y (Godot +Z), feet/base at z=0.
Materials: "Skin" is tinted by the game, "Glow" becomes the emissive accent, every other name keeps
its own colour ("Cloth" on the market stall is tinted per stall, "Mural" receives a mural texture).
Animated parts are separate objects with their pivot as the object origin:
  creature_leviathan   Leg_0..Leg_5  origin at the hip joint, swung about local X.
                       Even = left (+X), odd = right (-X); 0/1 front, 2/3 middle, 4/5 back.
  creature_eye_flower  Head          origin at the stalk top, the eye looks along -Y.
  creature_flesh_tree  Pulse         origin at the centre of the glowing pod cluster.
  creature_sentinel    Head          origin at the neck.
  citizen_*            Body (origin at the hip centre), Leg_L / Leg_R (hip joints),
                       Arm_L / Arm_R (shoulders). Left = +X because the citizen faces -Y.
  props/mural_wall     Mural         12 m x 6 m quad facing -Y, UV 0..1 (U left->right, V bottom->top).
Murals: game/assets/murals/<name>.png, 512x256 RGB (web size, spec v3 §12), drawn on a 1024x512 canvas
and rendered at 50 % with an orthographic camera.
"""
import math
import random
import sys

sys.path.insert(0, str(__import__("pathlib").Path(__file__).resolve().parent))
import bpy  # noqa: E402  (bpy first: it provides bmesh)
import bmesh  # noqa: E402
from mathutils import Euler, Matrix, Vector, noise  # noqa: E402

import common as C  # noqa: E402

TAU = math.tau
MURALS = C.ROOT / "game" / "assets" / "murals"


# ------------------------------------------------------------------ materials
def skin(col=(0.8, 0.8, 0.8), rough=0.7):
    return C.material("Skin", col, rough=rough)


def glow(col=(0.6, 0.95, 1.0), strength=3.0):
    return C.material("Glow", col, rough=0.3, emit=col, emit_strength=strength)


def mat(name, col, rough=0.7, metal=0.0):
    return C.material(name, col, rough=rough, metal=metal)


# ------------------------------------------------------------------ mesh builder
class MB:
    """Collects vertices and faces from many primitives and turns them into ONE object.
    Every primitive keeps outward-facing winding so normals are right without recalculation."""

    def __init__(self):
        self.v, self.f, self.fm, self.mats = [], [], [], []

    def add(self, verts, faces, material, M=None):
        base = len(self.v)
        for p in verts:
            p = Vector(p)
            self.v.append(M @ p if M is not None else p)
        per_face = material if isinstance(material, list) else [material] * len(faces)
        for fc, m in zip(faces, per_face):
            if m not in self.mats:
                self.mats.append(m)
            self.f.append(tuple(base + i for i in fc))
            self.fm.append(self.mats.index(m))
        return range(base, len(self.v))

    def tris(self):
        return sum(len(f) - 2 for f in self.f)

    def jitter(self, rng, amp, freq=1.0, seed=0, axes=(1, 1, 1)):
        """Position-based noise: coincident vertices of different primitives move together."""
        off = Vector((seed * 17.31, seed * 5.13, seed * 11.71))
        for i in rng:
            p = self.v[i]
            d = noise.noise_vector(p * freq + off)
            self.v[i] = p + Vector((d.x * amp * axes[0], d.y * amp * axes[1], d.z * amp * axes[2]))

    def build(self, name, origin=(0, 0, 0)):
        o = Vector(origin)
        me = bpy.data.meshes.new(name)
        me.from_pydata([tuple(p - o) for p in self.v], [], self.f)
        for m in self.mats:
            me.materials.append(m)
        me.polygons.foreach_set("material_index", self.fm)
        me.polygons.foreach_set("use_smooth", [False] * len(self.f))
        me.update()
        ob = bpy.data.objects.new(name, me)
        bpy.context.scene.collection.objects.link(ob)
        ob.location = o
        return ob


def xform(c=(0, 0, 0), rot=(0, 0, 0), scale=(1, 1, 1)):
    if not isinstance(scale, (list, tuple)):
        scale = (scale, scale, scale)
    R = rot.to_4x4() if isinstance(rot, Matrix) else Euler(rot).to_matrix().to_4x4()
    return Matrix.Translation(Vector(c)) @ R @ Matrix.Diagonal((*scale, 1.0))


def perp(t):
    a = Vector((0, 0, 1)) if abs(t.z) < 0.9 else Vector((1, 0, 0))
    return t.cross(a).normalized()


def rings_mesh(mb, rings, material, cap0=True, cap1=True, loop=False, M=None, band_mats=None):
    """Skin a list of rings. Each ring is a list of n points ordered counter-clockwise about the
    direction of travel (ring i -> i+1), or a single apex point. Faces point outward."""
    verts, faces, fmat, idx = [], [], [], []
    n = max(len(r) for r in rings)
    for r in rings:
        idx.append(list(range(len(verts), len(verts) + len(r))))
        verts.extend(Vector(p) for p in r)
    m = len(idx)
    for i in range(m if loop else m - 1):
        A, B = idx[i], idx[(i + 1) % m]
        bmat = band_mats[min(i, len(band_mats) - 1)] if band_mats else material
        if len(A) == 1 and len(B) == 1:
            continue
        for j in range(n):
            j1 = (j + 1) % n
            if len(A) == 1:
                faces.append((A[0], B[j1], B[j]))
            elif len(B) == 1:
                faces.append((A[j], A[j1], B[0]))
            else:
                faces.append((A[j], A[j1], B[j1], B[j]))
            fmat.append(bmat)
    if not loop:
        if cap0 and len(idx[0]) > 2:
            faces.append(tuple(reversed(idx[0])))
            fmat.append(band_mats[0] if band_mats else material)
        if cap1 and len(idx[-1]) > 2:
            faces.append(tuple(idx[-1]))
            fmat.append(band_mats[-1] if band_mats else material)
    return mb.add(verts, faces, fmat, M)


def tube(mb, pts, radii, material, n=6, cap0=True, cap1=True, up=None, sx=1.0, sy=1.0,
         twist=0.0, prof=None, M=None, a0=0.0):
    """Tapered tube along a polyline. up: fixed hint for the cross-section frame (else parallel
    transport). sx/sy scale the cross-section along the frame's N (towards up) / B axes.
    prof(j, i) multiplies the radius of vertex j on ring i (ribs, frills)."""
    pts = [Vector(p) for p in pts]
    m = len(pts)
    if not isinstance(radii, (list, tuple)):
        radii = [radii] * m
    rings, N, prev = [], None, None
    for i in range(m):
        T = (pts[min(i + 1, m - 1)] - pts[max(i - 1, 0)]).normalized()
        if up is not None:
            u = Vector(up)
            N = u - u.dot(T) * T
            N = N.normalized() if N.length > 1e-6 else perp(T)
        elif N is None:
            N = perp(T)
        else:
            N = prev.rotation_difference(T) @ N
            N = (N - N.dot(T) * T).normalized()
        prev = T
        B = T.cross(N)
        r = radii[i]
        if r <= 1e-6:
            rings.append([pts[i]])
            continue
        ring = []
        for j in range(n):
            a = a0 + j / n * TAU + twist * i
            k = prof(j, i) if prof else 1.0
            ring.append(pts[i] + (N * math.cos(a) * sx + B * math.sin(a) * sy) * r * k)
        rings.append(ring)
    return rings_mesh(mb, rings, material, cap0, cap1, M=M)


def cyl(mb, p0, p1, r0, r1, material, n=8, caps=True):
    return tube(mb, [p0, p1], [r0, r1], material, n=n, cap0=caps, cap1=caps, a0=math.pi / n)


def lathe(mb, prof, material, n=12, M=None, k=None, a0=0.0, loop=False, cap=True):
    """Surface of revolution about +Z. prof = [(r, z), ...] traversed counter-clockwise in the
    (r, z) half-plane (bottom -> outside up -> top) so faces point outward. k(j, i) scales r."""
    rings = []
    for i, (r, z) in enumerate(prof):
        if r <= 1e-6:
            rings.append([Vector((0, 0, z))])
            continue
        ring = []
        for j in range(n):
            a = a0 + j / n * TAU
            kk = k(j, i) if k else 1.0
            ring.append(Vector((math.cos(a) * r * kk, math.sin(a) * r * kk, z)))
        rings.append(ring)
    return rings_mesh(mb, rings, material, cap, cap, loop=loop, M=M)


def sphere(mb, c, r, material, seg=10, rings=6, rot=(0, 0, 0)):
    prof = [(math.sin(math.pi * i / rings), -math.cos(math.pi * i / rings)) for i in range(rings + 1)]
    prof[0], prof[-1] = (0.0, -1.0), (0.0, 1.0)
    return lathe(mb, prof, material, n=seg, M=xform(c, rot, r if isinstance(r, (list, tuple)) else (r, r, r)))


def add_bm(mb, bm, material, M=None):
    bm.verts.index_update()
    verts = [v.co.copy() for v in bm.verts]
    faces = [tuple(v.index for v in f.verts) for f in bm.faces]
    bm.free()
    return mb.add(verts, faces, material, M)


def box(mb, c, s, material, rot=(0, 0, 0), bev=0.0):
    """Box of full size s centred at c; bev > 0 chamfers every edge (44 tris instead of 12)."""
    bm = bmesh.new()
    bmesh.ops.create_cube(bm, size=1.0)
    for v in bm.verts:
        v.co = Vector((v.co.x * s[0], v.co.y * s[1], v.co.z * s[2]))
    if bev > 0:
        bev = min(bev, min(s) * 0.45)
        bmesh.ops.bevel(bm, geom=list(bm.edges) + list(bm.verts), offset=bev, offset_type="OFFSET",
                        segments=1, profile=0.5, affect="EDGES", clamp_overlap=True)
    return add_bm(mb, bm, material, xform(c, rot))


def beam(mb, p0, p1, w, d, material, bev=0.0, up=(0, 0, 1)):
    """Box spanning p0 -> p1; w across (perpendicular to up), d along the remaining axis."""
    p0, p1 = Vector(p0), Vector(p1)
    Z = (p1 - p0).normalized()
    u = Vector(up) if abs(Z.dot(Vector(up))) < 0.95 else Vector((0, 1, 0))
    X = u.cross(Z).normalized()
    Y = Z.cross(X)
    R = Matrix((X, Y, Z)).transposed()
    return box(mb, (p0 + p1) / 2, (w, d, (p1 - p0).length), material, rot=R, bev=bev)


def ico(mb, c, r, material, sub=2, scale=(1, 1, 1), rot=(0, 0, 0)):
    """Icosphere: sub=1 -> 20 tris, sub=2 -> 80 tris."""
    bm = bmesh.new()
    bmesh.ops.create_icosphere(bm, subdivisions=sub, radius=1.0)
    return add_bm(mb, bm, material, xform(c, rot, tuple(s * r for s in scale)))


def poly(mb, pts, material, facing=None):
    """One planar polygon; if facing is given the winding is chosen so the normal points that way."""
    pts = [Vector(p) for p in pts]
    if facing is not None:
        nrm = Vector()
        for i in range(len(pts)):
            nrm += pts[i].cross(pts[(i + 1) % len(pts)])
        if nrm.dot(Vector(facing)) < 0:
            pts.reverse()
    return mb.add(pts, [tuple(range(len(pts)))], material)


def prism(mb, poly2d, z0, z1, material, M=None):
    """Extrude a 2D polygon (local XY) from z0 to z1 along local Z."""
    area = sum(poly2d[i][0] * poly2d[(i + 1) % len(poly2d)][1] - poly2d[(i + 1) % len(poly2d)][0] * poly2d[i][1]
               for i in range(len(poly2d)))
    if area < 0:
        poly2d = list(reversed(poly2d))
    rings = [[Vector((x, y, z0)) for x, y in poly2d], [Vector((x, y, z1)) for x, y in poly2d]]
    return rings_mesh(mb, rings, material, M=M)


def section(c, U, V, w, h, n=8, p=2.0, a0=None, jag=None):
    """Ring of n points around c in the plane (U, V), counter-clockwise about U x V.
    p > 2 squares the superellipse; jag(j) adds a per-vertex radial factor."""
    a0 = math.pi / n if a0 is None else a0
    c, U, V = Vector(c), Vector(U), Vector(V)
    pts = []
    for j in range(n):
        a = a0 + j / n * TAU
        ca, sa = math.cos(a), math.sin(a)
        k = jag(j) if jag else 1.0
        x = math.copysign(abs(ca) ** (2 / p), ca) * w * k
        y = math.copysign(abs(sa) ** (2 / p), sa) * h * k
        pts.append(c + U * x + V * y)
    return pts


def loft_z(mb, secs, material, n=8, p=2.4, cap0=True, cap1=True, band_mats=None):
    """Vertical loft: secs = [(cx, cy, z, half_w, half_d), ...] bottom to top (or z=apex with w=0)."""
    rings = []
    for cx, cy, z, w, d in secs:
        rings.append([Vector((cx, cy, z))] if w <= 0 else section((cx, cy, z), (1, 0, 0), (0, 1, 0), w, d, n, p))
    return rings_mesh(mb, rings, material, cap0, cap1, band_mats=band_mats)


def smooth(ctrl, per=3):
    """Catmull-Rom resample; control point i lands on output index i*per."""
    P = [Vector(p) for p in ctrl]
    out = []
    for i in range(len(P) - 1):
        p0, p1, p2, p3 = P[max(i - 1, 0)], P[i], P[i + 1], P[min(i + 2, len(P) - 1)]
        for k in range(per):
            t = k / per
            t2, t3 = t * t, t * t * t
            out.append(0.5 * ((2 * p1) + (-p0 + p2) * t + (2 * p0 - 5 * p1 + 4 * p2 - p3) * t2
                              + (-p0 + 3 * p1 - 3 * p2 + p3) * t3))
    out.append(P[-1])
    return out


def interp(vals, m):
    out = []
    for i in range(m):
        f = i / (m - 1) * (len(vals) - 1)
        k = min(int(f), len(vals) - 2)
        t = f - k
        out.append(vals[k] * (1 - t) + vals[k + 1] * t)
    return out


REPORT = []


def finish(group, name, budget=None):
    objs = sorted((o for o in bpy.context.scene.objects if o.type == "MESH"), key=lambda o: o.name)
    tris = C.tri_count()
    parts = ", ".join(f"{o.name}@({o.location.x:.2f},{o.location.y:.2f},{o.location.z:.2f})" for o in objs)
    over = "" if budget is None or tris <= budget else f"   !!! OVER BUDGET {budget}"
    print(f"[{group}] {name}: tris={tris}{'' if budget is None else f'/{budget}'}  objects: {parts}{over}")
    REPORT.append((group, name, tris, budget, [o.name for o in objs]))
    C.export(group, name)


# ================================================================== creatures
def leviathan():
    """Colossal hunched walker: six spindly legs (Leg_0..Leg_5), drooping tentacles, eye cluster."""
    C.reset()
    sk = skin((0.7, 0.68, 0.82), 0.55)
    gl = glow((0.55, 0.95, 1.0), 3.5)
    dk = mat("Dark", (0.1, 0.09, 0.14), 0.4)
    b = MB()
    ctrl = [(0, 3.3, 1.75), (0, 2.6, 2.3), (0, 1.8, 2.85), (0, 0.9, 3.22), (0, -0.1, 3.28),
            (0, -1.0, 3.0), (0, -1.65, 2.5), (0, -2.1, 2.0)]
    sp = smooth(ctrl, 2)
    rr = interp([0.04, 0.4, 0.62, 0.72, 0.68, 0.54, 0.38, 0.28], len(sp))
    tube(b, sp, rr, sk, n=10, up=(0, 0, 1), sx=1.0, sy=0.82, prof=lambda j, i: 1.0 if i % 2 == 0 else 0.92)
    # dorsal plates and bioluminescent flank spots
    for i in range(2, len(sp) - 2, 2):
        top = sp[i] + Vector((0, 0, rr[i] * 0.92))
        s = rr[i] / 0.7
        cyl(b, top, top + Vector((0, 0.22, 0.42)) * s, 0.13 * s, 0.0, dk, n=4)
    for i in range(3, len(sp) - 3, 2):
        for side in (-1, 1):
            p = sp[i] + Vector((side * rr[i] * 0.82 * 0.94, 0, -rr[i] * 0.3))
            ico(b, p, 0.075, gl, sub=1, scale=(0.5, 1.0, 1.0))
    # head (drooping, nose down) with an eye cluster and tentacles
    hc, hr, hrot = Vector((0, -2.5, 1.75)), (0.5, 0.72, 0.46), (0.6, 0, 0)
    sphere(b, hc, hr, sk, seg=10, rings=7, rot=hrot)
    R = Euler(hrot).to_matrix()
    box(b, hc + R @ Vector((0, -0.45, 0.36)), (0.74, 0.26, 0.1), dk, rot=(0.3, 0, 0), bev=0.03)
    eyes = [(0, 0.14, 0.15), (-0.2, 0.25, 0.11), (0.2, 0.25, 0.11), (-0.11, 0.46, 0.085), (0.11, 0.46, 0.085),
            (-0.36, 0.08, 0.08), (0.36, 0.08, 0.08), (0, 0.6, 0.065), (-0.27, -0.1, 0.06), (0.27, -0.1, 0.06)]
    for dx, dz, r in eyes:
        d = Vector((dx, -1.0, dz))
        t = 1.0 / math.sqrt((d.x / hr[0]) ** 2 + (d.y / hr[1]) ** 2 + (d.z / hr[2]) ** 2)
        sphere(b, hc + R @ (d * t), r, gl, seg=8, rings=5)
    base = hc + R @ Vector((0, -0.25, -0.3))
    for k in range(7):
        a = k / 7 * TAU + 0.2
        ox, oy = math.cos(a) * 0.2, math.sin(a) * 0.15
        L = 1.05 + 0.2 * math.sin(k * 2.3)
        p0 = base + Vector((ox, oy, 0))
        cc = [p0, p0 + Vector((ox * 0.6, oy * 0.6 - 0.08, -L * 0.35)),
              p0 + Vector((ox * 1.1, oy * 0.8 - 0.04, -L * 0.7)),
              p0 + Vector((ox * 1.3 + 0.05 * math.sin(k * 3.1), oy - 0.1, -L * 0.95)),
              p0 + Vector((ox * 1.15, oy - 0.27, -L * 1.06))]
        pts = smooth(cc, 3)
        tube(b, pts, interp([0.075, 0.06, 0.045, 0.03, 0.014], len(pts)), sk, n=5)
        sphere(b, pts[-1], 0.04, gl, seg=6, rings=4)
    b.build("Body")
    # legs: even index = left (+X), odd = right (-X); front, middle, back pairs
    idx = 0
    for yh, fy in ((-1.2, -1.0), (0.05, 0.0), (1.3, 1.0)):
        zs = min(sp, key=lambda p: abs(p.y - yh)).z
        for side in (1, -1):
            hip = Vector((side * 0.42, yh, zs - 0.2))
            lc = [hip, hip + Vector((side * 0.6, fy * 0.15, 0.55)), hip + Vector((side * 1.25, fy * 0.35, 0.82)),
                  Vector((side * 2.05, yh + fy * 0.75, hip.z * 0.5 + 0.4)), Vector((side * 2.35, yh + fy * 1.0, 0.35)),
                  Vector((side * 2.42, yh + fy * 1.05, 0.0))]
            pts = smooth(lc, 3)
            lb = MB()
            tube(lb, pts, interp([0.15, 0.12, 0.095, 0.065, 0.04, 0.0], len(pts)), sk, n=6)
            sphere(lb, lc[2], 0.13, gl, seg=8, rings=5)
            ank = pts[12]
            cyl(lb, ank + Vector((0, 0, -0.06)), ank + Vector((0, 0, 0.06)), 0.085, 0.085, dk, n=6)
            lb.build(f"Leg_{idx}", origin=hip)
            idx += 1
    finish("creatures", "creature_leviathan", 8000)


def eye_flower():
    """Tall stalk with a bulb whose front is one big eye; the bulb is the object Head."""
    C.reset()
    sk = skin((0.78, 0.55, 0.86), 0.55)
    st = mat("Stalk", (0.3, 0.5, 0.42), 0.8)
    lf = mat("Leaf", (0.36, 0.66, 0.44), 0.7)
    sc = mat("Sclera", (0.96, 0.94, 0.9), 0.3)
    gl = glow((0.4, 1.0, 0.75), 3.0)
    dk = mat("Dark", (0.04, 0.04, 0.06), 0.25)
    b = MB()
    pts = smooth([(0, 0, 0), (0.07, 0.03, 0.45), (-0.06, 0.05, 1.0), (0.04, 0.0, 1.55), (0, 0, 2.0)], 2)
    tube(b, pts, interp([0.1, 0.08, 0.065, 0.055, 0.05], len(pts)), st, n=6)
    lathe(b, [(0.0, 0.0), (0.32, 0.0), (0.2, 0.08), (0.09, 0.17), (0.0, 0.19)], st, n=7)
    for a, z, L in ((0.3, 0.06, 0.8), (2.4, 0.08, 0.7), (4.3, 0.05, 0.75), (1.3, 0.95, 0.5)):
        d = Vector((math.cos(a), math.sin(a), 0))
        p0 = Vector((0.0, 0.0, z)) + d * 0.05
        lc = [p0, p0 + d * L * 0.35 + Vector((0, 0, 0.2 * L)), p0 + d * L * 0.75 + Vector((0, 0, 0.12 * L)),
              p0 + d * L + Vector((0, 0, -0.06))]
        lp = smooth(lc, 2)
        tube(b, lp, interp([0.015, 0.16 * L, 0.11 * L, 0.0], len(lp)), lf, n=4, up=(0, 0, 1), sx=0.16, sy=1.0)
    b.build("Stalk")

    h = MB()
    top = Vector((0, 0, 2.0))
    for k in range(5):
        a = k / 5 * TAU + 0.3
        d = Vector((math.cos(a), math.sin(a), 0))
        tube(h, [top + Vector((0, 0, -0.03)), top + d * 0.2 + Vector((0, 0, 0.1)), top + d * 0.27 + Vector((0, 0, 0.32))],
             [0.04, 0.1, 0.0], sk, n=4, up=d, sx=0.3, sy=1.0)
    sphere(h, (0, 0.05, 2.27), (0.29, 0.29, 0.3), sk, seg=10, rings=7)
    ec = Vector((0, -0.12, 2.27))
    for k in range(8):
        a = k / 8 * TAU + TAU / 16
        rd = Vector((math.cos(a), 0, math.sin(a)))
        tube(h, [ec + rd * 0.19 + Vector((0, 0.03, 0)), ec + rd * 0.36 + Vector((0, 0.07, 0)),
                 ec + rd * 0.5 + Vector((0, 0.16, 0))], [0.03, 0.09, 0.0], sk, n=4, up=(0, -1, 0), sx=0.25, sy=1.0)
    sphere(h, ec, 0.235, sc, seg=12, rings=8)
    sphere(h, ec + Vector((0, -0.208, 0)), (0.13, 0.04, 0.13), gl, seg=12, rings=6)
    sphere(h, ec + Vector((0, -0.24, 0)), (0.035, 0.014, 0.095), dk, seg=8, rings=4)
    h.build("Head", origin=top)
    finish("creatures", "creature_eye_flower", 1500)


def flesh_tree():
    """Twisted ribbed trunk whose branches cradle a cluster of glowing pods (object Pulse)."""
    C.reset()
    sk = skin((0.84, 0.64, 0.66), 0.5)
    gl = glow((1.0, 0.55, 0.78), 3.0)
    b = MB()
    rib = lambda j, i: 1.0 if j % 2 == 0 else 0.74  # noqa: E731
    pts = smooth([(0, 0, -0.1), (0.12, 0.05, 0.7), (-0.12, 0.12, 1.5), (0.06, -0.06, 2.2), (0, 0, 2.7)], 3)
    tube(b, pts, interp([0.62, 0.42, 0.34, 0.3, 0.26], len(pts)), sk, n=12, twist=0.12, prof=rib)
    for k in range(5):
        a = k / 5 * TAU + 0.4
        d = Vector((math.cos(a), math.sin(a), 0))
        rp = smooth([d * 0.25 + Vector((0, 0, 0.55)), d * 0.7 + Vector((0, 0, 0.25)), d * 1.2 + Vector((0, 0, 0.05)),
                     d * 1.6 + Vector((0, 0, -0.12))], 2)
        tube(b, rp, interp([0.2, 0.15, 0.09, 0.0], len(rp)), sk, n=6, twist=0.2, prof=lambda j, i: 1.0 if j % 2 == 0 else 0.7)
    for k in range(5):
        a = k / 5 * TAU + 0.15
        d = Vector((math.cos(a), math.sin(a), 0))
        bp = smooth([Vector((0, 0, 2.45)) + d * 0.12, d * 0.75 + Vector((0, 0, 2.85)), d * 1.15 + Vector((0, 0, 3.45)),
                     d * 0.95 + Vector((0, 0, 4.0)), d * 0.45 + Vector((0, 0, 4.22))], 3)
        tube(b, bp, interp([0.2, 0.15, 0.11, 0.07, 0.0], len(bp)), sk, n=6, twist=0.25,
             prof=lambda j, i: 1.0 if j % 2 == 0 else 0.75)
    b.build("Trunk")
    p = MB()
    rnd = random.Random(4)
    pods = [(Vector((0, 0, 3.35)), 0.42)]
    for k in range(7):
        a = k / 7 * TAU + rnd.uniform(-0.2, 0.2)
        pods.append((Vector((math.cos(a) * 0.46, math.sin(a) * 0.46, 3.35 + rnd.uniform(-0.3, 0.35))), rnd.uniform(0.18, 0.27)))
    for c, r in pods:
        sphere(p, c, (r, r, r * 1.12), gl, seg=10, rings=7, rot=(rnd.uniform(-0.3, 0.3), rnd.uniform(-0.3, 0.3), 0))
    centre = sum((c for c, _ in pods), Vector()) / len(pods)
    p.build("Pulse", origin=centre)
    finish("creatures", "creature_flesh_tree", 3000)


def void_jelly():
    """Floating giant jellyfish: scalloped bell, glowing rim and spots, long tendrils. Origin = bell centre."""
    C.reset()
    sk = skin((0.64, 0.56, 0.92), 0.35)
    gl = glow((0.6, 0.85, 1.0), 3.5)
    b = MB()
    n = 24
    prof = [(0.0, -0.08), (0.45, -0.14), (0.85, -0.28), (1.15, -0.42), (1.3, -0.52), (1.42, -0.44),
            (1.45, -0.22), (1.36, 0.08), (1.14, 0.38), (0.78, 0.62), (0.38, 0.74), (0.0, 0.78)]
    lobes = lambda j, i: 1.0 + (0.07 * math.cos(8 * j / n * TAU) if 3 <= i <= 6 else 0.0)  # noqa: E731
    lathe(b, prof, sk, n=n, k=lobes)
    lathe(b, [(1.36, -0.55), (1.49, -0.52), (1.5, -0.42), (1.41, -0.45)], gl, n=n, loop=True,
          k=lambda j, i: 1.0 + 0.07 * math.cos(8 * j / n * TAU))
    for k in range(8):
        a = k / 8 * TAU + TAU / 16
        nrm = Vector((math.cos(a) * 0.55, math.sin(a) * 0.55, 0.83)).normalized()
        c = Vector((math.cos(a) * 0.95, math.sin(a) * 0.95, 0.5))
        sphere(b, c, (0.13, 0.13, 0.045), gl, seg=6, rings=4, rot=nrm.to_track_quat("Z", "Y").to_matrix())
    sphere(b, (0, 0, 0.77), (0.18, 0.18, 0.05), gl, seg=6, rings=4)
    for k in range(4):
        a = k / 4 * TAU + 0.4
        sphere(b, (math.cos(a) * 0.36, math.sin(a) * 0.36, -0.12), (0.2, 0.1, 0.05), gl, seg=6, rings=4, rot=(0, 0, a + math.pi / 2))
    for k in range(10):
        a = k / 10 * TAU + 0.15
        d, t = Vector((math.cos(a), math.sin(a), 0)), Vector((-math.sin(a), math.cos(a), 0))
        L = 1.8 + 0.2 * math.sin(k * 1.7)
        tc = [d * 1.18 + Vector((0, 0, -0.45))]
        for s in range(1, 6):
            f = s / 5
            tc.append(d * (1.18 - 0.25 * f) + t * 0.15 * math.sin(f * 5 + k) + Vector((0, 0, -0.45 - L * f)))
        tp = smooth(tc, 2)
        tube(b, tp, interp([0.05, 0.04, 0.03, 0.022, 0.014, 0.0], len(tp)), sk, n=4)
    for k in range(4):
        a = k / 4 * TAU + 0.4
        d = Vector((math.cos(a), math.sin(a), 0))
        ap = smooth([d * 0.12 + Vector((0, 0, -0.1)), d * 0.22 + Vector((0, 0, -0.55)), d * 0.18 + Vector((0, 0, -1.0)),
                     d * 0.3 + Vector((0, 0, -1.45))], 3)
        tube(b, ap, interp([0.13, 0.12, 0.08, 0.0], len(ap)), sk, n=6, twist=0.5, prof=lambda j, i: 1.0 if j % 2 == 0 else 0.45)
    b.build("Body")
    finish("creatures", "creature_void_jelly", 3000)


def sentinel():
    """Ancient stone guardian: torso on a plinth, hands on a planted sword, Head with a glowing eye slit."""
    C.reset()
    sk = skin((0.66, 0.64, 0.6), 0.85)
    gr = mat("Groove", (0.13, 0.12, 0.15), 0.9)
    gl = glow((0.45, 0.9, 1.0), 3.5)
    b = MB()
    box(b, (0, 0, 0.3), (1.6, 1.5, 0.6), sk, bev=0.06)
    box(b, (0, 0, 0.68), (1.36, 1.26, 0.16), sk, bev=0.04)
    # plinth carvings: groove frame and glowing glyphs on the front (y = -0.75)
    for z in (0.12, 0.5):
        box(b, (0, -0.752, z), (1.36, 0.02, 0.035), gr)
    for x in (-0.68, 0.68):
        box(b, (x, -0.752, 0.31), (0.035, 0.02, 0.4), gr)
    for k, (w, h) in enumerate(((0.06, 0.14), (0.14, 0.05), (0.06, 0.06), (0.14, 0.05), (0.06, 0.14))):
        box(b, (-0.4 + k * 0.2, -0.755, 0.31), (w, 0.02, h), gl)
    # torso
    box(b, (0, 0.02, 0.98), (0.62, 0.46, 0.44), sk, bev=0.05)
    box(b, (0, 0.0, 1.38), (0.78, 0.52, 0.4), sk, bev=0.05)
    box(b, (0, 0.0, 1.92), (1.08, 0.62, 0.72), sk, bev=0.07)
    for s in (-1, 1):
        box(b, (s * 0.66, 0.02, 2.2), (0.42, 0.56, 0.36), sk, bev=0.06)
        box(b, (s * 0.66, -0.262, 2.2), (0.3, 0.02, 0.03), gr)
    # panel lines on the chest / belly, chest emblem
    for z in (1.66, 2.16):
        box(b, (0, -0.312, z), (0.92, 0.02, 0.03), gr)
    box(b, (0, -0.312, 1.91), (0.03, 0.02, 0.46), gr)
    for z in (1.3, 1.46):
        box(b, (0, -0.262, z), (0.64, 0.02, 0.028), gr)
    box(b, (0, -0.322, 1.91), (0.15, 0.03, 0.15), gl, rot=(0, math.pi / 4, 0))
    box(b, (0, 0.312, 1.92), (0.03, 0.02, 0.6), gr)
    # arms reaching to the sword grip
    grip = Vector((0, -0.5, 1.36))
    for s in (-1, 1):
        sh = Vector((s * 0.68, 0.0, 2.08))
        el = Vector((s * 0.76, -0.18, 1.6))
        wr = Vector((s * 0.17, -0.48, 1.38))
        beam(b, sh, el, 0.26, 0.3, sk, bev=0.04)
        beam(b, el, wr, 0.24, 0.26, sk, bev=0.04)
        box(b, el, (0.3, 0.3, 0.26), sk, bev=0.06)
    box(b, grip, (0.42, 0.24, 0.22), sk, bev=0.05)
    box(b, grip + Vector((0, 0, 0.17)), (0.12, 0.12, 0.1), sk, bev=0.02)
    box(b, grip + Vector((0, 0, -0.16)), (0.52, 0.13, 0.08), sk, bev=0.02)
    prism(b, [(-0.08, -0.025), (0.08, -0.025), (0.08, 0.025), (-0.08, 0.025)], 0.0, 0.42, sk,
          M=xform((0, -0.5, 0.76)))
    box(b, (0, -0.528, 0.97), (0.03, 0.01, 0.3), gl)
    b.build("Body")
    h = MB()
    neck = Vector((0, 0, 2.28))
    box(h, (0, 0, 2.36), (0.26, 0.26, 0.16), sk, bev=0.03)
    box(h, (0, -0.02, 2.66), (0.46, 0.46, 0.5), sk, bev=0.06)
    box(h, (0, -0.24, 2.75), (0.52, 0.1, 0.08), sk, bev=0.02)
    box(h, (0, -0.257, 2.64), (0.34, 0.04, 0.055), gl)
    box(h, (0, -0.252, 2.5), (0.03, 0.02, 0.12), gr)
    box(h, (0, -0.02, 3.0), (0.08, 0.42, 0.22), sk, bev=0.02)
    for s in (-1, 1):
        box(h, (s * 0.25, 0.0, 2.66), (0.06, 0.3, 0.32), sk, bev=0.02)
    h.build("Head", origin=neck)
    finish("creatures", "creature_sentinel", 2500)


# ================================================================== props
def mural_wall():
    """Carved stone wall 14 x 8 x 1.5 m; raised frame with glowing grooves around a 12 x 6 m Mural quad."""
    C.reset()
    sk = skin((0.62, 0.58, 0.55), 0.85)
    gl = glow((0.45, 0.9, 1.0), 3.0)
    mm = mat("Mural", (1.0, 1.0, 1.0), 0.9)
    b = MB()
    box(b, (0, 0, 3.7), (14.0, 1.5, 7.4), sk, bev=0.06)  # wall body, front face y = -0.75
    weather = []
    weather.append(box(b, (0, -0.05, 0.33), (14.4, 1.9, 0.66), sk, bev=0.06))
    weather.append(box(b, (0, -0.05, 7.72), (14.6, 1.9, 0.56), sk, bev=0.08))
    weather.append(box(b, (0, -0.05, 7.4), (14.2, 1.75, 0.14), sk))
    for s in (-1, 1):
        weather.append(box(b, (s * 6.7, -0.1, 4.03), (0.6, 1.7, 6.74), sk, bev=0.05))
        box(b, (s * 6.7, -0.975, 4.0), (0.08, 0.02, 5.6), gl)
        for z in (1.0, 7.0):
            box(b, (s * 6.7, -0.978, z), (0.2, 0.02, 0.2), gl, rot=(0, math.pi / 4, 0))
    # raised frame around the mural (front at y = -0.9) with a glowing groove line
    for s in (-1, 1):
        box(b, (s * 6.18, -0.75, 4.0), (0.36, 0.3, 6.72), sk, bev=0.03)
        box(b, (s * 6.18, -0.905, 4.0), (0.06, 0.02, 6.4), gl)
    for z in (0.82, 7.18):
        box(b, (0, -0.75, z), (12.0, 0.3, 0.36), sk, bev=0.03)  # abuts the side strips, no coincident faces
        box(b, (0, -0.905, z), (12.4, 0.02, 0.06), gl)
    for x in (-6.18, 6.18):
        for z in (0.82, 7.18):
            box(b, (x, -0.91, z), (0.18, 0.02, 0.18), gl, rot=(0, math.pi / 4, 0))
    # glyph row on the cornice
    for k in range(13):
        x = -6.0 + k * 1.0
        w, h = ((0.1, 0.3), (0.3, 0.1), (0.16, 0.16))[k % 3]
        box(b, (x, -1.03, 7.72), (w, 0.02, h), gl)
    rnd = random.Random(3)
    for x in (-5.2, 4.6, 6.1):
        weather.append(ico(b, (x, -1.35, 0.12), rnd.uniform(0.35, 0.5), sk, sub=1, scale=(1.2, 1.0, 0.6),
                           rot=(0, 0, rnd.uniform(0, 3))))
    for rg in weather:
        b.jitter(rg, 0.035, 1.3, 2)
    b.build("Wall")
    # the mural quad: 12 x 6 m, 2 cm in front of the wall face, normal -Y, UV unflipped from the front
    me = bpy.data.meshes.new("Mural")
    me.from_pydata([(-6, -0.77, 1), (6, -0.77, 1), (6, -0.77, 7), (-6, -0.77, 7)], [], [(0, 1, 2, 3)])
    me.materials.append(mm)
    uv = me.uv_layers.new(name="UVMap")
    for li, co in zip(me.polygons[0].loop_indices, ((0, 0), (1, 0), (1, 1), (0, 1))):
        uv.data[li].uv = co
    me.update()
    ob = bpy.data.objects.new("Mural", me)
    bpy.context.scene.collection.objects.link(ob)
    finish("props", "mural_wall")


def statue_seated():
    """Seated colossus ~20 m: tall crowned head, hands resting on the knees, glowing eyes and emblem."""
    C.reset()
    sk = skin((0.72, 0.68, 0.6), 0.85)
    gl = glow((1.0, 0.8, 0.4), 3.5)
    b = MB()
    box(b, (0, -0.5, 0.6), (10.4, 11.8, 1.2), sk, bev=0.15)
    box(b, (0, -0.4, 1.35), (9.6, 11.0, 0.3), sk, bev=0.08)
    for k in range(9):
        w, h = ((0.25, 0.6), (0.6, 0.25), (0.35, 0.35))[k % 3]
        box(b, (-4.0 + k * 1.0, -6.41, 0.6), (w, 0.04, h), gl)
    # throne
    box(b, (0, 1.2, 3.8), (7.4, 6.4, 4.6), sk, bev=0.15)
    box(b, (0, 3.8, 9.55), (7.4, 1.2, 6.9), sk, bev=0.15)
    box(b, (0, 3.8, 13.25), (8.0, 1.5, 0.5), sk, bev=0.1)
    for s in (-1, 1):
        for y in (-0.6, 1.2, 3.0):
            box(b, (s * 3.705, y, 3.8), (0.02, 0.16, 3.2), gl)
    # legs
    box(b, (0, 0.9, 6.75), (4.2, 2.8, 1.4), sk, bev=0.25)
    for s in (-1, 1):
        beam(b, (s * 1.25, 1.0, 6.85), (s * 1.35, -3.3, 6.75), 1.9, 1.6, sk, bev=0.3)
        loft_z(b, [(s * 1.35, -3.5, 1.5, 0.78, 0.82), (s * 1.35, -3.5, 2.4, 0.75, 0.8), (s * 1.35, -3.52, 4.1, 0.86, 0.95),
                   (s * 1.35, -3.5, 6.0, 0.9, 0.95), (s * 1.35, -3.45, 7.1, 0.95, 1.0)], sk, n=8)
        box(b, (s * 1.35, -4.2, 1.95), (1.3, 2.4, 0.9), sk, bev=0.25)
    # torso, neck, head, crown
    loft_z(b, [(0, 0.9, 7.3, 1.9, 1.35), (0, 0.9, 8.8, 1.75, 1.25), (0, 0.9, 10.6, 2.3, 1.45), (0, 0.9, 12.3, 2.75, 1.4),
               (0, 0.9, 13.1, 2.2, 1.2)], sk, n=8)
    cyl(b, (0, 0.8, 12.8), (0, 0.75, 14.0), 0.95, 0.9, sk, n=8)
    loft_z(b, [(0, 0.55, 13.6, 0.85, 0.85), (0, 0.55, 14.3, 1.2, 1.15), (0, 0.55, 15.3, 1.3, 1.25), (0, 0.55, 16.2, 1.28, 1.22),
               (0, 0.58, 16.7, 1.2, 1.15)], sk, n=8)
    loft_z(b, [(0, 0.6, 16.6, 1.28, 1.22), (0, 0.6, 17.0, 1.42, 1.36), (0, 0.6, 18.4, 1.25, 1.15), (0, 0.6, 19.6, 0.8, 0.75),
               (0, 0.6, 20.3, 0.25, 0.25), (0, 0.6, 20.6, 0, 0)], sk, n=8)
    loft_z(b, [(0, 0.6, 16.92, 1.47, 1.41), (0, 0.6, 17.12, 1.47, 1.41)], gl, n=8)
    box(b, (0, -0.72, 17.7), (0.4, 0.12, 0.4), gl, rot=(0, math.pi / 4, 0))
    for s in (-1, 1):
        box(b, (s * 0.42, -0.64, 15.4), (0.55, 0.12, 0.16), gl)
    box(b, (0, -0.64, 15.68), (1.3, 0.2, 0.18), sk, bev=0.05)
    beam(b, (0, -0.68, 15.55), (0, -0.78, 14.8), 0.24, 0.24, sk, bev=0.05)
    box(b, (0, -0.63, 14.45), (0.5, 0.08, 0.06), sk)
    # chest emblem: glowing ring and diamond
    lathe(b, [(0.55, -0.05), (0.7, -0.05), (0.7, 0.05), (0.55, 0.05)], gl, n=12, loop=True,
          M=xform((0, -0.5, 10.7), (math.pi / 2, 0, 0)))
    box(b, (0, -0.52, 10.7), (0.42, 0.12, 0.42), gl, rot=(0, math.pi / 4, 0))
    # arms with hands on the knees
    for s in (-1, 1):
        sh, el, wr = Vector((s * 2.55, 0.9, 12.3)), Vector((s * 2.75, 0.9, 8.9)), Vector((s * 1.9, -2.6, 7.95))
        sphere(b, (s * 2.45, 0.9, 12.4), 0.95, sk, seg=8, rings=6)
        cyl(b, sh, el, 0.78, 0.66, sk, n=8)
        sphere(b, el, 0.66, sk, seg=8, rings=5)
        cyl(b, el, wr, 0.62, 0.5, sk, n=8)
        box(b, (s * 1.5, -3.45, 7.75), (1.25, 1.5, 0.5), sk, bev=0.15)
        for f in range(4):
            x = s * 1.5 + (f - 1.5) * 0.29
            beam(b, (x, -4.05, 7.78), (x, -4.55, 7.05), 0.24, 0.3, sk, bev=0.06)
    b.build("Statue")
    finish("props", "statue_seated", 6000)


def obelisk_glyph():
    """8 m tapered obelisk; six inset bands carry glowing base-6 glyph marks on every face."""
    C.reset()
    sk = skin((0.36, 0.35, 0.42), 0.55)
    gl = glow((0.45, 0.9, 1.0), 3.5)
    b = MB()
    box(b, (0, 0, 0.25), (2.3, 2.3, 0.5), sk, bev=0.06)
    box(b, (0, 0, 0.7), (1.85, 1.85, 0.4), sk, bev=0.05)
    z0, z1, w0, w1, inset, bh = 0.9, 7.25, 0.68, 0.44, 0.05, 0.56
    hw = lambda z: w0 + (w1 - w0) * (z - z0) / (z1 - z0)  # noqa: E731
    sq = lambda w, z: [Vector((w, -w, z)), Vector((w, w, z)), Vector((-w, w, z)), Vector((-w, -w, z))]  # noqa: E731
    bands = [1.75 + k * 0.98 for k in range(6)]
    zs = [(z0, 0.0)]
    for zc in bands:
        zs += [(zc - bh / 2, 0.0), (zc - bh / 2, inset), (zc + bh / 2, inset), (zc + bh / 2, 0.0)]
    zs.append((z1, 0.0))
    rings = [sq(hw(z) - ins, z) for z, ins in zs] + [[Vector((0, 0, 8.0))]]
    rings_mesh(b, rings, sk, band_mats=[sk] * (len(rings) - 2) + [gl])
    # glyphs: each face of each band shows a two-digit base-6 number (dots = digit, bar = place divider)
    for bi, zc in enumerate(bands):
        for face in range(4):
            num = (bi * 4 + face) * 7 % 35 + 1
            digits = (num // 6, num % 6)
            y = -(hw(zc) - inset) - 0.012
            marks = [(0.0, 0.0, 0.035, 0.2)]  # divider bar (u, v, half_w, half_h)
            for di, dval in enumerate(digits):
                u0 = -0.2 if di == 0 else 0.2
                if dval == 0:
                    marks.append((u0, 0.0, 0.1, 0.025))
                for k in range(dval):
                    row, col = (0, k) if k < 3 else (1, k - 3)
                    ncol = min(dval, 3) if row == 0 else dval - 3
                    marks.append((u0 + (col - (ncol - 1) / 2) * 0.11, 0.07 - row * 0.14, 0.035, 0.035))
            Rz = Matrix.Rotation(face * math.pi / 2, 4, "Z")
            for u, v, hu, hv in marks:
                quad = [Vector((u - hu, y, zc + v - hv)), Vector((u + hu, y, zc + v - hv)),
                        Vector((u + hu, y, zc + v + hv)), Vector((u - hu, y, zc + v + hv))]
                poly(b, [Rz @ q for q in quad], gl, facing=Rz @ Vector((0, -1, 0)))
    b.build("Obelisk")
    finish("props", "obelisk_glyph", 1500)


def observatory_stone():
    """5 m standing stone with a sighting hole near the top (axis along Y), glowing inlay."""
    C.reset()
    sk = skin((0.6, 0.58, 0.55), 0.9)
    gl = glow((1.0, 0.8, 0.4), 3.0)
    b = MB()
    secs = [(0.0, 0.95, 0.5), (1.2, 0.9, 0.48), (2.4, 0.86, 0.46), (3.4, 0.82, 0.44), (3.95, 0.78, 0.42)]
    r1 = rings_mesh(b, [section((0, 0, z), (1, 0, 0), (0, 1, 0), w, d, n=8, p=2.4) for z, w, d in secs], sk)
    prof = [(0.32, -0.42), (0.82, -0.42), (0.92, -0.3), (0.92, 0.3), (0.82, 0.42), (0.32, 0.42), (0.27, 0.3), (0.27, -0.3)]
    r2 = lathe(b, prof, sk, n=12, M=xform((0, 0, 4.12), (math.pi / 2, 0, 0), (0.95, 1.0, 1.0)), loop=True)
    b.jitter(r1, 0.05, 1.1, 4)
    b.jitter(r2, 0.035, 1.1, 4)
    lathe(b, [(0.3, 0.43), (0.4, 0.43), (0.4, 0.475), (0.3, 0.475)], gl, n=12, loop=True,
          M=xform((0, 0, 4.12), (math.pi / 2, 0, 0), (0.95, 1.0, 1.0)))
    for k in range(5):
        w, h = ((0.08, 0.22), (0.22, 0.08))[k % 2]
        box(b, (0, -0.45, 3.0 - k * 0.42), (w, 0.08, h), gl)
    b.build("Stone")
    finish("props", "observatory_stone", 800)


def arch_block(mb, cx, R, zs, zt, y0, y1, material, a_to=0.0, segs=12, ext=0.15):
    """Spandrel wall with a semicircular opening (front at y0). Angles run from pi (left spring)
    down to a_to; a_to > 0 leaves a broken end, which is capped."""
    xl, xr = cx - R - ext, cx + R + ext
    angs = [math.pi + (a_to - math.pi) * i / segs for i in range(segs + 1)]
    for c in (math.atan2(zt - zs, xr - cx), math.atan2(zt - zs, xl - cx)):
        if a_to < c < math.pi:
            angs.append(c)
    angs.sort(reverse=True)
    inner, outer = [], []
    for a in angs:
        dx, dz = math.cos(a), math.sin(a)
        ts = []
        if dx > 1e-6:
            ts.append((xr - cx) / dx)
        if dx < -1e-6:
            ts.append((xl - cx) / dx)
        if dz > 1e-6:
            ts.append((zt - zs) / dz)
        t = min(ts)
        inner.append((cx + R * dx, zs + R * dz))
        outer.append((cx + dx * t, zs + dz * t))
    n = len(angs)
    V = [Vector((x, y0, z)) for x, z in inner] + [Vector((x, y0, z)) for x, z in outer] + \
        [Vector((x, y1, z)) for x, z in inner] + [Vector((x, y1, z)) for x, z in outer]
    I0, O0, I1, O1 = 0, n, 2 * n, 3 * n
    F = []
    for i in range(n - 1):
        F.append((I0 + i, I0 + i + 1, O0 + i + 1, O0 + i))          # front (-Y)
        F.append((O1 + i, O1 + i + 1, I1 + i + 1, I1 + i))          # back (+Y)
        F.append((I0 + i, I1 + i, I1 + i + 1, I0 + i + 1))          # soffit
        F.append((O0 + i, O0 + i + 1, O1 + i + 1, O1 + i))          # top / sides
    rng = mb.add(V, F, material)
    if a_to > 1e-3:
        e = n - 1
        travel = V[I0 + e] - V[I0 + e - 1]
        poly(mb, [V[I0 + e], V[O0 + e], V[O1 + e], V[I1 + e]], material, facing=travel)
    return rng


def arch_ring(mb, cx, R0, R1, zs, y0, y1, material, a_to=0.0, segs=12):
    """Archivolt: curved beam of rectangular section between radii R0..R1."""
    rings = []
    for i in range(segs + 1):
        a = math.pi + (a_to - math.pi) * i / segs
        rd = Vector((math.cos(a), 0, math.sin(a)))
        c = Vector((cx, 0, zs))
        rings.append([c + rd * R0 + Vector((0, y0, 0)), c + rd * R0 + Vector((0, y1, 0)),
                      c + rd * R1 + Vector((0, y1, 0)), c + rd * R1 + Vector((0, y0, 0))])
    return rings_mesh(mb, rings, material)


def aqueduct_arch():
    """Broken aqueduct: three piers, one full and one half arch, crumbled right end, glowing channel."""
    C.reset()
    sk = skin((0.68, 0.64, 0.58), 0.85)
    gl = glow((0.45, 0.9, 1.0), 2.5)
    b = MB()
    zs, zt, R = 4.6, 7.8, 2.1
    stone = []
    for px, h in ((-6.0, zt), (0.0, zt)):
        stone.append(box(b, (px, 0, 0.3), (2.4, 2.8, 0.6), sk, bev=0.08))
        stone.append(box(b, (px, 0, (0.6 + h) / 2), (1.8, 2.2, h - 0.6), sk, bev=0.06))
        stone.append(box(b, (px, 0, zs), (2.1, 2.5, 0.25), sk, bev=0.04))
    # pier C, broken: jagged top ring
    stone.append(box(b, (6.0, 0, 0.3), (2.4, 2.8, 0.6), sk, bev=0.08))
    w, d = 0.9, 1.1
    rect = lambda z, dz=None: [Vector((x, y, z + (dz[i] if dz else 0))) for i, (x, y) in enumerate(  # noqa: E731
        [(w, -d), (w, 0), (w, d), (0, d), (-w, d), (-w, 0), (-w, -d), (0, -d)])]
    rect_pts = [rect(0.6), rect(3.3), rect(3.3, [0.9, 0.4, 1.3, 0.6, 0.2, 0.7, 0.5, 1.1])]
    rect_pts = [[p + Vector((6.0, 0, 0)) for p in r] for r in rect_pts]
    stone.append(rings_mesh(b, rect_pts, sk))
    # arches and archivolts
    stone.append(arch_block(b, -3.0, R, zs, zt, -1.1, 1.1, sk))
    stone.append(arch_ring(b, -3.0, R, R + 0.42, zs, -1.18, 1.18, sk))
    stone.append(arch_block(b, 3.0, R, zs, zt, -1.1, 1.1, sk, a_to=1.25, segs=9))
    stone.append(arch_ring(b, 3.0, R, R + 0.42, zs, -1.18, 1.18, sk, a_to=1.4, segs=8))
    for y in (-1.2, 1.2):
        box(b, (-3.0, y, zs + R + 0.21), (0.3, 0.04, 0.42), gl)
    # deck, channel walls (broken stepped ends), glowing channel residue
    stone.append(box(b, (-2.8, 0, zt + 0.25), (8.8, 2.7, 0.5), sk, bev=0.05))
    stone.append(box(b, (2.15, -0.35, zt + 0.22), (1.1, 1.9, 0.44), sk, rot=(0, 0.08, 0), bev=0.05))
    for y, x1, x2 in ((-1.12, 0.9, 1.5), (1.12, 2.0, 2.6)):
        stone.append(box(b, ((-7.2 + x1) / 2, y, zt + 1.1), (x1 + 7.2, 0.4, 1.2), sk, bev=0.04))
        stone.append(box(b, ((x1 + x2) / 2, y, zt + 0.8), (x2 - x1, 0.4, 0.6), sk, bev=0.04))
        stone.append(box(b, ((-7.3 + x1 - 0.2) / 2, y, zt + 1.78), (x1 + 7.1, 0.55, 0.16), sk, bev=0.03))
    box(b, (-2.9, 0, zt + 0.55), (8.4, 1.6, 0.04), gl)
    # rubble at the crumbled end
    rnd = random.Random(9)
    for k in range(8):
        c = (rnd.uniform(4.4, 8.6), rnd.uniform(-2.4, 2.4), rnd.uniform(0.15, 0.3))
        stone.append(box(b, c, (rnd.uniform(0.6, 1.2), rnd.uniform(0.5, 0.9), rnd.uniform(0.4, 0.7)), sk,
                         rot=(rnd.uniform(-0.3, 0.3), rnd.uniform(-0.3, 0.3), rnd.uniform(0, 3)), bev=0.06))
    for rg in stone:
        b.jitter(rg, 0.05, 0.9, 7)
    b.build("Aqueduct")
    finish("props", "aqueduct_arch", 2500)


def floating_rock():
    """Floating island ~12 m across: grassy top (Skin), jagged inverted-cone underside, crystals.
    Origin = centre of the top surface."""
    C.reset()
    sk = skin((0.55, 0.76, 0.42), 0.9)
    rk = mat("Rock", (0.42, 0.37, 0.35), 0.95)
    gl = glow((0.6, 0.9, 1.0), 3.5)
    b = MB()
    N = 32
    rnd = random.Random(12)
    Rf = lambda a: 6.0 * (1 + 0.12 * noise.noise(Vector((math.cos(a) * 1.4, math.sin(a) * 1.4, 0.5))))  # noqa: E731

    def ring(f, z, jit=0.0, rot=0.0, zj=0.0):
        pts = []
        for j in range(N):
            a = (j + rot) / N * TAU
            r = Rf(a) * f * (1 + jit * rnd.uniform(-1, 1))
            pts.append(Vector((math.cos(a) * r, math.sin(a) * r, z + zj * rnd.uniform(-1, 1))))
        return pts

    def top(f, z):
        return [p + Vector((0, 0, 0.1 * noise.noise(p * 0.5))) for p in ring(f, z)]

    rings = [[Vector((0, 0, -7.4))], ring(0.16, -6.1, 0.3, 0.5, 0.3), ring(0.34, -4.8, 0.22, 0.0, 0.3),
             ring(0.54, -3.4, 0.16, 0.5, 0.25), ring(0.74, -2.1, 0.12, 0.0, 0.2), ring(0.92, -1.05, 0.06, 0.5, 0.12),
             ring(0.98, -0.5), ring(1.0, -0.12), top(0.82, -0.08), top(0.55, 0.0), top(0.25, 0.02), [Vector((0, 0, 0))]]
    rings_mesh(b, rings, rk, band_mats=[rk] * 7 + [sk] * 4)
    for k in range(5):
        a = rnd.uniform(0, TAU)
        p = Vector((math.cos(a) * rnd.uniform(1.5, 3.5), math.sin(a) * rnd.uniform(1.5, 3.5), -2.4 - rnd.uniform(0, 1.2)))
        cyl(b, p, p + Vector((rnd.uniform(-0.3, 0.3), rnd.uniform(-0.3, 0.3), -rnd.uniform(1.2, 2.2))), 0.55, 0.0, rk, n=5)
    for c, r in (((-2.6, -1.9, 0.12), 0.65), ((-0.6, 3.1, 0.08), 0.5), ((3.4, -2.6, 0.06), 0.4)):
        rg = ico(b, c, r, rk, sub=2, scale=(1.2, 1.0, 0.65), rot=(0, 0, rnd.uniform(0, 3)))
        b.jitter(rg, 0.12, 1.5, 5)
    for k in range(6):
        a = 0.6 + k * 0.33 + rnd.uniform(-0.1, 0.1)
        dist = 2.2 + rnd.uniform(-0.6, 0.9)
        base = Vector((math.cos(a) * dist, math.sin(a) * dist, -0.3))
        dirn = Vector((math.cos(a) * 0.35, math.sin(a) * 0.35, 1.0)).normalized()
        h = rnd.uniform(1.0, 2.4)
        tube(b, [base, base + dirn * h * 0.75, base + dirn * h], [0.32 * h / 2, 0.32 * h / 2, 0.0], gl, n=6)
    for k in range(2):
        a = 3.6 + k * 1.1
        base = Vector((math.cos(a) * 2.2, math.sin(a) * 2.2, -2.8))
        tube(b, [base, base + Vector((0, 0, -1.0)), base + Vector((0.1, 0, -1.5))], [0.3, 0.3, 0.0], gl, n=6)
    b.build("Island")
    finish("props", "floating_rock", 2500)


def rib_fossil():
    """Giant ribcage arc: spine on the ground with seven ribs arching up and over (bleached bone)."""
    C.reset()
    sk = skin((0.9, 0.87, 0.8), 0.85)
    rk = mat("Rock", (0.5, 0.45, 0.4), 0.95)
    b = MB()
    spine_y = lambda x: 2.6 + 0.35 * math.sin(x * 0.28 + 0.6)  # noqa: E731
    xs = [-8.6 + i * 1.72 for i in range(11)]
    bone = []
    for i, x in enumerate(xs):
        t = abs(i - 4.0) / 6.0
        r = 0.72 - 0.25 * t
        y = spine_y(x)
        bone.append(cyl(b, (x - 0.58, y, 0.38), (x + 0.58, y, 0.38), r * 0.85, r, sk, n=8))
        bone.append(beam(b, (x, y + 0.3, 0.45), (x + 0.3, y + 0.3 + 1.4 * (1 - t * 0.45), 0.75), 0.24, 0.5, sk, bev=0.05))
    ends = {2: 1.04, 3: 1.18, 4: 1.12, 5: 0.86, 6: 1.15, 7: 1.08, 8: 0.68}  # end angle as a fraction of pi
    for i, frac in ends.items():
        x = xs[i]
        s = 1.0 - 0.36 * (abs(i - 4.6) / 3.6) ** 1.3
        y0 = spine_y(x)
        yc, zc, Rr = y0 - 3.6 * s, 3.9 * s, 4.85 * s
        f0, f1 = math.radians(-35), math.pi * frac
        pts, rad = [], []
        for k in range(14):
            u = k / 13
            f = f0 + (f1 - f0) * u
            pts.append(Vector((x + 0.6 * (f - f0) / math.pi, yc + Rr * math.cos(f), zc + Rr * math.sin(f))))
            rad.append((0.52 - 0.3 * u) * s)
        bone.append(tube(b, pts, rad, sk, n=6, up=(1, 0, 0), sx=0.5, sy=1.0))
    for rg in bone:
        b.jitter(rg, 0.06, 1.2, 3)
    rnd = random.Random(6)
    for k in range(5):
        c = (rnd.uniform(-8, 8), spine_y(0) + rnd.uniform(-1.6, 1.6), 0.05)
        rg = ico(b, c, rnd.uniform(0.4, 0.8), rk, sub=2, scale=(1.3, 1.0, 0.5), rot=(0, 0, rnd.uniform(0, 3)))
        b.jitter(rg, 0.12, 1.5, k)
    b.build("Fossil")
    finish("props", "rib_fossil", 3000)


# ================================================================== market kit
def market_mats():
    return dict(
        wood=mat("Wood", (0.56, 0.36, 0.2), 0.8),
        metal=mat("Metal", (0.56, 0.6, 0.66), 0.4, 0.6),
        glow=glow((0.5, 1.0, 0.8), 3.0),
    )


def crate(b, c, s, rz, wood, metal, label=None):
    box(b, c, s, wood, rot=(0, 0, rz), bev=0.03)
    Rz = Matrix.Rotation(rz, 4, "Z")
    for dz in (-s[2] * 0.3, s[2] * 0.3):
        box(b, Vector(c) + Vector((0, 0, dz)), (s[0] + 0.025, s[1] + 0.025, 0.05), metal, rot=(0, 0, rz))
    if label is not None:
        box(b, Vector(c) + Rz @ Vector((0, -s[1] / 2 - 0.012, 0)), (s[0] * 0.4, 0.02, s[2] * 0.18), label, rot=(0, 0, rz))


def stall():
    """3 x 2.5 m market stall: counter, four posts, striped sloped awning ("Cloth" + "Canvas"), crates, goods."""
    C.reset()
    M = market_mats()
    wood, metal, gl = M["wood"], M["metal"], M["glow"]
    panel = mat("Panel", (0.22, 0.42, 0.52), 0.6)
    cloth = mat("Cloth", (0.92, 0.36, 0.28), 0.85)
    canvas = mat("Canvas", (0.95, 0.92, 0.84), 0.85)
    jar = mat("Jar", (0.35, 0.62, 0.92), 0.2)
    spice = mat("Spice", (0.95, 0.62, 0.18), 0.9)
    b = MB()
    for x in (-1.42, 1.42):
        for y, h in ((-1.12, 2.24), (1.12, 2.62)):
            cyl(b, (x, y, 0), (x, y, h), 0.05, 0.05, metal, n=6)
            box(b, (x, y, 0.02), (0.18, 0.18, 0.04), metal)
        beam(b, (x, -1.12, 2.2), (x, 1.12, 2.58), 0.06, 0.06, metal)
    beam(b, (-1.42, -1.12, 2.2), (1.42, -1.12, 2.2), 0.06, 0.06, metal)
    beam(b, (-1.42, 1.12, 2.58), (1.42, 1.12, 2.58), 0.06, 0.06, metal)
    # counter and back cabinet
    box(b, (0, -0.85, 0.48), (2.84, 0.5, 0.96), panel, bev=0.03)
    box(b, (0, -0.87, 1.0), (3.0, 0.66, 0.08), wood, bev=0.02)
    box(b, (0, -1.105, 0.78), (2.6, 0.02, 0.05), gl)
    for x in (-0.95, 0.0, 0.95):
        box(b, (x, -1.105, 0.42), (0.6, 0.02, 0.5), wood)
    box(b, (0, 0.95, 0.45), (2.6, 0.45, 0.9), wood, bev=0.03)
    box(b, (0, 1.06, 1.38), (2.6, 0.24, 0.04), wood)
    for x in (-1.2, 1.2):
        box(b, (x, 1.06, 1.15), (0.04, 0.2, 0.46), wood)
    # striped awning, front higher edge lower; scalloped valance
    yb, zb, yf, zf = 1.27, 2.66, -1.46, 2.22
    th = math.atan2(zb - zf, yb - yf)
    L = math.hypot(zb - zf, yb - yf)
    nst, W = 6, 3.36
    for k in range(nst):
        x0 = -W / 2 + k * W / nst
        m = cloth if k % 2 == 0 else canvas
        box(b, (x0 + W / nst / 2, (yb + yf) / 2, (zb + zf) / 2 + 0.03), (W / nst, L, 0.035), m, rot=(th, 0, 0))
        x1 = x0 + W / nst
        poly(b, [(x0, yf - 0.01, zf + 0.03), (x1, yf - 0.01, zf + 0.03), (x1, yf - 0.01, zf - 0.18),
                 ((x0 + x1) / 2, yf - 0.01, zf - 0.3), (x0, yf - 0.01, zf - 0.18)], m, facing=(0, -1, 0))
    # crates
    crate(b, (1.15, -1.62, 0.25), (0.5, 0.5, 0.5), 0.2, wood, metal, gl)
    crate(b, (-1.05, 0.3, 0.23), (0.46, 0.46, 0.46), -0.15, wood, metal)
    crate(b, (-1.02, 0.3, 0.625), (0.34, 0.34, 0.32), 0.3, wood, metal)
    # goods: bowl of glowing fruit, jars, spice sack, crystals on the shelf, hanging lamp
    top = 1.04
    lathe(b, [(0.0, 0.0), (0.12, 0.0), (0.22, 0.08), (0.2, 0.09), (0.1, 0.03), (0.0, 0.03)], wood, n=8,
          M=xform((-0.85, -0.85, top)))
    for k, (dx, dy, dz, r) in enumerate(((0, 0, 0.1, 0.075), (0.09, 0.05, 0.08, 0.06), (-0.09, 0.04, 0.08, 0.06),
                                         (0.02, -0.09, 0.08, 0.06), (0.0, 0.02, 0.18, 0.055))):
        sphere(b, (-0.85 + dx, -0.85 + dy, top + dz), r, gl, seg=7, rings=5)
    for k in range(3):
        x = 0.05 + k * 0.2
        h = 0.18 + 0.04 * (k % 2)
        cyl(b, (x, -0.8, top), (x, -0.8, top + h), 0.07, 0.07, jar, n=8)
        cyl(b, (x, -0.8, top + h), (x, -0.8, top + h + 0.03), 0.075, 0.075, metal, n=8)
    lathe(b, [(0.0, 0.0), (0.16, 0.0), (0.19, 0.12), (0.15, 0.24), (0.17, 0.27), (0.0, 0.28)], canvas, n=8,
          M=xform((0.95, -0.82, top)))
    sphere(b, (0.95, -0.82, top + 0.28), (0.13, 0.13, 0.05), spice, seg=8, rings=4)
    for k in range(3):
        x = -0.6 + k * 0.6
        tube(b, [(x, 1.04, 1.4), (x + 0.03, 1.04, 1.6), (x + 0.04, 1.04, 1.7)], [0.06, 0.06, 0.0], gl, n=5)
    cyl(b, (0, -0.9, 2.26), (0, -0.9, 2.08), 0.008, 0.008, metal, n=3)
    sphere(b, (0, -0.9, 2.02), 0.07, gl, seg=8, rings=5)
    b.build("Stall")
    finish("market", "stall", 2500)


def crate_stack():
    C.reset()
    M = market_mats()
    b = MB()
    crate(b, (-0.42, 0.0, 0.4), (0.8, 0.8, 0.8), 0.0, M["wood"], M["metal"], M["glow"])
    crate(b, (0.43, 0.05, 0.4), (0.8, 0.8, 0.8), 0.12, M["wood"], M["metal"])
    crate(b, (0.0, 0.05, 1.155), (0.7, 0.7, 0.7), -0.25, M["wood"], M["metal"], M["glow"])
    crate(b, (1.05, -0.55, 0.25), (0.5, 0.5, 0.5), 0.5, M["wood"], M["metal"])
    b.build("Crates")
    finish("market", "crate_stack", 600)


def fruit_basket():
    C.reset()
    wick = mat("Wicker", (0.74, 0.56, 0.3), 0.9)
    leaf = mat("Leaf", (0.3, 0.68, 0.38), 0.7)
    gl = glow((1.0, 0.7, 0.3), 3.0)
    b = MB()
    prof = [(0.0, 0.0), (0.2, 0.0), (0.33, 0.08), (0.39, 0.3), (0.41, 0.34), (0.36, 0.34), (0.31, 0.12), (0.0, 0.06)]
    lathe(b, prof, wick, n=12, k=lambda j, i: 1.0 + 0.03 * ((i + j) % 2) if 2 <= i <= 3 else 1.0)
    hp = [Vector((-0.38 * math.cos(t), 0, 0.33 + 0.4 * math.sin(t))) for t in (i / 8 * math.pi for i in range(9))]
    tube(b, hp, 0.025, wick, n=4)
    rnd = random.Random(2)
    for c, r in (((0, 0, 0.3), 0.13), ((0.15, 0.08, 0.27), 0.11), ((-0.14, 0.1, 0.27), 0.11)):
        sphere(b, c, r, gl, seg=8, rings=5)
    for c in ((0.12, -0.14, 0.3), (-0.12, -0.12, 0.31)):
        sphere(b, c, (0.07, 0.07, 0.12), gl, seg=6, rings=4, rot=(rnd.uniform(-0.6, 0.6), rnd.uniform(-0.6, 0.6), 0))
    for c in ((0.05, 0.16, 0.38), (-0.04, -0.02, 0.43)):
        ico(b, c, 0.085, gl, sub=1)
    for a in (0.6, 2.8):
        d = Vector((math.cos(a), math.sin(a), 0))
        tube(b, [d * 0.05 + Vector((0, 0, 0.42)), d * 0.18 + Vector((0, 0, 0.5)), d * 0.3 + Vector((0, 0, 0.47))],
             [0.01, 0.06, 0.0], leaf, n=4, up=(0, 0, 1), sx=0.15, sy=1.0)
    b.build("Basket")
    finish("market", "fruit_basket", 800)


def lantern_string():
    C.reset()
    M = market_mats()
    metal, gl = M["metal"], M["glow"]
    dark = mat("Dark", (0.12, 0.12, 0.14), 0.5)
    gl = glow((1.0, 0.72, 0.32), 3.0)
    b = MB()
    for s in (-1, 1):
        x = s * 3.0
        lathe(b, [(0.0, 0.0), (0.22, 0.0), (0.18, 0.08), (0.0, 0.1)], dark, n=6, M=xform((x, 0, 0)))
        cyl(b, (x, 0, 0.05), (x, 0, 3.0), 0.06, 0.05, metal, n=6)
        sphere(b, (x, 0, 3.04), 0.08, metal, seg=6, rings=4)
    sag = 0.45
    wire = [Vector((-2.95 + 5.9 * i / 14, 0, 2.9 - sag * (1 - (2 * i / 14 - 1) ** 2))) for i in range(15)]
    tube(b, wire, 0.012, dark, n=4)
    for k in range(6):
        x = -2.5 + k * 1.0
        zw = 2.9 - sag * (1 - (x / 2.95) ** 2)
        zl = zw - 0.32
        cyl(b, (x, 0, zw), (x, 0, zl + 0.16), 0.008, 0.008, dark, n=3)
        lathe(b, [(0.0, -0.16), (0.09, -0.13), (0.14, -0.04), (0.14, 0.05), (0.09, 0.13), (0.0, 0.16)], gl, n=8,
              M=xform((x, 0, zl)))
        cyl(b, (x, 0, zl + 0.13), (x, 0, zl + 0.17), 0.075, 0.06, dark, n=8)
        cyl(b, (x, 0, zl - 0.17), (x, 0, zl - 0.13), 0.06, 0.075, dark, n=8)
    b.build("Lanterns")
    finish("market", "lantern_string", 1200)


def holo_sign():
    C.reset()
    M = market_mats()
    metal, gl = M["metal"], M["glow"]
    dark = mat("Dark", (0.12, 0.12, 0.14), 0.5)
    b = MB()
    lathe(b, [(0.0, 0.0), (0.32, 0.0), (0.3, 0.06), (0.1, 0.1), (0.0, 0.1)], dark, n=8)
    cyl(b, (0, 0, 0.08), (0, 0, 2.12), 0.05, 0.045, metal, n=6)
    zc, w, h, t = 2.5, 1.4, 0.8, 0.07
    box(b, (0, 0, zc - h / 2), (w - t, 0.1, t), metal)
    box(b, (0, 0, zc + h / 2), (w - t, 0.1, t), metal)
    for s in (-1, 1):
        box(b, (s * w / 2, 0, zc), (t, 0.1, h + t), metal)
        box(b, (s * w / 2, 0, zc + h / 2 + 0.06), (0.1, 0.12, 0.06), gl)
    box(b, (0, 0, zc), (w - t, 0.02, h - t), gl)
    for k, (x, ww) in enumerate(((-0.3, 0.5), (0.25, 0.4), (-0.15, 0.8))):
        z = zc + 0.18 - k * 0.18
        for y in (-0.016, 0.016):
            box(b, (x if y < 0 else -x, y, z), (ww, 0.012, 0.07), dark)
    b.build("Sign")
    finish("market", "holo_sign", 400)


def cargo_drone():
    """~1.5 m quad drone with a crate in its claws; rotors are Rotor_0..3 (origin at the hub)."""
    C.reset()
    M = market_mats()
    wood, metal, gl = M["wood"], M["metal"], M["glow"]
    hull = mat("Hull", (0.95, 0.62, 0.18), 0.5, 0.2)
    dark = mat("Dark", (0.12, 0.12, 0.14), 0.5)
    b = MB()
    zb = 1.0
    box(b, (0, 0, zb), (0.6, 0.72, 0.24), hull, bev=0.05)
    sphere(b, (0, 0.05, zb + 0.12), (0.22, 0.26, 0.12), metal, seg=8, rings=4)
    sphere(b, (0, -0.37, zb), 0.06, gl, seg=8, rings=5)
    box(b, (0, -0.365, zb + 0.07), (0.3, 0.02, 0.03), gl)
    hubs = []
    for k, (sx_, sy_) in enumerate(((1, -1), (-1, -1), (-1, 1), (1, 1))):
        tip = Vector((sx_ * 0.58, sy_ * 0.58, zb + 0.06))
        beam(b, (sx_ * 0.2, sy_ * 0.2, zb + 0.04), tip, 0.08, 0.06, metal)
        lathe(b, [(0.25, -0.06), (0.3, -0.06), (0.3, 0.06), (0.25, 0.06)], hull, n=12, loop=True, M=xform(tip))
        cyl(b, tip - Vector((0, 0, 0.08)), tip + Vector((0, 0, 0.02)), 0.05, 0.05, dark, n=6)
        lathe(b, [(0.245, -0.064), (0.295, -0.064)], gl, n=12, cap=False, M=xform(tip))  # glowing underside ring
        hubs.append(tip)
    for s in (-1, 1):
        beam(b, (s * 0.22, 0, zb - 0.1), (s * 0.31, 0, 0.6), 0.06, 0.12, dark)
        beam(b, (s * 0.31, 0, 0.6), (s * 0.27, 0, 0.32), 0.05, 0.1, dark)
    crate(b, (0, 0, 0.3), (0.5, 0.42, 0.42), 0.0, wood, metal, gl)
    for s in (-1, 1):
        for t in (-1, 1):
            beam(b, (s * 0.2, t * 0.22, zb - 0.12), (s * 0.24, t * 0.26, 0.0), 0.03, 0.03, dark)
    b.build("Body")
    for k, tip in enumerate(hubs):
        r = MB()
        box(r, tip + Vector((0, 0, 0.03)), (0.48, 0.06, 0.012), dark, rot=(0, 0, k * 0.6))
        cyl(r, tip + Vector((0, 0, 0.02)), tip + Vector((0, 0, 0.05)), 0.04, 0.03, metal, n=6)
        r.build(f"Rotor_{k}", origin=tip)
    finish("market", "cargo_drone", 1200)


def shuttle():
    """~8 m hover shuttle, nose toward -Y: hull, canopy, side hover pods, fin and rear engines."""
    C.reset()
    hull = mat("Hull", (0.88, 0.9, 0.93), 0.4, 0.2)
    trim = mat("Trim", (0.95, 0.5, 0.15), 0.5)
    glass = mat("Glass", (0.14, 0.32, 0.52), 0.08, 0.3)
    dark = mat("Dark", (0.14, 0.14, 0.17), 0.5)
    gl = glow((0.5, 0.9, 1.0), 3.5)
    b = MB()
    T, U = Vector((0, 1, 0)), Vector((1, 0, 0))
    V = T.cross(U)
    secs = [(-4.0, 0.14, 0.1, 1.25), (-3.5, 0.62, 0.42, 1.32), (-2.6, 1.0, 0.72, 1.45), (-1.2, 1.2, 0.9, 1.52),
            (1.2, 1.2, 0.9, 1.52), (2.7, 1.05, 0.8, 1.55), (3.7, 0.82, 0.62, 1.55)]
    rings = [section((0, y, zc), U, V, w, h, n=10, p=2.6) for y, w, h, zc in secs]
    rings_mesh(b, rings, hull, band_mats=[trim, trim, hull, hull, hull, hull])
    sphere(b, (0, -1.85, 2.1), (0.72, 1.35, 0.5), glass, seg=10, rings=6)
    for s in (-1, 1):
        box(b, (s * 1.17, 0.0, 1.72), (0.05, 2.2, 0.26), glass)
        box(b, (s * 1.17, 0.0, 1.3), (0.04, 2.4, 0.1), trim)
        # stub wing and hover pod
        box(b, (s * 1.55, 0.6, 1.25), (1.1, 1.6, 0.18), hull, bev=0.05)
        px = s * 2.05
        pod = [section((px, y, 1.15), U, V, w, h, n=8, p=2.2) for y, w, h in
               ((-1.8, 0.2, 0.16), (-1.4, 0.42, 0.36), (1.6, 0.45, 0.38), (2.4, 0.32, 0.28))]
        rings_mesh(b, pod, hull, band_mats=[trim, hull, hull])
        lathe(b, [(0.0, 0.0), (0.18, 0.0), (0.18, 0.04), (0.0, 0.04)], gl, n=8, M=xform((px, 2.42, 1.15), (-math.pi / 2, 0, 0)))
        for y in (-0.7, 1.0):
            lathe(b, [(0.0, 0.0), (0.26, 0.0), (0.3, 0.06), (0.0, 0.08)], gl, n=8, M=xform((px, y, 0.72)))
    # fin and engines
    prism(b, [(2.0, 0.0), (3.7, 0.0), (3.9, 1.3), (3.3, 1.35)], -0.07, 0.07, trim,
          M=xform((0, 0, 2.05)) @ Matrix(((0, 0, 1, 0), (1, 0, 0, 0), (0, 1, 0, 0), (0, 0, 0, 1))))
    for s in (-1, 1):
        cyl(b, (s * 0.42, 3.6, 1.45), (s * 0.42, 4.05, 1.45), 0.3, 0.36, dark, n=10)
        lathe(b, [(0.0, 0.0), (0.27, 0.0), (0.27, 0.02), (0.0, 0.02)], gl, n=10, M=xform((s * 0.42, 4.05, 1.45), (-math.pi / 2, 0, 0)))
    # lower the whole shuttle so the hover pads touch z = 0
    zmin = min(p.z for p in b.v)
    for i in range(len(b.v)):
        b.v[i] = b.v[i] - Vector((0, 0, zmin))
    b.build("Shuttle")
    finish("market", "shuttle", 2500)


# ================================================================== citizens
def limb(mb, pts, radii, material, n=6):
    tube(mb, pts, radii, material, n=n)
    for p, r in zip(pts[1:-1], radii[1:-1]):
        sphere(mb, p, r * 1.02, material, seg=n, rings=4)


def citizen_parts(name, hip_z, hip_x, sh, legs, arms, body_fn, budget=1200, tail=None):
    """Builds Body (origin hip centre), Leg_L/Leg_R (hip joints), Arm_L/Arm_R (shoulders); left = +X.
    tail = (builder, root): an optional Tail part with its origin at the tail root (it swings)."""
    b = MB()
    body_fn(b)
    b.build("Body", origin=(0, 0, hip_z))
    if tail:
        tb = MB()
        tail[0](tb)
        tb.build("Tail", origin=tail[1])
    for side, nm in ((1, "L"), (-1, "R")):
        lb = MB()
        legs(lb, side)
        lb.build(f"Leg_{nm}", origin=(side * hip_x, 0, hip_z))
        ab = MB()
        arms(ab, side)
        ab.build(f"Arm_{nm}", origin=(side * sh[0], sh[1], sh[2]))
    finish("citizens", f"citizen_{name}", budget)


def colonist():
    C.reset()
    sk = skin((0.95, 0.55, 0.2), 0.5)
    su = mat("Suit", (0.22, 0.24, 0.28), 0.6)
    gl = glow((0.45, 0.95, 1.0), 3.0)
    hz, hx, sh = 0.86, 0.1, (0.22, 0.0, 1.33)

    def body(b):
        box(b, (0, 0, 0.88), (0.32, 0.22, 0.14), su, bev=0.03)
        box(b, (0, 0, 1.15), (0.38, 0.25, 0.46), sk, bev=0.06)
        box(b, (0, -0.13, 1.22), (0.17, 0.04, 0.11), su, bev=0.01)
        box(b, (0.03, -0.152, 1.23), (0.05, 0.01, 0.03), gl)
        box(b, (0, -0.13, 1.03), (0.3, 0.03, 0.04), su)
        box(b, (0, 0.2, 1.18), (0.3, 0.16, 0.38), su, bev=0.04)
        for s in (-1, 1):
            cyl(b, (s * 0.08, 0.3, 1.0), (s * 0.08, 0.3, 1.34), 0.05, 0.05, sk, n=6)
        lathe(b, [(0.0, 1.36), (0.13, 1.36), (0.13, 1.42), (0.0, 1.42)], su, n=8)
        sphere(b, (0, -0.005, 1.575), 0.165, sk, seg=12, rings=8)
        sphere(b, (0, -0.12, 1.585), (0.13, 0.065, 0.09), gl, seg=10, rings=5)
        cyl(b, (0.12, 0.05, 1.66), (0.14, 0.06, 1.8), 0.008, 0.006, su, n=3)

    def legs(b, s):
        x = s * hx
        limb(b, [(x, 0, hz), (x, -0.02, 0.48), (x, 0.0, 0.13)], [0.075, 0.066, 0.056], sk)
        box(b, (x, -0.02, 0.48), (0.12, 0.05, 0.1), su)
        box(b, (x, -0.04, 0.065), (0.13, 0.27, 0.13), su, bev=0.03)

    def arms(b, s):
        p0 = Vector((s * sh[0], sh[1], sh[2]))
        sphere(b, p0, 0.075, sk, seg=6, rings=4)
        limb(b, [p0, (s * 0.25, 0.0, 1.07), (s * 0.26, -0.03, 0.83)], [0.055, 0.05, 0.045], sk)
        sphere(b, (s * 0.26, -0.03, 0.78), (0.05, 0.05, 0.06), su, seg=6, rings=4)

    citizen_parts("colonist", hz, hx, sh, legs, arms, body)


def trader():
    C.reset()
    sk = skin((0.58, 0.36, 0.78), 0.8)
    le = mat("Leather", (0.36, 0.24, 0.15), 0.7)
    gl = glow((1.0, 0.75, 0.3), 3.0)
    hz, hx, sh = 0.82, 0.09, (0.19, 0.0, 1.3)

    def body(b):
        lathe(b, [(0.0, 0.3), (0.3, 0.3), (0.24, 0.6), (0.19, 0.86), (0.2, 1.12), (0.19, 1.3), (0.13, 1.38), (0.0, 1.4)],
              sk, n=10, M=xform(scale=(1.0, 0.82, 1.0)))
        lathe(b, [(0.19, 0.84), (0.215, 0.84), (0.215, 0.9), (0.19, 0.9)], le, n=10, loop=True, M=xform(scale=(1.0, 0.82, 1.0)))
        box(b, (0.1, -0.17, 0.82), (0.07, 0.04, 0.09), le)
        sphere(b, (0, 0.01, 1.53), (0.16, 0.165, 0.18), sk, seg=10, rings=7)
        cyl(b, (0, 0.13, 1.58), (0, 0.27, 1.45), 0.08, 0.0, sk, n=6)
        sphere(b, (0, -0.105, 1.52), (0.105, 0.06, 0.12), le, seg=8, rings=5)
        for s in (-1, 1):
            sphere(b, (s * 0.045, -0.158, 1.54), 0.022, gl, seg=6, rings=4)
        # big backpack with a bedroll, pouches and a little lantern
        box(b, (0, 0.3, 1.12), (0.44, 0.3, 0.62), le, bev=0.05)
        cyl(b, (-0.27, 0.32, 1.5), (0.27, 0.32, 1.5), 0.11, 0.11, sk, n=8)
        for s in (-1, 1):
            box(b, (s * 0.25, 0.3, 0.98), (0.08, 0.2, 0.22), sk, bev=0.02)
            box(b, (s * 0.12, -0.17, 1.18), (0.05, 0.04, 0.34), le)
        cyl(b, (0.28, 0.42, 1.36), (0.28, 0.42, 1.2), 0.006, 0.006, le, n=3)
        sphere(b, (0.28, 0.42, 1.16), (0.05, 0.05, 0.065), gl, seg=6, rings=4)

    def legs(b, s):
        x = s * hx
        limb(b, [(x, 0, hz), (x, -0.02, 0.45), (x, 0.0, 0.12)], [0.075, 0.065, 0.055], le)
        box(b, (x, -0.04, 0.06), (0.12, 0.25, 0.12), le, bev=0.03)

    def arms(b, s):
        p0 = Vector((s * sh[0], sh[1], sh[2]))
        tube(b, [p0, (s * 0.23, -0.02, 1.08), (s * 0.25, -0.05, 0.88)], [0.06, 0.065, 0.085], sk, n=6)
        sphere(b, p0, 0.065, sk, seg=6, rings=4)
        sphere(b, (s * 0.25, -0.05, 0.84), 0.045, le, seg=6, rings=4)

    citizen_parts("trader", hz, hx, sh, legs, arms, body)


def alien():
    C.reset()
    sk = skin((0.55, 0.86, 0.48), 0.5)
    ga = mat("Garb", (0.3, 0.3, 0.45), 0.7)
    gl = glow((0.6, 1.0, 0.95), 3.0)
    hz, hx, sh = 0.36, 0.07, (0.13, 0.0, 0.62)

    def body(b):
        sphere(b, (0, 0, 0.52), (0.14, 0.12, 0.2), ga, seg=10, rings=6)
        lathe(b, [(0.125, 0.43), (0.15, 0.43), (0.15, 0.47), (0.125, 0.47)], gl, n=10, loop=True, M=xform(scale=(1.0, 0.86, 1.0)))
        cyl(b, (0, 0, 0.66), (0, 0, 0.74), 0.045, 0.045, sk, n=6)
        sphere(b, (0, 0, 0.84), (0.23, 0.21, 0.19), sk, seg=12, rings=8)
        for s in (-1, 1):
            sphere(b, (s * 0.095, -0.182, 0.84), (0.07, 0.03, 0.045), gl, seg=8, rings=4, rot=(0, s * 0.45, s * -0.35))
            ap = [(s * 0.08, 0.0, 1.0), (s * 0.12, 0.02, 1.06), (s * 0.17, 0.03, 1.07)]
            tube(b, ap, [0.014, 0.011, 0.008], sk, n=4)
            sphere(b, ap[-1], 0.03, gl, seg=6, rings=4)

    def legs(b, s):
        x = s * hx
        tube(b, [(x, 0, hz), (x, -0.01, 0.18), (x, 0.0, 0.04)], [0.04, 0.035, 0.03], sk, n=6)
        sphere(b, (x, -0.04, 0.03), (0.05, 0.08, 0.03), sk, seg=6, rings=4)

    def arms(b, s):
        p0 = Vector((s * sh[0], sh[1], sh[2]))
        tube(b, [p0, (s * 0.16, -0.01, 0.5), (s * 0.17, -0.03, 0.38)], [0.03, 0.026, 0.024], sk, n=5)
        sphere(b, p0, 0.04, ga, seg=6, rings=4)
        sphere(b, (s * 0.17, -0.03, 0.36), 0.035, sk, seg=6, rings=4)

    citizen_parts("alien", hz, hx, sh, legs, arms, body)


def porter():
    C.reset()
    sk = skin((0.96, 0.76, 0.2), 0.45)
    me = mat("Metal", (0.36, 0.38, 0.42), 0.4, 0.6)
    gl = glow((0.4, 0.9, 1.0), 3.0)
    hz, hx, sh = 0.55, 0.13, (0.31, 0.0, 1.0)

    def body(b):
        box(b, (0, 0, 0.6), (0.32, 0.24, 0.14), me, bev=0.03)
        box(b, (0, 0, 0.86), (0.52, 0.38, 0.44), sk, bev=0.05)
        box(b, (0, -0.196, 0.9), (0.3, 0.02, 0.05), gl)
        box(b, (0, -0.196, 0.78), (0.34, 0.02, 0.12), me)
        cyl(b, (0, 0, 1.08), (0, 0, 1.14), 0.06, 0.06, me, n=6)
        box(b, (0, -0.01, 1.22), (0.28, 0.24, 0.17), me, bev=0.03)
        box(b, (0, -0.135, 1.22), (0.22, 0.02, 0.05), gl)
        cyl(b, (0.1, 0.0, 1.3), (0.1, 0.0, 1.38), 0.008, 0.008, me, n=3)
        sphere(b, (0.1, 0.0, 1.39), 0.02, gl, seg=6, rings=4)
        # cargo rack with a crate on the back
        for s in (-1, 1):
            box(b, (s * 0.2, 0.24, 0.95), (0.03, 0.06, 0.58), me)
        box(b, (0, 0.27, 0.66), (0.46, 0.18, 0.03), me)
        box(b, (0, 0.3, 0.95), (0.38, 0.22, 0.4), sk, bev=0.03)
        box(b, (0, 0.3, 0.95), (0.4, 0.24, 0.05), me)

    def legs(b, s):
        x = s * hx
        box(b, (x, 0, 0.42), (0.1, 0.12, 0.26), me, bev=0.02)
        box(b, (x, -0.01, 0.2), (0.14, 0.16, 0.24), sk, bev=0.03)
        box(b, (x, -0.04, 0.04), (0.16, 0.26, 0.08), me, bev=0.02)

    def arms(b, s):
        p0 = Vector((s * sh[0], sh[1], sh[2]))
        box(b, p0, (0.12, 0.14, 0.12), me, bev=0.02)
        beam(b, p0, (s * 0.33, 0.0, 0.78), 0.08, 0.08, me)
        beam(b, (s * 0.33, 0.0, 0.8), (s * 0.34, -0.03, 0.56), 0.12, 0.12, sk, bev=0.02)
        for dy in (-0.035, 0.035):
            beam(b, (s * 0.34, -0.03 + dy, 0.56), (s * 0.34, -0.03 + dy * 1.4, 0.48), 0.04, 0.03, me)

    citizen_parts("porter", hz, hx, sh, legs, arms, body)


# ------------------------------------------------------------------ animal-folk citizens (v3.2 §5.3)
# Original designs after real animals: masked raccoon-folk engineer, long-coated fox-folk
# merchant, rabbit-folk courier. "Skin" is the fur (tinted per person); eyes are dark; the Glow
# piece sits on the front (goggle lenses, a brooch, a headset light) so tests can tell the front.
def _fluff(b, pts, radii, mats, seg=8):
    """A bushy tail as overlapping spheres along pts; mats cycles per sphere (ring bands)."""
    for i, (p, r) in enumerate(zip(pts, radii)):
        sphere(b, p, r, mats[i % len(mats)], seg=seg, rings=6)


def raccoon():
    C.reset()
    fur = skin((0.55, 0.55, 0.58), 0.9)
    mask = mat("Mask", (0.08, 0.08, 0.09), 0.8)
    pale = mat("Pale", (0.86, 0.85, 0.82), 0.9)
    vest = mat("Vest", (0.3, 0.36, 0.22), 0.8)
    belt = mat("Leather", (0.32, 0.2, 0.12), 0.7)
    metal = mat("Metal", (0.5, 0.52, 0.56), 0.4, 0.6)
    gl = glow((0.45, 0.95, 1.0), 3.0)
    hz, hx, sh = 0.4, 0.075, (0.15, 0.0, 0.7)

    def body(b):
        sphere(b, (0, 0.0, 0.55), (0.17, 0.15, 0.2), fur, seg=12, rings=8)        # round belly
        sphere(b, (0, -0.06, 0.53), (0.12, 0.1, 0.15), pale, seg=10, rings=6)
        box(b, (0, 0.0, 0.62), (0.3, 0.27, 0.2), vest, bev=0.04)                    # work vest
        for s in (-1, 1):
            box(b, (s * 0.07, -0.13, 0.64), (0.07, 0.03, 0.07), vest)
        lathe(b, [(0.165, 0.43), (0.185, 0.43), (0.185, 0.48), (0.165, 0.48)], belt, n=12, loop=True)
        for s in (-1, 0.15, 1):
            box(b, (s * 0.14, -0.12, 0.44), (0.06, 0.05, 0.08), belt)               # tool pouches
        cyl(b, (0.17, -0.06, 0.44), (0.2, -0.08, 0.3), 0.012, 0.01, metal, n=4)      # wrench
        sphere(b, (0, 0.0, 0.86), (0.15, 0.14, 0.13), fur, seg=12, rings=8)          # head
        sphere(b, (0, -0.12, 0.83), (0.07, 0.07, 0.055), pale, seg=8, rings=5)       # muzzle
        sphere(b, (0, -0.185, 0.84), 0.022, mask, seg=6, rings=4)                    # nose
        box(b, (0, -0.11, 0.885), (0.25, 0.04, 0.05), mask, bev=0.01)                # the bandit mask
        for s in (-1, 1):
            sphere(b, (s * 0.055, -0.13, 0.89), 0.016, pale, seg=6, rings=4)         # eye shine
            cyl(b, (s * 0.085, 0.0, 0.95), (s * 0.11, 0.0, 1.04), 0.05, 0.0, fur, n=5)  # ears
            cyl(b, (s * 0.087, -0.01, 0.96), (s * 0.106, -0.012, 1.02), 0.028, 0.0, mask, n=4)
            sphere(b, (s * 0.055, -0.115, 0.955), (0.042, 0.02, 0.035), gl, seg=8, rings=4)  # goggles up front
        lathe(b, [(0.14, 0.94), (0.155, 0.94), (0.155, 0.965), (0.14, 0.965)], mask, n=12, loop=True,
              M=xform(scale=(1.0, 0.95, 1.0)))

    def tail(b):
        pts = [(0, 0.1, 0.42), (0, 0.22, 0.38), (0, 0.33, 0.4), (0, 0.42, 0.47), (0, 0.48, 0.56), (0, 0.5, 0.66), (0, 0.49, 0.75)]
        _fluff(b, pts, [0.055, 0.075, 0.085, 0.085, 0.08, 0.07, 0.05], [fur, mask])

    def legs(b, s):
        x = s * hx
        limb(b, [(x, 0, hz), (x, 0.0, 0.2), (x, -0.01, 0.06)], [0.06, 0.05, 0.04], fur)
        sphere(b, (x, -0.04, 0.035), (0.055, 0.08, 0.035), mask, seg=6, rings=4)

    def arms(b, s):
        p0 = Vector((s * sh[0], sh[1], sh[2]))
        sphere(b, p0, 0.05, fur, seg=6, rings=4)
        limb(b, [p0, (s * 0.18, -0.01, 0.56), (s * 0.19, -0.04, 0.42)], [0.04, 0.036, 0.032], fur)
        sphere(b, (s * 0.19, -0.04, 0.4), 0.035, mask, seg=6, rings=4)

    citizen_parts("raccoon", hz, hx, sh, legs, arms, body, budget=2200, tail=(tail, (0, 0.1, 0.42)))


def fox():
    C.reset()
    fur = skin((0.92, 0.48, 0.18), 0.85)
    white = mat("White", (0.95, 0.93, 0.9), 0.9)
    dark = mat("Nose", (0.07, 0.06, 0.06), 0.6)
    coat = mat("Coat", (0.16, 0.32, 0.38), 0.75)
    scarf = mat("Scarf", (0.95, 0.7, 0.22), 0.8)
    boot = mat("Boot", (0.18, 0.12, 0.09), 0.6)
    gl = glow((1.0, 0.8, 0.35), 3.0)
    hz, hx, sh = 0.78, 0.085, (0.19, 0.0, 1.18)

    def body(b):
        # long coat flaring to the knees, open at the front over a pale chest
        lathe(b, [(0.0, 0.42), (0.28, 0.42), (0.23, 0.7), (0.18, 0.92), (0.19, 1.12), (0.17, 1.22), (0.1, 1.27), (0.0, 1.28)],
              coat, n=12, M=xform(scale=(1.0, 0.8, 1.0)))
        box(b, (0, -0.13, 1.06), (0.12, 0.03, 0.26), white, bev=0.02)
        lathe(b, [(0.12, 1.22), (0.17, 1.22), (0.17, 1.3), (0.12, 1.3)], scarf, n=12, loop=True)      # scarf
        box(b, (0.08, -0.12, 1.12), (0.07, 0.025, 0.2), scarf, rot=(0, 0.2, 0))
        sphere(b, (0, -0.155, 1.25), 0.03, gl, seg=6, rings=4)                                       # brooch
        cyl(b, (0, 0, 1.28), (0, 0, 1.34), 0.05, 0.05, fur, n=6)
        sphere(b, (0, 0.0, 1.42), (0.12, 0.13, 0.12), fur, seg=12, rings=8)                          # head
        cyl(b, (0, -0.08, 1.4), (0, -0.25, 1.37), 0.075, 0.018, fur, n=8)                             # long snout
        sphere(b, (0, -0.12, 1.36), (0.06, 0.08, 0.035), white, seg=8, rings=4)                      # pale cheeks
        sphere(b, (0, -0.255, 1.37), 0.022, dark, seg=6, rings=4)
        for s in (-1, 1):
            sphere(b, (s * 0.055, -0.1, 1.46), 0.018, dark, seg=6, rings=4)                         # eyes
            tube(b, [(s * 0.065, 0.0, 1.5), (s * 0.095, 0.0, 1.62), (s * 0.115, 0.0, 1.72)], [0.055, 0.04, 0.0], fur, n=5, sy=0.45)
            cyl(b, (s * 0.106, -0.005, 1.66), (s * 0.115, -0.005, 1.72), 0.02, 0.0, dark, n=4)       # black ear tips

    def tail(b):
        pts = [(0, 0.12, 0.8), (0, 0.24, 0.72), (0, 0.37, 0.64), (0, 0.5, 0.6), (0, 0.62, 0.6), (0, 0.72, 0.64)]
        _fluff(b, pts, [0.06, 0.1, 0.13, 0.13, 0.11, 0.07], [fur])
        sphere(b, (0, 0.79, 0.67), 0.065, white, seg=8, rings=6)                                    # white tip

    def legs(b, s):
        x = s * hx
        limb(b, [(x, 0, hz), (x, -0.02, 0.42), (x, 0.0, 0.12)], [0.06, 0.05, 0.045], coat)
        box(b, (x, -0.04, 0.06), (0.1, 0.22, 0.12), boot, bev=0.03)

    def arms(b, s):
        p0 = Vector((s * sh[0], sh[1], sh[2]))
        tube(b, [p0, (s * 0.22, -0.01, 0.98), (s * 0.24, -0.04, 0.8)], [0.055, 0.055, 0.07], coat, n=6)
        sphere(b, p0, 0.06, coat, seg=6, rings=4)
        sphere(b, (s * 0.24, -0.04, 0.76), 0.04, fur, seg=6, rings=4)

    citizen_parts("fox", hz, hx, sh, legs, arms, body, budget=1800, tail=(tail, (0, 0.12, 0.8)))


def rabbit():
    C.reset()
    fur = skin((0.88, 0.8, 0.7), 0.9)
    white = mat("White", (0.97, 0.96, 0.94), 0.9)
    pink = mat("Pink", (0.95, 0.6, 0.65), 0.7)
    dark = mat("Eye", (0.08, 0.06, 0.07), 0.5)
    jacket = mat("Jacket", (0.26, 0.55, 0.9), 0.7)
    bag = mat("Bag", (0.95, 0.5, 0.15), 0.7)
    gl = glow((0.45, 0.95, 1.0), 3.0)
    hz, hx, sh = 0.52, 0.085, (0.17, 0.0, 0.92)

    def body(b):
        sphere(b, (0, 0.0, 0.7), (0.19, 0.17, 0.24), jacket, seg=12, rings=8)                      # courier jacket
        sphere(b, (0, -0.1, 0.68), (0.11, 0.08, 0.15), white, seg=8, rings=6)
        tube(b, [(-0.16, -0.12, 0.92), (0.0, 0.05, 0.8), (0.17, 0.15, 0.6)], 0.022, bag, n=4)       # bag strap
        box(b, (0.2, 0.08, 0.56), (0.08, 0.26, 0.2), bag, bev=0.03)                                 # side bag
        sphere(b, (0, -0.01, 1.07), (0.14, 0.14, 0.14), fur, seg=12, rings=8)                       # head
        sphere(b, (0, -0.11, 1.03), (0.08, 0.06, 0.06), white, seg=8, rings=5)                     # cheeks
        sphere(b, (0, -0.15, 1.05), 0.018, pink, seg=6, rings=4)                                    # nose
        for s in (-1, 1):
            sphere(b, (s * 0.06, -0.11, 1.1), 0.02, dark, seg=6, rings=4)
            ear = [(s * 0.045, 0.02, 1.18), (s * 0.06, 0.03, 1.32), (s * 0.075, 0.05, 1.45), (s * 0.085, 0.07, 1.52)]
            tube(b, ear, [0.035, 0.045, 0.04, 0.0], fur, n=6, sy=0.4)
            tube(b, [(s * 0.046, 0.005, 1.22), (s * 0.06, 0.015, 1.34), (s * 0.072, 0.033, 1.44)], [0.018, 0.028, 0.0], pink, n=4, sy=0.25)
        lathe(b, [(0.135, 1.1), (0.15, 1.1), (0.15, 1.13), (0.135, 1.13)], jacket, n=12, loop=True)   # headset band
        cyl(b, (0.14, -0.02, 1.07), (0.09, -0.13, 1.02), 0.008, 0.008, jacket, n=3)
        sphere(b, (0.085, -0.14, 1.015), 0.02, gl, seg=6, rings=4)                                  # headset light

    def tail(b):
        _fluff(b, [(0, 0.16, 0.62), (0, 0.21, 0.64)], [0.065, 0.05], [white])

    def legs(b, s):
        x = s * hx
        limb(b, [(x, 0, hz), (x, 0.02, 0.28), (x, 0.0, 0.07)], [0.07, 0.055, 0.04], fur)
        sphere(b, (x, -0.07, 0.035), (0.055, 0.13, 0.035), fur, seg=6, rings=4)                    # long hind feet

    def arms(b, s):
        p0 = Vector((s * sh[0], sh[1], sh[2]))
        sphere(b, p0, 0.05, jacket, seg=6, rings=4)
        tube(b, [p0, (s * 0.2, -0.01, 0.76), (s * 0.21, -0.04, 0.62)], [0.045, 0.045, 0.05], jacket, n=6)
        sphere(b, (s * 0.21, -0.04, 0.6), 0.035, fur, seg=6, rings=4)

    citizen_parts("rabbit", hz, hx, sh, legs, arms, body, budget=1500, tail=(tail, (0, 0.14, 0.62)))


# ================================================================== mural textures
MW, MH = 1024, 512  # drawing canvas (px); the PNG is rendered at OUT_PCT % of it
OUT_PCT = 50
PX = 0.01  # scene units per pixel
STYLE = {  # core colour, halo colour (linear)
    "cyan": ((0.45, 1.0, 1.0), (0.08, 0.7, 1.0)),
    "amber": ((1.0, 0.85, 0.45), (1.0, 0.5, 0.1)),
    "dim": ((0.11, 0.115, 0.13), None),
}


class Mural:
    """2D line-art scene in pixel coordinates (origin bottom-left) rendered as glowing incised lines."""

    def __init__(self):
        self.strokes = {}  # (style, width) -> [(points, closed)]
        self.dots = {}     # style -> [(x, y, r)]

    def line(self, pts, w=4.0, st="cyan", closed=False):
        self.strokes.setdefault((st, w), []).append(([tuple(p) for p in pts], closed))
        if not closed:
            for p in (pts[0], pts[-1]):
                self.dot(p[0], p[1], w / 2, st, cap=True)

    def ellipse(self, cx, cy, rx, ry, w=4.0, st="cyan", a0=0.0, a1=TAU, n=None, rot=0.0):
        n = n or max(12, int(abs(a1 - a0) * max(rx, ry) / 6))
        full = abs(a1 - a0 - TAU) < 1e-6
        cr, sr = math.cos(rot), math.sin(rot)
        pts = []
        for i in range(n if full else n + 1):
            a = a0 + (a1 - a0) * i / n
            x, y = rx * math.cos(a), ry * math.sin(a)
            pts.append((cx + x * cr - y * sr, cy + x * sr + y * cr))
        self.line(pts, w, st, closed=full)

    def circle(self, cx, cy, r, w=4.0, st="cyan", **kw):
        self.ellipse(cx, cy, r, r, w, st, **kw)

    def dot(self, x, y, r, st="amber", cap=False):
        self.dots.setdefault((st, cap), []).append((x, y, r))

    def polygon(self, cx, cy, r, k, w=4.0, st="cyan", rot=math.pi / 2):
        self.line([(cx + r * math.cos(rot + i * TAU / k), cy + r * math.sin(rot + i * TAU / k)) for i in range(k)],
                  w, st, closed=True)

    def sparkle(self, x, y, r, st="amber", w=2.0):
        self.line([(x - r, y), (x + r, y)], w, st)
        self.line([(x, y - r), (x, y + r)], w, st)
        self.dot(x, y, w * 1.2, st)

    def frame(self):
        self.line([(12, 12), (MW - 12, 12), (MW - 12, MH - 12), (12, MH - 12)], 5, "dim", closed=True)
        self.line([(24, 24), (MW - 24, 24), (MW - 24, MH - 24), (24, MH - 24)], 2.5, "cyan", closed=True)
        for x in range(56, MW - 40, 32):
            self.line([(x, 30), (x, 38)], 2, "dim")
            self.line([(x, MH - 30), (x, MH - 38)], 2, "dim")
        for x, y in ((24, 24), (MW - 24, 24), (MW - 24, MH - 24), (24, MH - 24)):
            self.polygon(x, y, 9, 4, 2.5, "amber", rot=0.0)

    def stars(self, n, seed, avoid=None):
        rnd = random.Random(seed)
        for _ in range(n):
            x, y = rnd.uniform(40, MW - 40), rnd.uniform(40, MH - 40)
            if avoid and avoid(x, y):
                continue
            self.dot(x, y, rnd.uniform(1.2, 2.6), "cyan" if rnd.random() < 0.5 else "dimstar")


def _emit_mat(name, col, alpha=None, strength=1.0):
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    nt = m.node_tree
    nt.nodes.clear()
    out = nt.nodes.new("ShaderNodeOutputMaterial")
    em = nt.nodes.new("ShaderNodeEmission")
    em.inputs["Color"].default_value = (*col, 1.0)
    em.inputs["Strength"].default_value = strength
    if alpha is None:
        nt.links.new(em.outputs[0], out.inputs["Surface"])
    else:
        tr = nt.nodes.new("ShaderNodeBsdfTransparent")
        mix = nt.nodes.new("ShaderNodeMixShader")
        mix.inputs[0].default_value = alpha
        nt.links.new(tr.outputs[0], mix.inputs[1])
        nt.links.new(em.outputs[0], mix.inputs[2])
        nt.links.new(mix.outputs[0], out.inputs["Surface"])
    return m


def _stone_mat():
    m = bpy.data.materials.new("Stone")
    m.use_nodes = True
    nt = m.node_tree
    nt.nodes.clear()
    out = nt.nodes.new("ShaderNodeOutputMaterial")
    em = nt.nodes.new("ShaderNodeEmission")
    tc = nt.nodes.new("ShaderNodeTexCoord")
    nz = nt.nodes.new("ShaderNodeTexNoise")
    nz.inputs["Scale"].default_value = 1.6
    nz.inputs["Detail"].default_value = 9.0
    nz.inputs["Roughness"].default_value = 0.62
    ramp = nt.nodes.new("ShaderNodeValToRGB")
    ramp.color_ramp.elements[0].position = 0.3
    ramp.color_ramp.elements[0].color = (0.016, 0.018, 0.024, 1)
    ramp.color_ramp.elements[1].position = 0.72
    ramp.color_ramp.elements[1].color = (0.05, 0.05, 0.058, 1)
    vor = nt.nodes.new("ShaderNodeTexVoronoi")
    vor.feature = "DISTANCE_TO_EDGE"
    vor.inputs["Scale"].default_value = 0.55
    vr = nt.nodes.new("ShaderNodeValToRGB")
    vr.color_ramp.elements[0].position = 0.0
    vr.color_ramp.elements[0].color = (0.45, 0.45, 0.45, 1)
    vr.color_ramp.elements[1].position = 0.025
    vr.color_ramp.elements[1].color = (1, 1, 1, 1)
    mul = nt.nodes.new("ShaderNodeMix")
    mul.data_type = "RGBA"
    mul.blend_type = "MULTIPLY"
    sock = lambda socks, nm: next(x for x in socks if x.name == nm and x.type in ("RGBA", "VALUE") and x.enabled)  # noqa: E731
    sock(mul.inputs, "Factor").default_value = 1.0
    nt.links.new(tc.outputs["Object"], nz.inputs["Vector"])
    nt.links.new(tc.outputs["Object"], vor.inputs["Vector"])
    nt.links.new(nz.outputs["Fac"], ramp.inputs["Fac"])
    nt.links.new(vor.outputs["Distance"], vr.inputs["Fac"])
    col_in = [x for x in mul.inputs if x.type == "RGBA"]
    nt.links.new(ramp.outputs["Color"], col_in[0])
    nt.links.new(vr.outputs["Color"], col_in[1])
    nt.links.new(next(x for x in mul.outputs if x.type == "RGBA"), em.inputs["Color"])
    nt.links.new(em.outputs[0], out.inputs["Surface"])
    return m


def _curve(name, strokes, width, material, z):
    cu = bpy.data.curves.new(name, "CURVE")
    cu.dimensions = "3D"
    cu.bevel_depth = width * PX / 2
    cu.bevel_resolution = 2
    cu.use_fill_caps = True
    for pts, closed in strokes:
        sp = cu.splines.new("POLY")
        sp.points.add(len(pts) - 1)
        for p, (x, y) in zip(sp.points, pts):
            p.co = (x * PX, y * PX, 0.0, 1.0)
        sp.use_cyclic_u = closed
    ob = bpy.data.objects.new(name, cu)
    ob.location.z = z
    ob.scale.z = 0.01  # flatten the bevel tube into a ribbon so layers stack cleanly
    bpy.context.scene.collection.objects.link(ob)
    cu.materials.append(material)
    return ob


def _discs(name, dots, scale, material, z, extra=0.0):
    verts, faces = [], []
    for x, y, r in dots:
        rr = (r * scale + extra) * PX
        c = len(verts)
        verts.append((x * PX, y * PX, z))
        for i in range(12):
            a = i / 12 * TAU
            verts.append((x * PX + math.cos(a) * rr, y * PX + math.sin(a) * rr, z))
        for i in range(12):
            faces.append((c, c + 1 + i, c + 1 + (i + 1) % 12))
    me = bpy.data.meshes.new(name)
    me.from_pydata(verts, [], faces)
    me.materials.append(material)
    ob = bpy.data.objects.new(name, me)
    bpy.context.scene.collection.objects.link(ob)
    return ob


def render_mural(mu, name):
    C.reset()
    sc = bpy.context.scene
    pm = bpy.data.meshes.new("Stone")
    pm.from_pydata([(-0.2, -0.2, 0), (MW * PX + 0.2, -0.2, 0), (MW * PX + 0.2, MH * PX + 0.2, 0), (-0.2, MH * PX + 0.2, 0)],
                   [], [(0, 1, 2, 3)])
    pm.materials.append(_stone_mat())
    sc.collection.objects.link(bpy.data.objects.new("Stone", pm))
    groove = _emit_mat("Groove", (0.004, 0.004, 0.006))
    mats = {}
    for st, (core, halo) in STYLE.items():
        mats[st] = (_emit_mat(f"{st}_core", core, strength=1.0),
                    _emit_mat(f"{st}_h1", halo, alpha=0.17) if halo else None,
                    _emit_mat(f"{st}_h2", halo, alpha=0.055) if halo else None)
    mats["dimstar"] = (_emit_mat("dimstar", (0.2, 0.35, 0.42)), None, None)
    for (st, w0), strokes in mu.strokes.items():
        core, h1, h2 = mats[st]
        w = w0 * 0.8
        _curve(f"g_{st}_{w0}", strokes, w * 2.0 + 2, groove, 0.01)
        if h2:
            _curve(f"h2_{st}_{w0}", strokes, w * 4.2 + 5, h2, 0.02)
            _curve(f"h1_{st}_{w0}", strokes, w * 2.2 + 1.5, h1, 0.03)
        _curve(f"c_{st}_{w0}", strokes, w, core, 0.04)
    for (st, cap), dots in mu.dots.items():
        core, h1, h2 = mats[st]
        if not cap:
            _discs(f"dg_{st}", dots, 1.4, groove, 0.01, 1.0)
            if h2:
                _discs(f"dh2_{st}", dots, 2.4, h2, 0.02, 2.5)
                _discs(f"dh1_{st}", dots, 1.55, h1, 0.03, 0.8)
            _discs(f"dc_{st}", dots, 1.0, core, 0.045)
        else:  # round caps for open strokes (widths scaled like the strokes), opaque layers only
            _discs(f"cg_{st}", dots, 1.6, groove, 0.011, 1.0)
            _discs(f"cc_{st}", dots, 0.8, core, 0.045)
    bpy.ops.object.camera_add(location=(MW * PX / 2, MH * PX / 2, 5.0))
    cam = C.active()
    cam.data.type = "ORTHO"
    cam.data.ortho_scale = MW * PX
    sc.camera = cam
    sc.render.engine = "CYCLES"
    sc.cycles.device = "CPU"
    sc.cycles.samples = 24
    sc.cycles.use_denoising = False
    sc.cycles.transparent_max_bounces = 128
    sc.cycles.max_bounces = 0
    sc.render.resolution_x, sc.render.resolution_y = MW, MH
    sc.render.resolution_percentage = OUT_PCT
    sc.render.film_transparent = False
    sc.render.image_settings.file_format = "PNG"
    sc.render.image_settings.color_mode = "RGB"
    sc.render.image_settings.color_depth = "8"
    sc.view_settings.view_transform = "Standard"
    sc.view_settings.look = "None"
    w = bpy.data.worlds.new("W")
    sc.world = w
    w.use_nodes = True
    w.node_tree.nodes["Background"].inputs[0].default_value = (0, 0, 0, 1)
    MURALS.mkdir(parents=True, exist_ok=True)
    sc.render.filepath = str(MURALS / f"{name}.png")
    bpy.ops.render.render(write_still=True)
    print(f"[murals] {name}.png  {MW * OUT_PCT // 100}x{MH * OUT_PCT // 100}  strokes={sum(len(s) for s in mu.strokes.values())}")
    REPORT.append(("murals", name, 0, None, []))


def _architect(mu, cx, base, h, f):
    """Tall robed Architect: pointed hood with a glowing eye slit, halo crown, a raised sowing hand."""
    X = lambda u: cx + f * u * h  # noqa: E731
    Y = lambda v: base + v * h  # noqa: E731
    robe = [(X(-0.2), Y(0.0)), (X(-0.14), Y(0.38)), (X(-0.1), Y(0.7)), (X(-0.085), Y(0.82)), (X(-0.035), Y(0.95)),
            (X(0.0), Y(0.99)), (X(0.05), Y(0.93)), (X(0.09), Y(0.8)), (X(0.11), Y(0.7)), (X(0.15), Y(0.38)),
            (X(0.21), Y(0.0)), (X(0.0), Y(-0.015))]
    mu.line(robe, 4.0, "cyan", closed=True)
    mu.ellipse(X(0.012), Y(0.84), 0.036 * h, 0.058 * h, 3.0, "cyan")
    mu.line([(X(-0.004), Y(0.848)), (X(0.032), Y(0.848))], 3.0, "amber")
    hc = (X(0.0), Y(0.9))
    mu.ellipse(hc[0], hc[1], 0.12 * h, 0.12 * h, 2.5, "amber", a0=0.35, a1=math.pi - 0.35)
    for k in range(5):
        a = 0.6 + k * (math.pi - 1.2) / 4
        mu.line([(hc[0] + 0.135 * h * math.cos(a), hc[1] + 0.135 * h * math.sin(a)),
                 (hc[0] + 0.165 * h * math.cos(a), hc[1] + 0.165 * h * math.sin(a))], 2.5, "amber")
    mu.line([(X(0.01), Y(0.74)), (X(0.02), Y(0.02))], 2.5, "cyan")
    mu.line([(X(-0.06), Y(0.62)), (X(-0.12), Y(0.06))], 2.0, "cyan")
    mu.line([(X(0.08), Y(0.6)), (X(0.14), Y(0.06))], 2.0, "cyan")
    mu.line([(X(-0.125), Y(0.47)), (X(0.135), Y(0.5))], 3.0, "amber")
    mu.line([(X(-0.18), Y(0.11)), (X(0.19), Y(0.11))], 2.0, "amber")
    for k in range(5):
        mu.dot(X(-0.14 + k * 0.07), Y(0.055), 2.6, "amber")
    sh, el, hand = (X(0.1), Y(0.69)), (X(0.24), Y(0.6)), (X(0.34), Y(0.71))
    mu.line([sh, el, hand], 3.5, "cyan")
    mu.line([(X(0.1), Y(0.6)), (X(0.18), Y(0.47)), el], 3.0, "cyan")
    for k in range(5):
        a = math.radians(30 + k * 22)
        a = a if f > 0 else math.pi - a
        mu.line([hand, (hand[0] + math.cos(a) * 0.045 * h, hand[1] + math.sin(a) * 0.045 * h)], 2.2, "cyan")
    mu.dot(hand[0], hand[1], 4.0, "amber")
    return hand


def _place(mu, ox, oy, rot, items, st="amber", k=1.0):
    """Draw small glyphs given in local coords (x along the ground tangent, y up) at (ox, oy) rotated by rot."""
    cr, sr = math.cos(rot), math.sin(rot)
    T = lambda x, y: (ox + (x * cr - y * sr) * k, oy + (x * sr + y * cr) * k)  # noqa: E731
    for it in items:
        if it[0] == "line":
            mu.line([T(*q) for q in it[1]], it[2], st, closed=it[3] if len(it) > 3 else False)
        elif it[0] == "ell":
            _, x, y, rx, ry, w, r2 = it
            c = T(x, y)
            mu.ellipse(c[0], c[1], rx * k, ry * k, w, st, rot=rot + r2)
        elif it[0] == "dot":
            c = T(it[1], it[2])
            mu.dot(c[0], c[1], it[3] * k, "cyan" if st == "amber" else "amber")


def _quad_bezier(p0, p1, p2, n):
    return [((1 - t) ** 2 * p0[0] + 2 * (1 - t) * t * p1[0] + t * t * p2[0],
             (1 - t) ** 2 * p0[1] + 2 * (1 - t) * t * p1[1] + t * t * p2[1]) for t in (i / (n - 1) for i in range(n))]


def mural_seed():
    mu = Mural()
    mu.frame()
    px_, py_, pr = 512, 150, 104
    mu.stars(90, 1, avoid=lambda x, y: (x - px_) ** 2 + (y - py_) ** 2 < (pr + 30) ** 2)
    # planet with latitude bands, continents and an orbit
    mu.circle(px_, py_, pr, 4.5, "cyan")
    mu.ellipse(px_, py_, pr - 2, 24, 2.5, "cyan", a0=math.pi, a1=TAU)
    mu.ellipse(px_, py_ + 52, 88, 17, 2.0, "cyan", a0=math.pi, a1=TAU)
    mu.ellipse(px_, py_ - 52, 88, 17, 2.0, "cyan", a0=math.pi, a1=TAU)
    mu.line([(470, 200), (492, 214), (520, 208), (536, 188), (512, 178), (486, 182)], 2.5, "amber", closed=True)
    mu.line([(540, 120), (566, 132), (584, 112), (566, 96), (546, 100)], 2.5, "amber", closed=True)
    orx = 178
    a = math.acos(pr / orx)
    mu.ellipse(px_, py_, orx, 30, 2.5, "cyan", a0=math.pi, a1=TAU)
    mu.ellipse(px_, py_, orx, 30, 2.5, "cyan", a0=0.0, a1=0.62)
    mu.ellipse(px_, py_, orx, 30, 2.5, "cyan", a0=math.pi - 0.62, a1=math.pi)
    # four Architects scattering seeds of light toward the planet
    hands = [(_architect(mu, 120, 52, 360, 1), (450, 236)), (_architect(mu, 270, 72, 300, 1), (488, 254)),
             (_architect(mu, 904, 52, 360, -1), (574, 236)), (_architect(mu, 754, 72, 300, -1), (536, 254))]
    for hand, target in hands:
        ctrl = ((hand[0] + target[0]) / 2, max(hand[1], target[1]) + 70)
        pts = _quad_bezier(hand, ctrl, target, 11)[1:]
        for i, (x, y) in enumerate(pts):
            mu.dot(x, y, 2.2 + 3.2 * i / len(pts), "amber")
        mu.sparkle(pts[3][0], pts[3][1] + 12, 7)
    # life sprouting where the seeds land: a sprout, a little walker, a hopper, a seedling tree, a flyer
    sprout = [("line", [(0, 0), (0, 30)], 3.0), ("ell", -8, 17, 8, 4, 2.5, 0.6), ("ell", 8, 23, 8, 4, 2.5, -0.6), ("dot", 0, 33, 3.5)]
    walker = [("ell", 0, 15, 15, 8, 2.5, 0.0), ("line", [(13, 19), (22, 27)], 2.5), ("ell", 25, 29, 6, 5, 2.5, 0.0),
              ("line", [(-9, 9), (-12, 0)], 2.2), ("line", [(-3, 8), (-4, 0)], 2.2), ("line", [(4, 8), (5, 0)], 2.2),
              ("line", [(10, 9), (13, 0)], 2.2), ("line", [(-15, 16), (-25, 22), (-30, 18)], 2.2), ("dot", 27, 30, 2.0)]
    hopper = [("ell", 0, 12, 10, 10, 2.5, 0.0), ("line", [(-4, 21), (-8, 36)], 2.5), ("line", [(4, 21), (8, 36)], 2.5),
              ("line", [(-6, 3), (-10, 0)], 2.2), ("line", [(6, 3), (10, 0)], 2.2), ("dot", 3, 14, 2.2)]
    tree = [("line", [(0, 0), (0, 22)], 3.0), ("line", [(0, 22), (-10, 34)], 2.5), ("line", [(0, 22), (10, 34)], 2.5),
            ("line", [(0, 14), (-7, 22)], 2.2), ("dot", -10, 36, 3.5), ("dot", 10, 36, 3.5), ("dot", 0, 26, 3.0)]
    for ang, glyph in ((2.19, walker), (1.8, sprout), (1.34, tree), (0.95, hopper), (2.55, sprout), (0.6, sprout)):
        _place(mu, px_ + pr * math.cos(ang), py_ + pr * math.sin(ang), ang - math.pi / 2, glyph, k=1.3)
    for x0, y0, s_ in ((468, 318, 1.0), (556, 334, 0.8)):
        mu.line([(x0 - 16 * s_, y0 + 8 * s_), (x0 - 6 * s_, y0 + 2 * s_), (x0, y0 - 2 * s_), (x0 + 6 * s_, y0 + 2 * s_),
                 (x0 + 16 * s_, y0 + 8 * s_)], 2.5, "amber")
    render_mural(mu, "mural_seed")


def _dice(mu, cx, cy, n, r=7.0, gap=19, st="amber"):
    layouts = {1: [(0, 0)], 2: [(-1, 1), (1, -1)], 3: [(-1, 1), (0, 0), (1, -1)],
               4: [(-1, 1), (1, 1), (-1, -1), (1, -1)], 5: [(-1, 1), (1, 1), (0, 0), (-1, -1), (1, -1)],
               6: [(-1, 1), (1, 1), (-1, 0), (1, 0), (-1, -1), (1, -1)]}
    for dx, dy in layouts[n]:
        mu.dot(cx + dx * gap, cy + dy * gap, r, st)


def _round_rect(mu, x0, y0, x1, y1, r, w, st):
    pts = []
    for cx, cy, a0 in ((x1 - r, y0 + r, -math.pi / 2), (x1 - r, y1 - r, 0.0), (x0 + r, y1 - r, math.pi / 2), (x0 + r, y0 + r, math.pi)):
        for i in range(5):
            a = a0 + i / 4 * math.pi / 2
            pts.append((cx + r * math.cos(a), cy + r * math.sin(a)))
    mu.line(pts, w, st, closed=True)


def _hexagon(mu, cx, cy, r, w=4.0, st="cyan", dots=False):
    mu.polygon(cx, cy, r, 6, w, st, rot=math.pi / 2)
    if dots:
        for i in range(6):
            a = math.pi / 2 + i * TAU / 6
            mu.dot(cx + r * 0.55 * math.cos(a), cy + r * 0.55 * math.sin(a), r * 0.13, "amber")


def mural_base6():
    """Counting with six-fingered hands: digits 1..5, six dots folding into the hexagon "six",
    and a worked example: [2 | 3] = two hexagons + three dots = 15 tally marks; [1 | -] = one six."""
    mu = Mural()
    mu.frame()
    # a raised six-fingered hand, one glowing dot above each finger, the six dots becoming one hexagon
    mu.line([(126, 70), (128, 200), (266, 200), (268, 70), (246, 50), (146, 50)], 4.5, "cyan", closed=True)
    tips = []
    for k, (x, ang, L) in enumerate(((128, 2.25, 72), (156, 1.78, 100), (180, 1.66, 116), (206, 1.56, 120),
                                     (230, 1.46, 112), (254, 1.36, 94))):
        bx, by = (x, 198) if k else (128, 150)
        d = (math.cos(ang), math.sin(ang))
        nrm = (-d[1], d[0])
        hw = 10
        tip = (bx + d[0] * L, by + d[1] * L)
        pts = [(bx + nrm[0] * hw, by + nrm[1] * hw), (tip[0] + nrm[0] * hw, tip[1] + nrm[1] * hw)]
        for i in range(1, 6):
            a = math.atan2(nrm[1], nrm[0]) - i / 6 * math.pi
            pts.append((tip[0] + math.cos(a) * hw, tip[1] + math.sin(a) * hw))
        pts += [(tip[0] - nrm[0] * hw, tip[1] - nrm[1] * hw), (bx - nrm[0] * hw, by - nrm[1] * hw)]
        mu.line(pts, 3.5, "cyan")
        tips.append((tip[0] + d[0] * 24, tip[1] + d[1] * 24))
    for x, y in tips:
        mu.dot(x, y, 7, "amber")
    mu.line([(x, y + 20) for x, y in tips[1:]] + [(298, tips[-1][1] + 26)], 2.0, "dim")
    mu.line([(298, tips[-1][1] + 26), (298, 400)], 2.5, "amber")
    mu.line([(290, 390), (298, 402), (306, 390)], 2.5, "amber")
    _hexagon(mu, 298, 432, 22, 4.5, "amber")
    # carved dividers between the hand, the digit row and the worked example
    mu.line([(340, 50), (340, 462)], 3.0, "dim")
    mu.line([(360, 296), (990, 296)], 3.0, "dim")
    # digits one to five (dots + tally), then six dots fold into the hexagon "six" sign
    for k in range(5):
        cx = 410 + k * 92
        _round_rect(mu, cx - 38, 352, cx + 38, 432, 10, 3.0, "cyan")
        _dice(mu, cx, 392, k + 1, r=6.5, gap=19)
        for t in range(k + 1):
            mu.line([(cx - k * 7.5 + t * 15, 322), (cx - k * 7.5 + t * 15, 340)], 2.5, "cyan")
    _round_rect(mu, 832, 352, 912, 432, 10, 3.0, "cyan")
    _hexagon(mu, 872, 392, 30, 3.0, "cyan", dots=True)
    mu.line([(920, 392), (942, 392)], 3.0, "amber")
    mu.line([(933, 384), (944, 392), (933, 400)], 3.0, "amber")
    _hexagon(mu, 966, 392, 15, 4.5, "amber")
    # worked example, row 1: the numeral [two sixes | three ones]; row 2: what it means
    _round_rect(mu, 400, 168, 640, 252, 14, 4.0, "cyan")
    mu.line([(520, 175), (520, 245)], 3.5, "cyan")
    _hexagon(mu, 460, 270, 9, 2.5, "dim")
    mu.dot(580, 270, 5, "dimstar")
    _dice(mu, 460, 210, 2, r=8, gap=22)
    _dice(mu, 580, 210, 3, r=8, gap=22)
    for x in (420, 500):
        _hexagon(mu, x, 100, 32, 4.0, "cyan", dots=True)
    mu.line([(452, 100), (468, 100)], 2.5, "dim")
    mu.line([(540, 92), (540, 108)], 3.0, "cyan")
    mu.line([(532, 100), (548, 100)], 3.0, "cyan")
    for k in range(3):
        mu.dot(570 + k * 28, 100, 9, "amber")
    for (x0, y0), (x1, y1) in (((440, 222), (420, 136)), ((480, 198), (500, 136)), ((580, 198), (598, 114))):
        mu.line([(x0, y0 - 14), (x1, y1)], 1.8, "dim")
    # = fifteen tally marks grouped six, six and three
    mu.line([(668, 108), (692, 108)], 3.5, "cyan")
    mu.line([(668, 94), (692, 94)], 3.5, "cyan")
    x = 716
    for cnt in (6, 6, 3):
        for t in range(cnt):
            mu.line([(x, 66), (x, 136)], 3.0, "cyan")
            x += 15
        if cnt == 6:
            mu.line([(x - 6 * 15 - 6, 80), (x - 9, 124)], 3.0, "amber")
        x += 18
    # second numeral: [one six | zero ones] = one hexagon
    _round_rect(mu, 720, 168, 860, 252, 14, 4.0, "cyan")
    mu.line([(790, 175), (790, 245)], 3.5, "cyan")
    _dice(mu, 755, 210, 1, r=9)
    mu.line([(810, 210), (840, 210)], 4.0, "amber")
    mu.line([(878, 218), (902, 218)], 3.5, "cyan")
    mu.line([(878, 204), (902, 204)], 3.5, "cyan")
    _hexagon(mu, 950, 210, 30, 4.0, "cyan", dots=True)
    render_mural(mu, "mural_base6")


def mural_starway():
    mu = Mural()
    mu.frame()
    rnd = random.Random(5)
    for r in (420, 520, 640):
        mu.ellipse(512, -240, r, r, 2.0, "dim", a0=0.5, a1=math.pi - 0.5)
    for k in range(13):
        a = 0.55 + k * (math.pi - 1.1) / 12
        mu.line([(512 + 640 * math.cos(a), -240 + 640 * math.sin(a)), (512 + 670 * math.cos(a), -240 + 670 * math.sin(a))], 2, "dim")
    mu.stars(140, 8)

    def cluster(cx, cy, n, rad, seed):
        rr = random.Random(seed)
        pts = []
        while len(pts) < n:
            p = (cx + rr.uniform(-rad, rad), cy + rr.uniform(-rad * 0.65, rad * 0.65))
            if all((p[0] - q[0]) ** 2 + (p[1] - q[1]) ** 2 > 30 ** 2 for q in pts):
                pts.append(p)
        done = [pts[0]]
        rest = pts[1:]
        while rest:  # nearest-neighbour tree for constellation lines
            best = min(((a, b) for a in done for b in rest), key=lambda e: (e[0][0] - e[1][0]) ** 2 + (e[0][1] - e[1][1]) ** 2)
            mu.line([best[0], best[1]], 2.2, "cyan")
            done.append(best[1])
            rest.remove(best[1])
        for i, (x, y) in enumerate(pts):
            mu.dot(x, y, rr.uniform(3.0, 6.5), "cyan" if i % 3 else "amber")
        return pts

    left = cluster(240, 300, 13, 140, 2)
    right = cluster(800, 220, 13, 140, 3)
    a = max(left, key=lambda p: p[0] - abs(p[1] - 280) * 0.5)
    z = min(right, key=lambda p: p[0] + abs(p[1] - 240) * 0.5)
    ways = [a, (430, 360), (510, 300), (575, 330), (640, 250), z]
    path = smooth([Vector((x, y, 0)) for x, y in ways], 6)
    mu.line([(p.x, p.y) for p in path], 5.0, "amber")
    for x, y in ways[1:-1]:
        mu.circle(x, y, 13, 2.5, "amber")
        mu.dot(x, y, 5, "amber")
    for i in range(3, len(path) - 3, 5):
        p, q = path[i], path[i + 1]
        d = (q - p).normalized()
        nrm = Vector((-d.y, d.x, 0))
        c = (p + q) / 2
        mu.line([(c.x - d.x * 9 + nrm.x * 8, c.y - d.y * 9 + nrm.y * 8), (c.x, c.y),
                 (c.x - d.x * 9 - nrm.x * 8, c.y - d.y * 9 - nrm.y * 8)], 2.5, "amber")
    for r in (12, 22, 34):
        mu.circle(a[0], a[1], r, 2.2, "amber")
    mu.polygon(z[0], z[1], 24, 6, 3.0, "amber")
    mu.polygon(z[0], z[1], 34, 6, 2.0, "cyan", rot=0.0)
    # spiral galaxy glyph and compass
    for arm in range(2):
        pts = [(910 + 6 * math.exp(0.2 * t) * math.cos(t + arm * math.pi), 420 + 4 * math.exp(0.2 * t) * math.sin(t + arm * math.pi))
               for t in (i * 0.25 for i in range(40))]
        mu.line(pts, 2.5, "cyan")
    mu.dot(910, 420, 5, "amber")
    cx, cy = 90, 95
    mu.circle(cx, cy, 34, 2.5, "cyan")
    mu.line([(cx, cy - 48), (cx, cy + 48)], 2.0, "cyan")
    mu.line([(cx - 48, cy), (cx + 48, cy)], 2.0, "cyan")
    mu.line([(cx - 8, cy + 10), (cx, cy + 46), (cx + 8, cy + 10)], 2.5, "amber", closed=True)
    render_mural(mu, "mural_starway")


def _person(mu, x, base, h, st="amber", arm="down", hand=None):
    head = (x, base + h * 0.88)
    mu.circle(head[0], head[1], h * 0.11, 2.6, st)
    neck = (x, base + h * 0.76)
    mu.line([neck, (x - h * 0.16, base + h * 0.3), (x + h * 0.16, base + h * 0.3)], 2.6, st, closed=True)
    mu.line([(x - h * 0.07, base + h * 0.3), (x - h * 0.1, base)], 2.6, st)
    mu.line([(x + h * 0.07, base + h * 0.3), (x + h * 0.1, base)], 2.6, st)
    sh = (x, base + h * 0.7)
    if arm == "up":
        mu.line([sh, (x + h * 0.2, base + h * 0.95), (x + h * 0.26, base + h * 1.18)], 2.6, st)
    elif arm == "wave":
        mu.line([sh, (x - h * 0.24, base + h * 0.85), (x - h * 0.3, base + h * 1.08)], 2.6, st)
    if hand is not None:
        mu.line([sh, hand], 2.6, st)
    mu.line([sh, (x + (h * 0.22 if arm != "up" else -h * 0.22), base + h * 0.45)], 2.6, st)
    return (x + h * 0.26, base + h * 1.18)


def mural_giants():
    """Small figures beside enormous gentle creatures: the long-legged walker and the floating jelly."""
    mu = Mural()
    mu.frame()
    mu.stars(60, 11, avoid=lambda x, y: y < 120)
    ground = [(30, 70)] + [(x, 70 + 8 * math.sin(x * 0.012) + 5 * math.sin(x * 0.031)) for x in range(80, 1000, 50)] + [(994, 72)]
    mu.line(ground, 3.0, "dim")
    gy = lambda x: 70 + 8 * math.sin(x * 0.012) + 5 * math.sin(x * 0.031)  # noqa: E731
    P = lambda vs: [(v.x, v.y) for v in vs]  # noqa: E731
    V3 = lambda pts: [Vector((x, y, 0)) for x, y in pts]  # noqa: E731
    # the walker: hunched body, drooping head with eye cluster and tentacles, six long legs
    back = P(smooth(V3([(495, 300), (455, 345), (365, 398), (275, 394), (210, 356), (172, 308)]), 4))
    belly = P(smooth(V3([(172, 308), (220, 300), (300, 312), (400, 302), (495, 300)]), 4))
    mu.line(back + belly[1:-1], 4.0, "cyan", closed=True)
    for k in range(4):
        x = 255 + k * 60
        top = min(back, key=lambda q: abs(q[0] - x))
        bot = min(belly, key=lambda q: abs(q[0] - x))
        mu.line([(top[0], top[1] - 8), ((top[0] + bot[0]) / 2 + 7, (top[1] + bot[1]) / 2), (bot[0], bot[1] + 8)], 2.0, "dim")
        mu.line([(top[0], top[1] + 2), (top[0] + 9, top[1] + 17)], 2.5, "cyan")
        mu.dot((top[0] + bot[0]) / 2 - 18, (top[1] + bot[1]) / 2 - 2, 3.5, "amber")
    hx, hy = 146, 268
    mu.line([(176, 316), (158, 296)], 4.0, "cyan")
    mu.ellipse(hx, hy, 36, 26, 4.0, "cyan", rot=0.8)
    for dx, dy, r in ((-16, -2, 5.5), (-6, 10, 4.5), (-24, 10, 3.5), (-8, -14, 3.5), (-26, -12, 3.0)):
        mu.dot(hx + dx, hy + dy, r, "amber")
    for k in range(5):
        x0 = hx - 12 + k * 9
        mu.line(P(smooth(V3([(x0, hy - 20), (x0 - 6 + 3 * k, hy - 60), (x0 + 4, hy - 95), (x0 - 2 + 4 * k, hy - 122 + 6 * k)]), 3)),
                2.4, "cyan")
    legs = [(212, -1.0), (246, -0.7), (300, -0.15), (336, 0.2), (420, 0.75), (458, 1.0)]
    for i, (hipx, d) in enumerate(legs):
        hip = min(belly, key=lambda q: abs(q[0] - hipx))
        far = i % 2 == 1
        knee = (hipx + d * 42, 200 + (14 if far else 0))
        foot_x = hipx + d * 58 + (6 if far else -6)
        foot = (foot_x, gy(foot_x) + 2)
        mu.line(P(smooth(V3([(hip[0], hip[1] + 4), knee, foot]), 5)), 2.2 if far else 3.4, "dim" if far else "cyan")
        mu.dot(knee[0], knee[1], 3.0 if far else 4.0, "amber")
    # the floating jelly with frilled arms and trailing tendrils
    jx, jy = 805, 352
    mu.ellipse(jx, jy, 106, 78, 4.5, "cyan", a0=0.0, a1=math.pi)
    mu.ellipse(jx, jy, 70, 46, 2.0, "cyan", a0=0.15, a1=math.pi - 0.15)
    for k in range(7):
        mu.ellipse(jx - 106 + 15 + k * 30.3, jy, 15, 9, 3.0, "cyan", a0=math.pi, a1=TAU)
    for k in range(6):
        a = 0.42 + k * 0.46
        mu.dot(jx + 88 * math.cos(a), jy + 62 * math.sin(a), 4.5, "amber")
    for k in range(3):
        x0 = jx - 22 + k * 22
        mu.line(P(smooth(V3([(x0, jy - 6), (x0 + 10, jy - 60), (x0 - 8, jy - 110), (x0 + 6, jy - 160)]), 4)), 3.4, "cyan")
    for k in range(7):
        x0 = jx - 91 + k * 30.3
        L = 150 + 40 * math.sin(k * 1.9)
        mu.line([(x0 + 9 * math.sin(i * 0.8 + k), jy - 9 - i * L / 7) for i in range(8)], 2.0, "cyan")
    # small figures: one points at the walker, a parent holds a child's hand, one reaches to the jelly
    _person(mu, 548, gy(548) + 3, 58, arm="wave")
    _person(mu, 596, gy(596) + 3, 56)
    _person(mu, 626, gy(626) + 3, 34)
    mu.line([(596 + 56 * 0.22, gy(596) + 3 + 56 * 0.45), (626 - 34 * 0.2, gy(626) + 3 + 34 * 0.5)], 2.4, "amber")
    hand = _person(mu, 668, gy(668) + 3, 56, arm="up")
    for x, y in _quad_bezier(hand, (705, 175), (714, 168), 6)[1:]:
        mu.dot(x, y, 2.4, "amber")
    _person(mu, 500, gy(500) + 3, 50)
    # crescent moon
    mu.ellipse(560, 432, 24, 24, 3.0, "amber", a0=math.pi * 0.35, a1=math.pi * 1.65)
    mu.ellipse(571, 432, 19, 19, 2.5, "amber", a0=math.pi * 0.47, a1=math.pi * 1.53)
    render_mural(mu, "mural_giants")


# ================================================================== main
GROUPS = {
    # v4.2: the five v3 creatures are rebuilt in detail by tools/blender/gen_creatures.py (creature_kit);
    # the builders above are kept for reference but no longer exported (they would overwrite them).
    "props": (mural_wall, statue_seated, obelisk_glyph, observatory_stone, aqueduct_arch, floating_rock, rib_fossil),
    "market": (stall, crate_stack, fruit_basket, lantern_string, holo_sign, cargo_drone, shuttle),
    # v4: the citizens (and animal-folk) are built by tools/blender/gen_v4_characters.py; the v3
    # builders above are kept for reference but no longer exported (they would overwrite them).
    "murals": (mural_seed, mural_base6, mural_starway, mural_giants),
}

if __name__ == "__main__":
    wanted = sys.argv[1:] or list(GROUPS)
    for g in wanted:
        if g not in GROUPS:
            sys.exit(f"unknown group {g!r}; choose from {', '.join(GROUPS)}")
    for g in wanted:
        for fn in GROUPS[g]:
            fn()
    print("\nsummary")
    for group, name, tris, budget, objs in REPORT:
        if group != "murals":
            print(f"  {group:9s} {name:22s} tris={tris:5d}{'' if budget is None else f' / {budget}'}  {objs}")
