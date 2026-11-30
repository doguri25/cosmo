"""v4.1 warp ship (spec v4.1 §6.1): the exploration cruiser Arcadia, an original design, about 24 m long.

Run: /root/tools/bpyenv/bin/python tools/blender/gen_v41_ship.py [--fast] [--no-bake]
  --fast     512 px bakes with few samples (quick look while iterating)
  --no-bake  geometry only, flat colours
Output: game/assets/models/ship/arcadia.glb with its baked textures embedded (Godot extracts them next
to the GLB on import as arcadia_<name>.png):
  albedo    paint, panel lines, livery, hazard stripes, decals (name, hull number), grime, AO
  orm       R = ambient occlusion, G = roughness, B = metallic (glTF metallic-roughness channels)
  normal    tangent-space panel grooves and fine surface noise
  emission  glowing trim strips

Blender: metres, +Z up, the nose toward -Y (Godot +Z, the model convention), port = +X.
Nodes the warp scene finds by name (game/scripts/warp.gd):
  Hull                  fuselage, wings, nacelles, engine pods, fins, greebles (the baked material)
  Canopy                cockpit glass
  Windows               emissive window strips
  CoilRing_0..5         warp-coil bands, numbered rear -> front; each holds the band of both nacelles
                        (origin on the ship's centre line at the band's station)
  Engine_L / Engine_R   inner nozzle glow of the port / starboard main engine (origin inside the nozzle)
  Thruster_FL/FR/RL/RR  manoeuvring thrusters, front / rear, port (L) / starboard (R); origin at the
                        forward nozzle exit (they fire forward to brake)
  NavLight_Port (red), NavLight_Starboard (green), NavLight_Strobe* (white)
Deterministic: fixed seeds, the same file on every run.
"""
import math
import pathlib
import random
import sys
import time

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))
import bpy  # noqa: E402
import bmesh  # noqa: E402
from mathutils import Matrix, Vector  # noqa: E402

import common as C  # noqa: E402

ARGS = sys.argv[1:]
FAST = "--fast" in ARGS
BAKE = "--no-bake" not in ARGS
RES = 512 if FAST else 2048
FONT = C.ROOT / "game" / "assets" / "fonts" / "Pretendard-Black.otf"
TMP = pathlib.Path("/tmp/arcadia_bake")

# part ids (float face attribute "pid"): what the bake paints on each face
PAINT, DARK, NAVY, HEAT, AMBER, GLOW, BLACK, METAL = range(8)
NPART = 8

# ------------------------------------------------------------------ fuselage shape
FY0, FY1 = -12.0, 10.4          # nose tip, rear bulkhead
FL = FY1 - FY0
STATIONS = [  # t (0 nose .. 1 rear), half width, top, bottom
    (0.00, 0.08, 0.04, -0.16),
    (0.04, 0.50, 0.27, -0.34),
    (0.10, 0.95, 0.56, -0.50),
    (0.18, 1.30, 0.86, -0.64),
    (0.28, 1.56, 1.10, -0.76),
    (0.40, 1.78, 1.27, -0.86),
    (0.55, 1.98, 1.35, -0.94),
    (0.70, 2.12, 1.38, -0.98),
    (0.85, 2.18, 1.33, -0.98),
    (0.95, 2.12, 1.25, -0.94),
    (1.00, 2.02, 1.17, -0.90),
]


def pchip(xs, ys):
    """Monotone cubic interpolation (no overshoot between stations)."""
    n = len(xs)
    h = [xs[i + 1] - xs[i] for i in range(n - 1)]
    d = [(ys[i + 1] - ys[i]) / h[i] for i in range(n - 1)]
    m = [0.0] * n
    m[0], m[-1] = d[0], d[-1]
    for i in range(1, n - 1):
        if d[i - 1] * d[i] <= 0:
            m[i] = 0.0
        else:
            w1, w2 = 2 * h[i] + h[i - 1], h[i] + 2 * h[i - 1]
            m[i] = (w1 + w2) / (w1 / d[i - 1] + w2 / d[i])

    def f(x):
        if x <= xs[0]:
            return ys[0]
        if x >= xs[-1]:
            return ys[-1]
        i = 0
        while xs[i + 1] < x:
            i += 1
        t = (x - xs[i]) / h[i]
        return ((2 * t ** 3 - 3 * t ** 2 + 1) * ys[i] + (t ** 3 - 2 * t ** 2 + t) * h[i] * m[i]
                + (-2 * t ** 3 + 3 * t ** 2) * ys[i + 1] + (t ** 3 - t ** 2) * h[i] * m[i + 1])
    return f


_W = pchip([s[0] for s in STATIONS], [s[1] for s in STATIONS])
_ZT = pchip([s[0] for s in STATIONS], [s[2] for s in STATIONS])
_ZB = pchip([s[0] for s in STATIONS], [s[3] for s in STATIONS])


def t_of(y):
    return (y - FY0) / FL


def section(t):
    """Half section (x, z) from the top centre down the port side to the bottom centre: flat deck,
    shoulder chamfer, upper side, the strake (widest line), an undercut, lower chamfer, belly."""
    w, zt, zb = _W(t), _ZT(t), _ZB(t)
    h = zt - zb
    zm = zb + 0.42 * h
    return [(0.0, zt), (0.40 * w, zt), (0.78 * w, zt - 0.18 * h), (0.96 * w, zm + 0.10 * h), (w, zm),
            (0.90 * w, zm - 0.07 * h), (0.78 * w, zb + 0.22 * h), (0.40 * w, zb), (0.0, zb)]


def hull_p(t, s):
    """Fuselage surface. s runs 0..16 around the section (0 top centre, 4 port strake, 8 bottom centre,
    12 starboard strake); key points sit at integer s."""
    s = s % 16.0
    sec = section(t)
    side = 1.0
    if s > 8.0:
        s, side = 16.0 - s, -1.0
    k = min(int(s), 7)
    f = s - k
    x = sec[k][0] + (sec[k + 1][0] - sec[k][0]) * f
    z = sec[k][1] + (sec[k + 1][1] - sec[k][1]) * f
    return Vector((x * side, FY0 + FL * t, z))


def hull_frame(t, s):
    """Surface point, outward normal, tangent along the hull (+Y) and across (B = N x T)."""
    e = 1e-3
    p = hull_p(t, s)
    dt = hull_p(min(t + e, 1.0), s) - hull_p(max(t - e, 0.0), s)
    ds = hull_p(t, s + e) - hull_p(t, s - e)
    n = ds.cross(dt).normalized()
    tan = dt.normalized()
    return p, n, tan, n.cross(tan).normalized()


# ------------------------------------------------------------------ mesh builder
def frame_matrix(o, x, y, z, sc=(1, 1, 1)):
    return Matrix(((x[0] * sc[0], y[0] * sc[1], z[0] * sc[2], o[0]),
                   (x[1] * sc[0], y[1] * sc[1], z[1] * sc[2], o[1]),
                   (x[2] * sc[0], y[2] * sc[1], z[2] * sc[2], o[2]),
                   (0, 0, 0, 1)))


AX = Vector((1, 0, 0))
AY = Vector((0, 1, 0))
AZ = Vector((0, 0, 1))


class Builder:
    """One object's geometry: faces carry a part id and, on decal faces, a decal UV."""

    def __init__(self):
        self.bm = bmesh.new()
        self.uv = self.bm.loops.layers.uv.new("UVMap")       # filled by the smart projection
        self.duv = self.bm.loops.layers.uv.new("decal_uv")   # (-1, -1) = no decal
        self.pid = self.bm.faces.layers.float.new("pid")

    def v(self, co):
        return self.bm.verts.new(co)

    def f(self, verts, pid):
        face = self.bm.faces.new(verts)
        face[self.pid] = pid
        for lp in face.loops:
            lp[self.duv].uv = (-1.0, -1.0)
        return face

    def tag(self, verts, pid, recalc=True):
        faces = list({fc for vv in verts for fc in vv.link_faces})
        for fc in faces:
            fc[self.pid] = pid
            for lp in fc.loops:
                lp[self.duv].uv = (-1.0, -1.0)
        if recalc:
            bmesh.ops.recalc_face_normals(self.bm, faces=faces)
        return faces

    def box(self, m, pid):
        return self.tag(bmesh.ops.create_cube(self.bm, size=1.0, matrix=m)["verts"], pid)

    def cone(self, m, r1, r2, depth, segs, pid, caps=True):
        r = bmesh.ops.create_cone(self.bm, cap_ends=caps, cap_tris=False, segments=segs, radius1=r1,
                                  radius2=r2, depth=depth, matrix=m)
        return self.tag(r["verts"], pid, recalc=caps)

    def ico(self, m, r, sub, pid):
        return self.tag(bmesh.ops.create_icosphere(self.bm, subdivisions=sub, radius=r, matrix=m)["verts"], pid)

    def grid(self, rows, pid, closed_u=False, flip=False):
        """Quads between consecutive rows of verts; winding (r,c)->(r,c+1)->(r+1,c+1)->(r+1,c)."""
        out = []
        for r in range(len(rows) - 1):
            a, b = rows[r], rows[r + 1]
            n = len(a) if closed_u else len(a) - 1
            for c in range(n):
                c2 = (c + 1) % len(a)
                q = [a[c], a[c2], b[c2], b[c]]
                if flip:
                    q.reverse()
                out.append(self.f(q, pid))
        return out

    def solid_loft(self, rings, pid, cap0=True, cap1=True):
        """Closed tube through rings of points (each ring a closed loop), capped, normals outward."""
        vr = [[self.v(p) for p in ring] for ring in rings]
        faces = self.grid(vr, pid, closed_u=True)
        if cap0:
            faces.append(self.f(list(reversed(vr[0])), pid))
        if cap1:
            faces.append(self.f(vr[-1], pid))
        bmesh.ops.recalc_face_normals(self.bm, faces=faces)
        return faces

    def obj(self, name, mats, location=(0, 0, 0)):
        me = bpy.data.meshes.new(name)
        bm = self.bm
        if Vector(location).length > 0:
            bmesh.ops.translate(bm, verts=bm.verts, vec=-Vector(location))
        bm.normal_update()
        bm.to_mesh(me)
        bm.free()
        o = bpy.data.objects.new(name, me)
        o.location = location
        bpy.context.scene.collection.objects.link(o)
        for m in mats:
            me.materials.append(m)
        for p in me.polygons:
            p.use_smooth = False
        return o


def ring_pts(cx, y, cz, r, segs, rot=0.0, sx=1.0, sz=1.0):
    return [Vector((cx + r * sx * math.cos(rot + math.tau * j / segs), y, cz + r * sz * math.sin(rot + math.tau * j / segs)))
            for j in range(segs)]


def tube(b, cx, cz, ys, rs, segs, pid, rot=0.0, cap0=True, cap1=True):
    return b.solid_loft([ring_pts(cx, y, cz, r, segs, rot) for y, r in zip(ys, rs)], pid, cap0, cap1)


# ------------------------------------------------------------------ hull parts
def fuselage(b):
    """Skin loft (flat facets between the section key points) with a pointed nose and a rear cap."""
    n = 64
    ts = [(i / n) ** 1.15 for i in range(n + 1)]
    rows = []
    for t in ts[1:]:
        rows.append([b.v(hull_p(t, s)) for s in range(16)])
    faces = []
    for r in range(len(rows) - 1):
        a, c = rows[r], rows[r + 1]
        for j in range(16):
            j2 = (j + 1) % 16
            seg = j if j < 8 else 15 - j      # mirrored segment index
            pid = DARK if seg == 4 else PAINT
            faces.append(b.f([a[j], a[j2], c[j2], c[j]], pid))
    tip = b.v(Vector((0.0, FY0 - 0.18, -0.05)))
    for j in range(16):
        faces.append(b.f([rows[0][(j + 1) % 16], rows[0][j], tip], PAINT))
    faces.append(b.f(rows[-1], DARK))
    bmesh.ops.recalc_face_normals(b.bm, faces=faces)


def plate(b, t0, t1, s0, s1, lift, pid, decal=None):
    """A raised armour plate over the fuselage patch [t0,t1] x [s0,s1]: top surface lifted along the
    normals, side walls sunk into the skin. decal = (u0, u1, v0, v1, flip_u, flip_v) maps the patch
    into the decal atlas."""
    nt = max(2, math.ceil((t1 - t0) * FL / 0.45)) + 1
    tvals = [t0 + (t1 - t0) * i / (nt - 1) for i in range(nt)]
    svals = [s0] + [float(k) for k in range(math.floor(s0) + 1, math.ceil(s1)) if s0 < k < s1] + [s1]
    top, bot = [], []
    for t in tvals:
        rt, rb = [], []
        for s in svals:
            p, nrm, _, _ = hull_frame(t, s)
            rt.append(b.v(p + nrm * lift))
            rb.append(b.v(p - nrm * 0.02))
        top.append(rt)
        bot.append(rb)
    faces = b.grid(top, pid)
    # walls: top edge -> sunk edge, winding outward
    ring_top = top[0] + [r[-1] for r in top[1:]] + list(reversed(top[-1][:-1])) + [r[0] for r in reversed(top[1:-1])]
    ring_bot = bot[0] + [r[-1] for r in bot[1:]] + list(reversed(bot[-1][:-1])) + [r[0] for r in reversed(bot[1:-1])]
    m = len(ring_top)
    for i in range(m):
        i2 = (i + 1) % m
        faces.append(b.f([ring_top[i2], ring_top[i], ring_bot[i], ring_bot[i2]], pid))
    if decal:
        u0, u1, v0, v1, fu, fv = decal
        for fc in faces[: (nt - 1) * (len(svals) - 1)]:
            for lp in fc.loops:
                co = lp.vert.co
                # recover (t, s) of the top vertex from its index in the grid
                ti, si = _grid_index(top, lp.vert)
                uu = ti / (nt - 1)
                vv = (svals[si] - s0) / (s1 - s0)
                if fu:
                    uu = 1.0 - uu
                if fv:
                    vv = 1.0 - vv
                lp[b.duv].uv = (u0 + (u1 - u0) * uu, v0 + (v1 - v0) * vv)
    return faces


def _grid_index(rows, vert):
    for i, r in enumerate(rows):
        for j, vv in enumerate(r):
            if vv == vert:
                return i, j
    return 0, 0


# decal atlas rows (u0, u1, v0, v1) in the 2048 x 1024 atlas rendered by decal_atlas()
DECALS = {
    "name": (0.02, 0.98, 0.76, 0.98),
    "name_ko": (0.10, 0.90, 0.52, 0.74),
    "number": (0.02, 0.48, 0.27, 0.50),
    "big": (0.52, 0.98, 0.02, 0.50),
    "code": (0.02, 0.48, 0.02, 0.25),
}
DECAL_TEXT = {"name": "ARCADIA", "name_ko": "아르카디아", "number": "EL-01", "big": "01", "code": "EXO-LENS"}


def plates(b, rng):
    """Layered armour: plates of random length along each band of the section, mirrored port/starboard."""
    def band(s0, s1, ta, tb, lift=(0.035, 0.06), pid=PAINT, p_skip=0.28, lmin=1.1, lmax=2.6, gap=0.045):
        t = ta
        while t < tb - 0.01:
            ln = rng.uniform(lmin, lmax) / FL
            t1 = min(tb, t + ln)
            if tb - t1 < 0.5 / FL:
                t1 = tb
            if rng.random() > p_skip:
                lf = rng.uniform(*lift)
                g = gap / FL
                for (a, c) in ((s0, s1), (16.0 - s1, 16.0 - s0)):
                    if a == c:
                        continue
                    seglen = (hull_p((t + t1) * 0.5, a) - hull_p((t + t1) * 0.5, c)).length
                    gs = gap / max(seglen, 0.05) * (c - a)
                    plate(b, t + g, t1 - g, a + gs, c - gs, lf, pid)
            t = t1

    # top deck (across the centre line: one plate, not mirrored)
    def deck(ta, tb):
        t = ta
        while t < tb - 0.01:
            t1 = min(tb, t + rng.uniform(1.0, 2.0) / FL)
            if rng.random() > 0.2:
                plate(b, t + 0.045 / FL, t1 - 0.045 / FL, -0.93, 0.93, rng.uniform(0.03, 0.05), PAINT)
            t = t1
    deck(0.045, 0.155)
    deck(0.955, 0.995)
    band(1.04, 1.96, 0.03, 0.97)                                    # shoulder chamfer
    band(2.03, 2.97, 0.03, 0.125, p_skip=0.0)                       # upper side, nose
    band(2.03, 2.97, 0.64, 0.98)                                    # upper side, rear
    band(3.02, 3.98, 0.08, 0.96, lift=(0.03, 0.04), pid=NAVY, p_skip=0.0, lmin=2.0, lmax=3.4)   # strake stripe
    band(5.03, 5.97, 0.06, 0.96, lift=(0.06, 0.10), p_skip=0.1)    # lower side armour skirts
    band(6.03, 6.97, 0.06, 0.96, p_skip=0.4)                        # lower chamfer
    # belly across the centre line
    t = 0.05
    while t < 0.97:
        t1 = min(0.97, t + rng.uniform(1.2, 2.4) / FL)
        if rng.random() > 0.25:
            plate(b, t + 0.045 / FL, t1 - 0.045 / FL, 7.05, 8.95, rng.uniform(0.03, 0.05), PAINT)
        t = t1
    # name panel (one plate per side, carries the decal) and the dark window strip behind the windows
    tn0, tn1 = 0.13, 0.30
    plate(b, tn0, tn1, 2.06, 2.94, 0.045, PAINT, decal=(*DECALS["name"][:2], *DECALS["name"][2:], False, True))
    plate(b, tn0, tn1, 13.06, 13.94, 0.045, PAINT, decal=(*DECALS["name"][:2], *DECALS["name"][2:], True, False))
    for (a, c) in ((2.06, 2.94), (13.06, 13.94)):
        plate(b, 0.31, 0.63, a, c, 0.03, DARK)


WINDOW_T = (0.322, 0.618)
WINDOW_S = (2.30, 2.70)


def windows(b):
    """Window rows on the dark strip, both sides (separate emissive object)."""
    n = 22
    for side_s in (0.0, 1.0):
        for i in range(n):
            tc = WINDOW_T[0] + (WINDOW_T[1] - WINDOW_T[0]) * (i + 0.5) / n
            if i in (7, 14):
                continue    # bulkhead gaps
            dt = 0.085 / FL
            s0, s1 = WINDOW_S
            if side_s:
                s0, s1 = 16.0 - s1, 16.0 - s0
            corners = [(tc - dt, s0), (tc - dt, s1), (tc + dt, s1), (tc + dt, s0)]
            vs = []
            for (t, s) in corners:
                p, nrm, _, _ = hull_frame(t, s)
                vs.append(b.v(p + nrm * 0.036))
            fc = b.f(vs, 0)
            # outward: the grid convention (t, s) -> (t, s+1) -> (t+1, s+1) -> (t+1, s)
            p, nrm, _, _ = hull_frame(tc, (s0 + s1) * 0.5)
            fc.normal_update()
            if fc.normal.dot(nrm) < 0:
                fc.normal_flip()


def spine(b, rng):
    """Raised dorsal spine with vents, a sensor dome, a mast and conduits."""
    ys = [-5.3, -4.6, -3.7, 0.0, 4.0, 8.4, 9.0, 9.4]
    hs = [0.0, 0.30, 0.50, 0.52, 0.52, 0.50, 0.40, 0.28]
    rings = []
    for y, hh in zip(ys, hs):
        z0 = _ZT(t_of(y)) - 0.03
        bw, tw = 0.66, 0.42
        hh = max(hh, 0.02)
        rings.append([Vector((bw, y, z0)), Vector((bw - 0.07, y, z0 + 0.62 * hh)), Vector((tw, y, z0 + hh)),
                      Vector((-tw, y, z0 + hh)), Vector((-bw + 0.07, y, z0 + 0.62 * hh)), Vector((-bw, y, z0))])
    b.solid_loft(rings, PAINT)

    def top(y):
        t = t_of(y)
        return _ZT(t) - 0.03 + 0.52
    # vent rows
    for y0 in (-2.6, 2.2, 6.0):
        for i in range(7):
            y = y0 + i * 0.13
            b.box(frame_matrix((0.0, y, top(y) + 0.02), AX, AY, AZ, (0.56, 0.05, 0.06)), DARK)
        b.box(frame_matrix((0.0, y0 + 0.39, top(y0) + 0.004), AX, AY, AZ, (0.66, 1.05, 0.02)), BLACK)
    # sensor dome and its collar
    b.cone(frame_matrix((0.0, 0.6, top(0.6) + 0.04), AX, AY, AZ), 0.36, 0.36, 0.08, 16, DARK)
    dome = bmesh.ops.create_uvsphere(b.bm, u_segments=16, v_segments=8, radius=0.32,
                                     matrix=frame_matrix((0.0, 0.6, top(0.6) + 0.08), AX, AY, AZ, (1, 1, 0.7)))["verts"]
    b.tag(dome, METAL)
    # antenna mast with cross bars
    my = -0.9
    b.cone(frame_matrix((0.0, my, top(my) + 0.7), AX, AY, AZ), 0.035, 0.02, 1.4, 6, METAL)
    for k, zz in enumerate((0.55, 0.9, 1.2)):
        b.box(frame_matrix((0.0, my, top(my) + zz), AX, AY, AZ, (0.5 - 0.12 * k, 0.03, 0.03)), METAL)
    # dish
    b.cone(frame_matrix((0.0, 4.4, top(4.4) + 0.16), AX, AY, AZ), 0.05, 0.3, 0.18, 12, METAL, caps=True)
    # conduits along both sides of the spine
    for sx in (1, -1):
        for k, (zo, r) in enumerate(((0.16, 0.05), (0.30, 0.035))):
            y0, y1 = -3.2, 8.2
            yc = (y0 + y1) * 0.5
            z = _ZT(t_of(yc)) - 0.03 + zo
            b.cone(frame_matrix((sx * (0.66 + r * 0.6), yc, z), AX, AZ, -AY), r, r, y1 - y0, 8, DARK)
            for y in (y0 + 0.6, yc, y1 - 0.6):
                b.box(frame_matrix((sx * (0.66 + r * 0.6), y, z), AX, AY, AZ, (r * 2.8, 0.08, r * 2.8)), METAL)
    # random small boxes on the spine deck
    for i in range(18):
        y = rng.uniform(-3.3, 8.0)
        if any(abs(y - c) < 0.75 for c in (-2.2, 2.6, 6.4, 0.6, -0.9, 4.4)):
            continue
        sx = rng.choice((-1, 1)) * rng.uniform(0.0, 0.22)
        w, l, h = rng.uniform(0.08, 0.3), rng.uniform(0.1, 0.5), rng.uniform(0.04, 0.12)
        b.box(frame_matrix((sx, y, top(y) + h * 0.5), AX, AY, AZ, (w, l, h)), rng.choice((DARK, DARK, METAL, PAINT)))
    # glowing trim along the spine top edges
    for sx in (1, -1):
        b.box(frame_matrix((sx * 0.40, 2.8, top(2.8) - 0.005), AX, AY, AZ, (0.03, 11.6, 0.025)), GLOW)


def canopy(b_glass, b_hull):
    """Faceted cockpit glass on the nose deck, with a dark frame."""
    ys = [-8.6, -8.0, -7.3, -6.5, -5.7, -5.15]
    hs = [0.02, 0.22, 0.38, 0.47, 0.48, 0.46]
    bw, tw = 0.80, 0.42
    rings = []
    for y, hh in zip(ys, hs):
        z0 = _ZT(t_of(y)) - 0.04
        rings.append([Vector((bw, y, z0)), Vector((bw * 0.86, y, z0 + 0.62 * hh)), Vector((tw, y, z0 + hh)),
                      Vector((-tw, y, z0 + hh)), Vector((-bw * 0.86, y, z0 + 0.62 * hh)), Vector((-bw, y, z0))])
    b_glass.solid_loft(rings, 0)
    # frame: bars along the facet edges and across the ribs
    for k in (1, 2, 3, 4):
        pts = [r[k] for r in rings]
        for a, c in zip(pts, pts[1:]):
            mid = (a + c) * 0.5
            d = c - a
            b_hull.cone(_along(mid, d), 0.022, 0.022, d.length + 0.02, 6, DARK)
    for i in (2, 3, 4):
        r = rings[i]
        for a, c in zip(r[0:5], r[1:6]):
            mid = (a + c) * 0.5
            d = c - a
            b_hull.cone(_along(mid, d), 0.02, 0.02, d.length, 6, DARK)
    # rear bulkhead of the cockpit
    r = rings[-1]
    b_hull.box(frame_matrix((0.0, -5.08, (r[0].z + r[2].z) * 0.5), AX, AY, AZ, (1.7, 0.12, r[2].z - r[0].z + 0.06)), DARK)


def _along(mid, d):
    """Matrix placing a Z-axis primitive along direction d at mid."""
    z = d.normalized()
    x = (AY if abs(z.dot(AY)) < 0.9 else AX).cross(z).normalized()
    y = z.cross(x)
    return frame_matrix(mid, x, y, z)


# ------------------------------------------------------------------ engines
EX, EZ = 1.55, -0.05
NOZ0, NOZ1 = 10.70, 12.30


def engines(b, rng):
    for sx in (1, -1):
        cx = sx * EX
        # housing
        tube(b, cx, EZ, [5.6, 6.3, 7.4, 10.3, 10.72], [0.62, 0.88, 1.02, 1.02, 0.98], 16, PAINT, rot=math.pi / 16)
        # ribs
        for y in (8.05, 9.05, 10.05):
            tube(b, cx, EZ, [y - 0.06, y + 0.06], [1.07, 1.07], 16, DARK, rot=math.pi / 16)
        # nozzle bell: outer, lip, inner wall, back wall (one closed solid)
        segs = 28
        outer = [ring_pts(cx, y, EZ, r, segs) for y, r in ((NOZ0, 0.97), (11.4, 1.01), (NOZ1, 1.09))]
        inner = [ring_pts(cx, y, EZ, r, segs) for y, r in ((NOZ1, 0.97), (11.5, 0.88), (10.80, 0.80))]
        b.solid_loft(outer + inner, HEAT, cap0=True, cap1=True)
        # petals over the bell
        for k in range(12):
            a0 = math.tau * (k + 0.06) / 12
            a1 = math.tau * (k + 0.94) / 12
            rows = []
            for y, r in ((10.82, 1.0), (11.5, 1.04), (12.18, 1.10)):
                rows.append([Vector((cx + (r + 0.03) * math.cos(a), y, EZ + (r + 0.03) * math.sin(a))) for a in (a0, (a0 + a1) / 2, a1)])
            bot = [[Vector((cx + (r - 0.04) * math.cos(a), y, EZ + (r - 0.04) * math.sin(a))) for a in (a0, (a0 + a1) / 2, a1)]
                   for y, r in ((10.82, 1.0), (11.5, 1.04), (12.18, 1.10))]
            _shell(b, rows, bot, HEAT)
        # actuators between housing and bell
        for k in range(6):
            a = math.tau * (k + 0.5) / 6
            p = Vector((cx + 1.06 * math.cos(a), 10.55, EZ + 1.06 * math.sin(a)))
            b.cone(_along(p, AY), 0.045, 0.045, 0.6, 6, METAL)
        # conduits along the housing
        for a in (math.radians(58), math.radians(122)):
            aa = a if sx > 0 else math.pi - a
            p = Vector((cx + 1.04 * math.cos(aa), 8.7, EZ + 1.04 * math.sin(aa)))
            b.cone(_along(p, AY), 0.055, 0.055, 3.0, 8, DARK)
        # intake vents on the outboard side
        for i in range(6):
            y = 7.25 + i * 0.12
            p = Vector((cx + sx * 0.97, y, EZ + 0.1))
            b.box(frame_matrix(p, AX, AY, AZ, (0.08, 0.05, 0.5)), DARK)
        b.box(frame_matrix((cx + sx * 0.93, 7.55, EZ + 0.1), AX, AY, AZ, (0.06, 0.85, 0.62)), BLACK)
        # number decal panel on the outboard housing flank
        _decal_panel(b, Vector((cx + sx * 1.0, 9.55, EZ - 0.04)), AY if sx > 0 else -AY,
                     Vector((sx, 0, 0)), 0.85, 0.28, "number")
    # centre block between the engines, with a grille
    b.box(frame_matrix((0.0, 10.55, 0.15), AX, AY, AZ, (0.9, 0.5, 1.15)), DARK)
    for i in range(6):
        b.box(frame_matrix((0.0, 10.82, -0.25 + i * 0.16), AX, AY, AZ, (0.7, 0.05, 0.06)), METAL)
    b.box(frame_matrix((0.0, 10.79, 0.15), AX, AY, AZ, (0.74, 0.02, 1.0)), BLACK)


def _shell(b, top, bot, pid):
    """A thin raised panel: top grid + side walls down to bot grid (same shape)."""
    vt = [[b.v(p) for p in r] for r in top]
    vb = [[b.v(p) for p in r] for r in bot]
    faces = b.grid(vt, pid)
    faces += b.grid(vb, pid, flip=True)
    nr, nc = len(vt), len(vt[0])
    ring = [(0, c) for c in range(nc)] + [(r, nc - 1) for r in range(1, nr)] + \
           [(nr - 1, c) for c in range(nc - 2, -1, -1)] + [(r, 0) for r in range(nr - 2, 0, -1)]
    for i in range(len(ring)):
        a, c = ring[i], ring[(i + 1) % len(ring)]
        faces.append(b.f([vt[c[0]][c[1]], vt[a[0]][a[1]], vb[a[0]][a[1]], vb[c[0]][c[1]]], pid))
    bmesh.ops.recalc_face_normals(b.bm, faces=faces)
    return faces


def _decal_panel(b, centre, u_dir, n_dir, w, h, key, pid=NAVY, lift=0.02):
    """A thin flat panel (w x h) whose outer face carries a decal; u_dir = reading direction."""
    u = u_dir.normalized()
    n = n_dir.normalized()
    v = n.cross(u).normalized()
    top = [[centre + n * lift + u * (x * w * 0.5) + v * (y * h * 0.5) for x in (-1, 1)] for y in (-1, 1)]
    bot = [[p - n * (lift + 0.02) for p in r] for r in top]
    faces = _shell(b, top, bot, pid)
    u0, u1, v0, v1 = DECALS[key]
    for fc in faces:
        fc.normal_update()
        if fc.normal.dot(n) > 0.9:
            for lp in fc.loops:
                d = lp.vert.co - centre
                uu = d.dot(u) / w + 0.5
                vv = d.dot(v) / h + 0.5
                lp[b.duv].uv = (u0 + (u1 - u0) * uu, v0 + (v1 - v0) * vv)


# ------------------------------------------------------------------ wings and nacelles
NX, NZ, NR = 7.05, -0.30, 0.62
RINGS_Y = [3.8, 2.5, 1.2, -0.1, -1.4, -2.7]     # CoilRing_0 (rear) .. CoilRing_5 (front)
WING_X = (1.85, 6.55)


def wing_section(x):
    u = (x - WING_X[0]) / (WING_X[1] - WING_X[0])
    le = 0.6 + 4.0 * u
    te = 8.9 - 0.5 * u
    zc = -0.02 - 0.36 * u
    th = 0.38 - 0.20 * u
    c = te - le
    return le, te, zc, th, c


def wing_top(x, f):
    """Point on the wing's upper face at span x, chord fraction f (0 = front of the flat, 1 = rear)."""
    le, te, zc, th, c = wing_section(x)
    y0, y1 = le + 0.14 * c, te - 0.20 * c
    return Vector((x, y0 + (y1 - y0) * f, zc + th / 2))


def wings(b, rng):
    for sx in (1, -1):
        rings = []
        for i in range(6):
            x = WING_X[0] + (WING_X[1] - WING_X[0]) * i / 5
            le, te, zc, th, c = wing_section(x)
            pts = [(le, zc), (le + 0.14 * c, zc + th / 2), (te - 0.20 * c, zc + th / 2), (te, zc + 0.03),
                   (te - 0.20 * c, zc - th / 2), (le + 0.14 * c, zc - th / 2)]
            rings.append([Vector((sx * x, y, z)) for (y, z) in pts])
        b.solid_loft(rings, PAINT)
        # leading-edge armour strip
        lrows = []
        for i in range(6):
            x = WING_X[0] + 0.3 + (WING_X[1] - 0.3 - WING_X[0] - 0.3) * i / 5
            le, te, zc, th, c = wing_section(x)
            lrows.append([Vector((sx * x, le - 0.03, zc)), Vector((sx * x, le + 0.14 * c, zc + th / 2 + 0.02)),
                          Vector((sx * x, le + 0.14 * c, zc - th / 2 - 0.02))])
        b.solid_loft(lrows, DARK)
        # top plates: two-tone panels, the outer one carries the big number
        for (x0, x1, f0, f1, pid) in ((2.3, 3.6, 0.04, 0.22, NAVY), (3.7, 5.0, 0.04, 0.22, NAVY),
                                      (5.1, 6.25, 0.04, 0.22, NAVY),
                                      (2.3, 3.6, 0.27, 0.60, PAINT), (2.3, 3.6, 0.64, 0.96, PAINT),
                                      (3.7, 5.0, 0.27, 0.96, PAINT),
                                      (5.1, 6.25, 0.27, 0.96, PAINT)):
            top = [[wing_top(x, f) + AZ * 0.03 for x in (x0, (x0 + x1) / 2, x1)] for f in (f0, (f0 + f1) / 2, f1)]
            bot = [[p - AZ * 0.05 for p in r] for r in top]
            top = [[Vector((p.x * sx, p.y, p.z)) for p in r] for r in top]
            bot = [[Vector((p.x * sx, p.y, p.z)) for p in r] for r in bot]
            faces = _shell(b, top, bot, pid)
            if x0 == 5.1 and f0 > 0.2:
                u0, u1, v0, v1 = DECALS["big"]
                for fc in faces:
                    fc.normal_update()
                    if fc.normal.z > 0.9:
                        for lp in fc.loops:
                            co = lp.vert.co
                            # read from above, nose up: u along -Y... the number faces outward-forward
                            uu = (abs(co.x) - x0) / (x1 - x0)
                            vv = 1.0 - (co.y - wing_top(abs(co.x), f0).y) / (wing_top(abs(co.x), f1).y - wing_top(abs(co.x), f0).y)
                            if sx > 0:
                                uu = 1.0 - uu
                            # rotate the glyphs: they read along the span, top toward the nose
                            lp[b.duv].uv = (u0 + (u1 - u0) * uu, v0 + (v1 - v0) * vv)
        # flap hinge line and actuators under the trailing edge
        for x in (2.8, 4.2, 5.6):
            le, te, zc, th, c = wing_section(x)
            b.box(frame_matrix((sx * x, te - 0.35, zc - th / 2 - 0.05), AX, AY, AZ, (0.14, 0.7, 0.1)), DARK)
        # under-wing sensor pod on a short pylon
        px = 4.3
        le, te, zc, th, c = wing_section(px)
        pz = zc - th / 2 - 0.42
        b.box(frame_matrix((sx * px, (le + te) / 2 + 0.4, zc - th / 2 - 0.15), AX, AY, AZ, (0.1, 1.6, 0.36)), DARK)
        tube(b, sx * px, pz, [le + 0.3, le + 0.9, te - 1.2, te - 0.6], [0.06, 0.24, 0.24, 0.12], 10, PAINT)
        b.cone(_along(Vector((sx * px, le + 0.25, pz)), -AY), 0.07, 0.05, 0.12, 8, BLACK)
        tube(b, sx * px, pz, [te - 2.2, te - 2.05], [0.26, 0.26], 10, AMBER)
        # amber tip stripe near the nacelle
        x = 6.35
        le, te, zc, th, c = wing_section(x)
        b.box(frame_matrix((sx * x, (le + te) / 2, zc), AX, AY, AZ, (0.18, c * 0.82, th + 0.05)), AMBER)
        # nacelle junction fairing
        b.solid_loft([[Vector((sx * xx, y, z)) for (xx, z) in ((6.15, -0.52), (6.15, -0.20), (6.75, -0.02), (6.75, -0.62))]
                      for y in (4.3, 5.0, 8.4, 9.0)], PAINT)
        nacelle(b, sx, rng)


def nacelle(b, sx, rng):
    cx = sx * NX
    rot = math.pi / 8
    seg = 8
    # nose cone and antenna
    tube(b, cx, NZ, [-4.75, -4.3, -3.75, -3.42], [0.08, 0.36, 0.56, NR], seg, NAVY, rot=rot)
    b.cone(_along(Vector((cx, -5.1, NZ)), AY), 0.022, 0.022, 0.75, 6, METAL)
    b.cone(_along(Vector((cx, -4.62, NZ)), AY), 0.14, 0.14, 0.12, 8, DARK)
    # armour segments between the coil gaps, with collars
    gaps = sorted(RINGS_Y)
    edges = [-3.42]
    for g in gaps:
        edges += [g - 0.24, g + 0.24]
    edges.append(8.8)
    for a, c in zip(edges[0::2], edges[1::2]):
        ch = min(0.07, (c - a) * 0.2)
        tube(b, cx, NZ, [a, a + ch, c - ch, c], [NR - 0.05, NR, NR, NR - 0.05], seg, NAVY, rot=rot)
        for y in (a, c):
            if -3.4 < y < 8.7:
                tube(b, cx, NZ, [y - 0.04, y + 0.04], [NR + 0.05, NR + 0.05], seg, DARK, rot=rot)
        # longitudinal armour ribs on the top and outboard
        if c - a > 0.6:
            for ang in (math.pi / 2, 0.0 if sx > 0 else math.pi):
                p = Vector((cx + (NR + 0.01) * math.cos(ang), (a + c) / 2, NZ + (NR + 0.01) * math.sin(ang)))
                b.box(frame_matrix(p, AX, AY, AZ, (0.1 if ang != math.pi / 2 else 0.18, c - a - 0.24,
                                                   0.1 if ang == math.pi / 2 else 0.18)), PAINT)
    # core visible through the gaps
    tube(b, cx, NZ, [-3.4, 8.8], [0.45, 0.45], seg, BLACK, rot=rot)
    # clamps across every coil gap
    for g in gaps:
        for k in range(4):
            a = math.pi / 4 + k * math.pi / 2
            p = Vector((cx + 0.60 * math.cos(a), g, NZ + 0.60 * math.sin(a)))
            n = Vector((math.cos(a), 0, math.sin(a)))
            b.box(frame_matrix(p, n.cross(AY), AY, n, (0.09, 0.56, 0.1)), DARK)
    # rear taper and exhaust grille
    tube(b, cx, NZ, [8.8, 9.5, 9.75], [NR, 0.50, 0.40], seg, NAVY, rot=rot)
    b.cone(_along(Vector((cx, 9.8, NZ)), AY), 0.34, 0.34, 0.06, 12, HEAT)
    # vertical fin on top
    fin = []
    for y0, y1, z, w in ((6.0, 9.0, NZ + NR - 0.05, 0.08), (7.6, 9.3, NZ + NR + 0.55, 0.06), (8.5, 9.5, NZ + NR + 0.95, 0.04)):
        fin.append([Vector((cx + w, y0, z)), Vector((cx + w, y1, z)), Vector((cx - w, y1, z)), Vector((cx - w, y0, z))])
    b.solid_loft(fin, NAVY)
    # navigation light housing on the outboard flank
    b.box(frame_matrix((cx + sx * (NR + 0.02), -3.0, NZ), AX, AY, AZ, (0.08, 0.3, 0.2)), DARK)
    # amber hazard collar behind the nose cone
    tube(b, cx, NZ, [-3.40, -3.18], [NR + 0.012, NR + 0.012], seg, AMBER, rot=rot)


# ------------------------------------------------------------------ fins, belly, thrusters
def tail_fins(b):
    for sx in (1, -1):
        cant = math.radians(16) * sx
        rot = Matrix.Rotation(cant, 3, "Y")
        base = Vector((sx * EX, 0, EZ + 0.95))
        prof = [(7.4, 10.5, 0.0, 0.11), (8.9, 10.75, 0.9, 0.08), (9.75, 10.95, 1.55, 0.05)]
        rings = []
        for y0, y1, h, w in prof:
            loc = [(w, y0), (w, y1), (-w, y1), (-w, y0)]
            ring = []
            for (dx, y) in loc:
                p = Vector((dx, 0, h))
                p = rot @ p
                ring.append(Vector((base.x + p.x, y, base.z + p.z)))
            rings.append(ring)
        b.solid_loft(rings, NAVY)
        # decal panel on the outboard face of the fin
        nrm = rot @ Vector((sx, 0, 0))
        mid = rot @ Vector((0.0, 0, 0.62))
        _decal_panel(b, Vector((base.x + mid.x, 9.65, base.z + mid.z)) + nrm * 0.085, AY if sx > 0 else -AY,
                     nrm, 1.05, 0.30, "code", pid=NAVY, lift=0.01)


def belly(b, rng):
    # keel fin
    rings = []
    for y0, y1, d, w in ((5.6, 10.1, 0.0, 0.10), (7.6, 10.2, 0.32, 0.07), (8.9, 10.25, 0.55, 0.04)):
        z = _ZB(t_of((y0 + y1) / 2)) + 0.02 - d
        rings.append([Vector((w, y0, z)), Vector((w, y1, z)), Vector((-w, y1, z)), Vector((-w, y0, z))])
    b.solid_loft(rings, NAVY)
    # sensor blister under the nose
    y = -9.3
    z = _ZB(t_of(y))
    b.cone(frame_matrix((0, y, z - 0.03), AX, AY, AZ), 0.32, 0.32, 0.06, 16, DARK)
    v = bmesh.ops.create_uvsphere(b.bm, u_segments=16, v_segments=8, radius=0.27,
                                  matrix=frame_matrix((0, y, z - 0.05), AX, AY, AZ, (1, 1, 0.75)))["verts"]
    b.tag(v, BLACK)
    # landing-gear doors (shallow raised panels with hinges)
    for sx in (1, -1):
        for (y0, y1) in ((-6.0, -3.8), (2.0, 5.2)):
            yc = (y0 + y1) / 2
            z = _ZB(t_of(yc))
            b.box(frame_matrix((sx * 0.95, yc, z - 0.02), AX, AY, AZ, (0.75, y1 - y0, 0.05)), DARK)
            for y in (y0 + 0.3, y1 - 0.3):
                b.box(frame_matrix((sx * 1.36, y, z - 0.03), AX, AY, AZ, (0.06, 0.2, 0.07)), METAL)


THRUSTERS = {}   # name -> (exit position, pod centre)


def thrusters(b):
    """Four RCS pods: two on the nose flanks, two on the wing roots; forward nozzles brake the ship."""
    t = t_of(-7.0)
    p4, n4, _, _ = hull_frame(t, 4.0)
    spots = {
        "Thruster_FL": Vector((p4.x + 0.15, -7.0, p4.z)),
        "Thruster_FR": Vector((-p4.x - 0.15, -7.0, p4.z)),
    }
    for sx, nm in ((1, "Thruster_RL"), (-1, "Thruster_RR")):
        w = wing_top(3.1, 0.3)
        spots[nm] = Vector((sx * 3.1, w.y, w.z + 0.2))
    for nm, c in spots.items():
        sx = 1 if c.x > 0 else -1
        b.box(frame_matrix(c, AX, AY, AZ, (0.34, 0.62, 0.38)), AMBER)
        b.box(frame_matrix(c + Vector((0, 0.05, 0.2)), AX, AY, AZ, (0.24, 0.42, 0.04)), DARK)
        # forward bell (open toward -Y) and side / down bells
        exit_p = c + Vector((0, -0.31 - 0.15, 0))
        b.cone(_along(c + Vector((0, -0.31 - 0.075, 0)), -AY), 0.065, 0.11, 0.15, 10, HEAT, caps=False)
        b.cone(_along(c + Vector((sx * 0.17 + sx * 0.05, 0.1, 0)), Vector((sx, 0, 0))), 0.05, 0.08, 0.1, 8, HEAT, caps=False)
        b.cone(_along(c + Vector((0, 0.1, -0.19 - 0.05)), -AZ), 0.05, 0.08, 0.1, 8, HEAT, caps=False)
        THRUSTERS[nm] = (exit_p, c)


def hull_greebles(b, rng):
    """Side and rear details: hatches, sensor boxes, vents and conduits in the undercut."""
    # conduits in the undercut band, both sides
    for sx in (1, -1):
        for k, (s, r) in enumerate(((4.35, 0.055), (4.7, 0.04))):
            ta, tb = 0.20, 0.54
            pts = []
            for i in range(9):
                t = ta + (tb - ta) * i / 8
                s2 = s if sx > 0 else 16.0 - s
                p, n, _, _ = hull_frame(t, s2)
                pts.append(p + n * (r + 0.005))
            for a, c in zip(pts, pts[1:]):
                d = c - a
                b.cone(_along((a + c) * 0.5, d), r, r, d.length + 0.01, 8, METAL if k else DARK)
            for p in pts[1:-1:2]:
                b.box(frame_matrix(p, AX, AY, AZ, (r * 3, 0.09, r * 3)), DARK)
    # radiator banks on the rear shoulders: rows of thin fins in a frame
    for (ta, tb) in ((0.555, 0.655), (0.68, 0.80)):
        for s_c in (1.5, 14.5):
            pc, nc, tc_, bc = hull_frame((ta + tb) / 2, s_c)
            ln = (tb - ta) * FL
            b.box(frame_matrix(pc + nc * 0.05, tc_, bc, nc, (ln + 0.1, 0.62, 0.035)), DARK)
            k = int(ln / 0.11)
            for i in range(k):
                t = ta + (tb - ta) * (i + 0.5) / k
                p, n, tan, bit = hull_frame(t, s_c)
                b.box(frame_matrix(p + n * 0.13, tan, bit, n, (0.03, 0.52, 0.16)), METAL)
            for sgn in (-1, 1):
                b.box(frame_matrix(pc + nc * 0.13 + bc * (0.31 * sgn), tc_, bc, nc, (ln + 0.1, 0.04, 0.18)), DARK)
    # equipment boxes, hatches and lights over the rear quarter
    for i in range(16):
        t = rng.uniform(0.82, 0.95)
        s = rng.uniform(1.15, 2.85)
        for s2 in (s, 16.0 - s):
            p, n, tan, bit = hull_frame(t, s2)
            w, l, h = rng.uniform(0.12, 0.34), rng.uniform(0.15, 0.6), rng.uniform(0.05, 0.14)
            b.box(frame_matrix(p + n * (h * 0.5 + 0.03), tan, bit, n, (l, w, h)), (DARK, METAL, PAINT, DARK)[i % 4])
    # access hatches along the upper flanks (dark frames with a handle)
    for t in (0.66, 0.72, 0.78):
        for s2 in (2.5, 13.5):
            p, n, tan, bit = hull_frame(t, s2)
            b.box(frame_matrix(p + n * 0.055, tan, bit, n, (0.6, 0.42, 0.03)), DARK)
            b.box(frame_matrix(p + n * 0.075 + tan * 0.18, tan, bit, n, (0.05, 0.2, 0.03)), METAL)
    # vents on the nose shoulders (glowing slots)
    for s2 in (1.5, 14.5):
        for i in range(5):
            t = 0.205 + i * 0.012
            p, n, tan, bit = hull_frame(t, s2)
            b.box(frame_matrix(p + n * 0.05, tan, bit, n, (0.1, 0.45, 0.04)), DARK)
            b.box(frame_matrix(p + n * 0.035, tan, bit, n, (0.06, 0.38, 0.02)), GLOW)
    # glowing trim along the strake stripe
    for s2 in (3.5, 12.5):
        for (ta, tb) in ((0.33, 0.62), (0.66, 0.94)):
            pts = []
            for i in range(7):
                t = ta + (tb - ta) * i / 6
                p, n, _, _ = hull_frame(t, s2)
                pts.append(p + n * 0.045)
            for a, c in zip(pts, pts[1:]):
                d = c - a
                b.box(_along((a + c) * 0.5, d) @ Matrix.Diagonal((0.025, 0.025, d.length + 0.005, 1)), GLOW)


# ------------------------------------------------------------------ separate glowing parts
def coil_rings(mat):
    objs = []
    for i, y in enumerate(RINGS_Y):
        b = Builder()
        for sx in (1, -1):
            cx = sx * NX
            outer = [ring_pts(cx, yy, NZ, 0.585, 16, math.pi / 16) for yy in (y - 0.17, y + 0.17)]
            inner = [ring_pts(cx, yy, NZ, 0.47, 16, math.pi / 16) for yy in (y + 0.17, y - 0.17)]
            b.solid_loft(outer + inner, 0, cap0=False, cap1=False)
            # close the band: connect inner back to outer
            ring_faces = []
            vs = [v for v in b.bm.verts]
            # the four rows are the last 64 verts: outer0, outer1, inner1, inner0
            rows = [vs[-64:-48], vs[-48:-32], vs[-32:-16], vs[-16:]]
            for c in range(16):
                c2 = (c + 1) % 16
                ring_faces.append(b.f([rows[3][c], rows[3][c2], rows[0][c2], rows[0][c]], 0))
            bmesh.ops.recalc_face_normals(b.bm, faces=list(b.bm.faces))
            # raised windings (8 per band)
            for k in range(8):
                a = math.tau * (k + 0.5) / 8 + math.pi / 16
                p = Vector((cx + 0.595 * math.cos(a), y, NZ + 0.595 * math.sin(a)))
                n = Vector((math.cos(a), 0, math.sin(a)))
                b.box(frame_matrix(p, n.cross(AY), AY, n, (0.14, 0.30, 0.03)), 0)
        o = b.obj(f"CoilRing_{i}", [mat], location=(0.0, y, NZ))
        objs.append(o)
    return objs


def engine_glows(mat):
    out = []
    for nm, sx in (("Engine_L", 1), ("Engine_R", -1)):
        b = Builder()
        cx = sx * EX
        y = 10.84
        # glowing back plate, a ring of injector cells and a central spike, all facing aft (+Y)
        disc = bmesh.ops.create_circle(b.bm, cap_ends=True, segments=28, radius=0.79,
                                       matrix=frame_matrix((cx, y, EZ), AX, -AZ, AY))["verts"]
        b.tag(disc, 0)
        b.cone(frame_matrix((cx, y + 0.45, EZ), AX, -AZ, AY), 0.34, 0.0, 0.9, 16, 0)
        for k in range(10):
            a = math.tau * k / 10
            p = Vector((cx + 0.56 * math.cos(a), y + 0.04, EZ + 0.56 * math.sin(a)))
            b.cone(frame_matrix(p, AX, -AZ, AY), 0.09, 0.06, 0.08, 8, 0)
        out.append(b.obj(nm, [mat], location=(cx, y + 0.1, EZ)))
    return out


def thruster_glows(mat):
    out = []
    for nm, (exit_p, c) in THRUSTERS.items():
        b = Builder()
        throat = c + Vector((0, -0.31, 0))
        v = bmesh.ops.create_circle(b.bm, cap_ends=True, segments=10, radius=0.062,
                                    matrix=frame_matrix(throat + Vector((0, -0.01, 0)), AX, -AZ, -AY))["verts"]
        b.tag(v, 0)
        out.append(b.obj(nm, [mat], location=tuple(exit_p)))
    return out


def nav_lights(b_hull, mats):
    spots = {
        "NavLight_Port": (Vector((NX + NR + 0.07, -3.0, NZ)), "red"),
        "NavLight_Starboard": (Vector((-NX - NR - 0.07, -3.0, NZ)), "green"),
        "NavLight_StrobeBelly": (Vector((0.0, 0.8, _ZB(t_of(0.8)) - 0.08)), "white"),
        "NavLight_StrobeTail": (Vector((0.0, 10.86, 0.62)), "white"),
    }
    for sx, nm in ((1, "NavLight_StrobeFinL"), (-1, "NavLight_StrobeFinR")):
        cant = math.radians(16) * sx
        p = Matrix.Rotation(cant, 3, "Y") @ Vector((0, 0, 1.6))
        spots[nm] = (Vector((sx * EX + p.x, 10.5, EZ + 0.95 + p.z)), "white")
    out = []
    for nm, (p, col) in spots.items():
        b = Builder()
        b.ico(Matrix.Translation(p), 0.085, 2, 0)
        out.append(b.obj(nm, [mats[col]], location=tuple(p)))
        b_hull.cone(Matrix.Translation(p - Vector((0, 0, 0.0))), 0.06, 0.06, 0.05, 8, DARK)
    return out


# ------------------------------------------------------------------ materials
def pbr(name, col, rough, metal, emit=None, strength=1.0):
    m = C.material(name, col, rough=rough, metal=metal, emit=emit, emit_strength=strength)
    return m


def decal_atlas():
    """Render the decal glyphs (white on transparent) into a 2048 x 1024 atlas with Cycles."""
    TMP.mkdir(parents=True, exist_ok=True)
    path = TMP / "decals.png"
    sc = bpy.context.scene
    sc.render.engine = "CYCLES"
    sc.cycles.device = "CPU"
    sc.cycles.samples = 8 if FAST else 24
    sc.render.resolution_x, sc.render.resolution_y = 2048, 1024
    sc.render.resolution_percentage = 100
    sc.render.film_transparent = True
    sc.view_settings.view_transform = "Standard"
    font = bpy.data.fonts.load(str(FONT))
    mat = bpy.data.materials.new("decal_white")
    k = NodeKit(mat)
    em = k.new("ShaderNodeEmission")
    em.inputs["Strength"].default_value = 1.0
    out = k.new("ShaderNodeOutputMaterial")
    k.link(em.outputs[0], out.inputs["Surface"])
    W, H = 2.0, 1.0
    helpers = []
    for key, (u0, u1, v0, v1) in DECALS.items():
        cu = bpy.data.curves.new("d_" + key, "FONT")
        cu.body = DECAL_TEXT[key]
        cu.font = font
        cu.align_x = "CENTER"
        cu.align_y = "CENTER"
        cu.materials.append(mat)
        o = bpy.data.objects.new("d_" + key, cu)
        sc.collection.objects.link(o)
        bpy.context.view_layer.update()
        w, h = o.dimensions.x, o.dimensions.y
        bw, bh = (u1 - u0) * W * 0.94, (v1 - v0) * H * 0.80
        s = min(bw / max(w, 1e-3), bh / max(h, 1e-3))
        o.scale = (s, s, s)
        o.location = ((u0 + u1) / 2 * W, (v0 + v1) / 2 * H, 0)
        helpers.append(o)
    cam_d = bpy.data.cameras.new("decal_cam")
    cam_d.type = "ORTHO"
    cam_d.ortho_scale = W
    cam = bpy.data.objects.new("decal_cam", cam_d)
    cam.location = (W / 2, H / 2, 5)
    sc.collection.objects.link(cam)
    sc.camera = cam
    sc.render.filepath = str(path)
    sc.render.image_settings.file_format = "PNG"
    sc.render.image_settings.color_mode = "RGBA"
    bpy.ops.render.render(write_still=True)
    for o in helpers + [cam]:
        bpy.data.objects.remove(o, do_unlink=True)
    sc.camera = None
    img = bpy.data.images.load(str(path))
    img.colorspace_settings.name = "Non-Color"
    return img


class NodeKit:
    """Small helper for building shader node trees in code."""

    def __init__(self, mat):
        mat.use_nodes = True
        self.nt = mat.node_tree
        for n in list(self.nt.nodes):
            self.nt.nodes.remove(n)

    def new(self, kind, **props):
        n = self.nt.nodes.new(kind)
        for k, v in props.items():
            setattr(n, k, v)
        return n

    def link(self, a, b):
        self.nt.links.new(a, b)

    def _in(self, sock, val):
        if isinstance(val, (int, float)):
            sock.default_value = val
        elif isinstance(val, tuple):
            if len(val) == 3 and len(sock.default_value) == 4:
                val = (*val, 1.0)
            sock.default_value = val
        else:
            self.link(val, sock)

    def math(self, op, a, b=0.0, c=None, clamp=False):
        n = self.new("ShaderNodeMath", operation=op, use_clamp=clamp)
        self._in(n.inputs[0], a)
        self._in(n.inputs[1], b)
        if c is not None:
            self._in(n.inputs[2], c)
        return n.outputs[0]

    def vmath(self, op, a, b=(0.0, 0.0, 0.0)):
        n = self.new("ShaderNodeVectorMath", operation=op)
        self._in(n.inputs[0], a)
        self._in(n.inputs[1], b)
        return n.outputs[0] if op not in ("DOT_PRODUCT", "LENGTH") else n.outputs["Value"]

    @staticmethod
    def sock(socks, ident):
        return next(s for s in socks if s.identifier == ident)

    def mix(self, fac, a, b, blend="MIX"):
        n = self.new("ShaderNodeMix", data_type="RGBA", blend_type=blend)
        self._in(self.sock(n.inputs, "Factor_Float"), fac)
        self._in(self.sock(n.inputs, "A_Color"), a)
        self._in(self.sock(n.inputs, "B_Color"), b)
        return self.sock(n.outputs, "Result_Color")

    def smooth(self, e0, e1, x):
        n = self.new("ShaderNodeMapRange", interpolation_type="SMOOTHSTEP")
        self._in(n.inputs["Value"], x)
        n.inputs["From Min"].default_value = e0
        n.inputs["From Max"].default_value = e1
        return n.outputs[0]

    def ramp(self, x, stops, constant=False):
        n = self.new("ShaderNodeValToRGB")
        cr = n.color_ramp
        cr.interpolation = "CONSTANT" if constant else "LINEAR"

        def rgba(c):
            return (*c, 1.0) if len(c) == 3 else c
        els = cr.elements
        els[1].position, els[1].color = stops[-1][0], rgba(stops[-1][1])
        els[0].position, els[0].color = stops[0][0], rgba(stops[0][1])
        for pos, col in stops[1:-1]:
            e = els.new(pos)
            e.color = rgba(col)
        self._in(n.inputs[0], x)
        return n.outputs[0]

    def sep(self, v):
        n = self.new("ShaderNodeSeparateXYZ")
        self._in(n.inputs[0], v)
        return n.outputs

    def comb(self, x, y, z):
        n = self.new("ShaderNodeCombineXYZ")
        self._in(n.inputs[0], x)
        self._in(n.inputs[1], y)
        self._in(n.inputs[2], z)
        return n.outputs[0]

    def combc(self, r, g, b):
        n = self.new("ShaderNodeCombineColor")
        self._in(n.inputs[0], r)
        self._in(n.inputs[1], g)
        self._in(n.inputs[2], b)
        return n.outputs[0]


# part table: albedo (linear), roughness, metallic
PART_LOOK = {
    PAINT: ((0.46, 0.455, 0.44), 0.48, 0.08),
    DARK: ((0.085, 0.090, 0.100), 0.40, 0.65),
    NAVY: ((0.010, 0.030, 0.075), 0.38, 0.25),
    HEAT: ((0.36, 0.37, 0.40), 0.30, 1.00),
    AMBER: ((0.72, 0.33, 0.035), 0.50, 0.10),
    GLOW: ((0.55, 0.88, 1.00), 0.30, 0.00),
    BLACK: ((0.010, 0.011, 0.014), 0.70, 0.30),
    METAL: ((0.50, 0.51, 0.54), 0.24, 1.00),
}


def bake_material(ao_img, decal_img):
    """The procedural look the bakes capture. Returns (material, outputs dict)."""
    m = bpy.data.materials.new("HullBake")
    k = NodeKit(m)
    tc = k.new("ShaderNodeTexCoord")
    obj = tc.outputs["Object"]
    pid_attr = k.new("ShaderNodeAttribute", attribute_type="GEOMETRY", attribute_name="pid")
    pid = pid_attr.outputs["Fac"]
    px = k.math("DIVIDE", k.math("ADD", pid, 0.5), float(NPART))
    stops = [(i / NPART, PART_LOOK[i][0]) for i in range(NPART)]
    base = k.ramp(px, stops, constant=True)
    rm = k.ramp(px, [(i / NPART, (PART_LOOK[i][1], PART_LOOK[i][2], 0.0)) for i in range(NPART)], constant=True)
    rms = k.new("ShaderNodeSeparateColor")
    k.link(rm, rms.inputs[0])
    rough0, metal0 = rms.outputs[0], rms.outputs[1]

    def is_part(i):
        return k.math("COMPARE", pid, float(i), 0.1)
    painted = k.math("MAXIMUM", is_part(PAINT), is_part(NAVY))
    # panel lines: Chebychev Voronoi cells, stretched along the hull (+Y), two scales
    def panels(scale, stretch_y, seed):
        v = k.vmath("MULTIPLY", obj, (scale, scale * stretch_y, scale))
        v = k.vmath("ADD", v, (seed, seed * 1.7, seed * 0.3))
        f1 = k.new("ShaderNodeTexVoronoi", voronoi_dimensions="3D", feature="F1", distance="CHEBYCHEV")
        f2 = k.new("ShaderNodeTexVoronoi", voronoi_dimensions="3D", feature="F2", distance="CHEBYCHEV")
        for n in (f1, f2):
            k.link(v, n.inputs["Vector"])
            n.inputs["Randomness"].default_value = 0.85
        edge = k.math("SUBTRACT", f2.outputs["Distance"], f1.outputs["Distance"])
        return edge, f1.outputs["Color"]
    e1, cell = panels(0.95, 0.42, 3.3)
    e2, _ = panels(2.6, 0.55, 11.7)
    line1 = k.math("SUBTRACT", 1.0, k.smooth(0.010, 0.030, e1))
    line2 = k.math("MULTIPLY", k.math("SUBTRACT", 1.0, k.smooth(0.012, 0.035, e2)), 0.55)
    line = k.math("MULTIPLY", k.math("MAXIMUM", line1, line2), painted)
    cellv = k.sep(cell)[0]
    # weathering: blotches, streaks along the flow (+Y), fine scratches
    nz = k.new("ShaderNodeTexNoise", noise_dimensions="3D")
    k.link(k.vmath("MULTIPLY", obj, (0.7, 0.45, 0.7)), nz.inputs["Vector"])
    nz.inputs["Detail"].default_value = 5.0
    blot = k.smooth(0.5, 0.8, nz.outputs["Fac"])
    st = k.new("ShaderNodeTexNoise", noise_dimensions="3D")
    k.link(k.vmath("MULTIPLY", obj, (9.0, 0.25, 9.0)), st.inputs["Vector"])
    st.inputs["Detail"].default_value = 3.0
    streak = k.smooth(0.5, 0.8, st.outputs["Fac"])
    # fine scratches on the paint (no curvature mask: low-poly vertices read as all corners)
    sc = k.new("ShaderNodeTexNoise", noise_dimensions="3D")
    k.link(k.vmath("MULTIPLY", obj, (14.0, 3.0, 14.0)), sc.inputs["Vector"])
    sc.inputs["Detail"].default_value = 2.0
    wear = k.math("MULTIPLY", k.smooth(0.72, 0.78, sc.outputs["Fac"]), k.math("MULTIPLY", painted, 0.35))
    # hazard stripes on amber parts
    sx = k.sep(obj)
    diag = k.math("ADD", k.math("ADD", sx[0], sx[1]), sx[2])
    stripe = k.math("GREATER_THAN", k.math("FRACT", k.math("MULTIPLY", diag, 3.2)), 0.5)
    amber = is_part(AMBER)
    col = k.mix(k.math("MULTIPLY", stripe, amber), base, (0.02, 0.02, 0.022))
    # heat tint on the nozzles toward the exit
    heat = k.math("MULTIPLY", is_part(HEAT), k.smooth(10.6, 12.3, sx[1]))
    heat_col = k.ramp(k.smooth(10.6, 12.3, sx[1]), [(0.0, (0.42, 0.43, 0.46)), (0.45, (0.22, 0.20, 0.36)),
                                                    (0.8, (0.40, 0.28, 0.14)), (1.0, (0.20, 0.19, 0.22))])
    col = k.mix(k.math("MULTIPLY", is_part(HEAT), 0.85), col, heat_col)
    # per-panel tone, grime, streaks
    tone = k.math("ADD", 0.95, k.math("MULTIPLY", cellv, 0.08))
    col = k.mix(1.0, col, k.combc(tone, tone, tone), blend="MULTIPLY")
    grime = k.math("MINIMUM", 1.0, k.math("ADD", k.math("MULTIPLY", blot, 0.10), k.math("MULTIPLY", streak, 0.10)))
    col = k.mix(k.math("MULTIPLY", grime, painted), col, (0.16, 0.16, 0.17))
    col = k.mix(line, col, (0.05, 0.055, 0.06))
    col = k.mix(wear, col, (0.62, 0.63, 0.65))
    # decals: dark navy on light paint, off-white on dark paint
    duv = k.new("ShaderNodeUVMap", uv_map="decal_uv")
    dt = k.new("ShaderNodeTexImage", extension="CLIP", interpolation="Cubic")
    dt.image = decal_img
    k.link(duv.outputs[0], dt.inputs[0])
    dmask = dt.outputs["Alpha"]
    inside = k.math("GREATER_THAN", k.sep(duv.outputs[0])[0], -0.5)
    dmask = k.math("MULTIPLY", dmask, inside)
    dcol = k.mix(is_part(PAINT), (0.78, 0.80, 0.82), (0.025, 0.06, 0.12))
    col = k.mix(dmask, col, dcol)
    # ambient occlusion
    aot = k.new("ShaderNodeTexImage")
    aot.image = ao_img
    ao = k.sep(aot.outputs["Color"])[0]
    ao_soft = k.math("ADD", 0.35, k.math("MULTIPLY", ao, 0.65))
    albedo = k.mix(1.0, col, k.combc(ao_soft, ao_soft, ao_soft), blend="MULTIPLY")
    # roughness / metallic
    rough = k.math("ADD", rough0, k.math("MULTIPLY", k.math("SUBTRACT", cellv, 0.5), 0.10))
    rough = k.math("ADD", rough, k.math("MULTIPLY", grime, 0.18))
    rough = k.math("ADD", rough, k.math("MULTIPLY", line, 0.25))
    rough = k.math("MULTIPLY", k.math("ADD", rough, k.math("MULTIPLY", wear, -0.2)), 1.0, clamp=True)
    metal = k.math("MAXIMUM", metal0, k.math("MULTIPLY", wear, 0.9))
    metal = k.math("MULTIPLY", metal, k.math("SUBTRACT", 1.0, k.math("MULTIPLY", dmask, 0.8)))
    orm = k.combc(ao, rough, metal)
    # emission: glow trim
    glow = is_part(GLOW)
    emis = k.combc(k.math("MULTIPLY", glow, 0.45), k.math("MULTIPLY", glow, 0.90), k.math("MULTIPLY", glow, 1.0))
    # bump: grooves along the panel lines, fine noise on paint
    fn = k.new("ShaderNodeTexNoise", noise_dimensions="3D")
    k.link(k.vmath("MULTIPLY", obj, (30.0, 30.0, 30.0)), fn.inputs["Vector"])
    height = k.math("ADD", k.math("MULTIPLY", line, -1.0), k.math("MULTIPLY", k.math("MULTIPLY", fn.outputs["Fac"], 0.06), painted))
    bump = k.new("ShaderNodeBump")
    bump.inputs["Strength"].default_value = 1.0
    bump.inputs["Distance"].default_value = 0.006
    k.link(height, bump.inputs["Height"])
    bsdf = k.new("ShaderNodeBsdfPrincipled")
    k.link(bump.outputs[0], bsdf.inputs["Normal"])
    em = k.new("ShaderNodeEmission")
    em.inputs["Strength"].default_value = 1.0
    out = k.new("ShaderNodeOutputMaterial")
    k.link(bsdf.outputs[0], out.inputs["Surface"])
    return m, {"nt": k.nt, "albedo": albedo, "orm": orm, "emission": emis, "bsdf": bsdf, "emit": em, "out": out}


def bake(hull, decal_img):
    sc = bpy.context.scene
    sc.render.engine = "CYCLES"
    sc.cycles.device = "CPU"
    sc.render.bake.margin = 6 if FAST else 12
    sc.world = bpy.data.worlds.new("bake_world")
    sc.world.light_settings.distance = 1.2
    me = hull.data
    me.uv_layers.active = me.uv_layers["UVMap"]
    me.uv_layers["UVMap"].active_render = True

    def img(name, non_color, res=RES):
        i = bpy.data.images.new(name, res, res, alpha=False)
        if non_color:
            i.colorspace_settings.name = "Non-Color"
        return i
    ao_img = img("ao", True, RES // 2)   # soft by nature: half resolution, sampled bilinear
    mat, io = bake_material(ao_img, decal_img)
    me.materials.clear()
    me.materials.append(mat)
    nt = io["nt"]
    target = nt.nodes.new("ShaderNodeTexImage")
    bpy.ops.object.select_all(action="DESELECT")
    hull.select_set(True)
    bpy.context.view_layer.objects.active = hull

    def run(kind, image, samples, source=None):
        t0 = time.time()
        target.image = image
        nt.nodes.active = target
        sc.cycles.samples = samples
        if source is not None:
            nt.links.new(source, io["emit"].inputs["Color"])
            nt.links.new(io["emit"].outputs[0], io["out"].inputs["Surface"])
        else:
            nt.links.new(io["bsdf"].outputs[0], io["out"].inputs["Surface"])
        bpy.ops.object.bake(type=kind, normal_space="TANGENT", use_clear=True, margin=sc.render.bake.margin)
        print(f"  baked {image.name} ({kind}) in {time.time() - t0:.0f}s")
    run("AO", ao_img, 4 if FAST else 16)
    images = {}
    images["albedo"] = img("albedo", False)
    run("EMIT", images["albedo"], 2 if FAST else 6, io["albedo"])
    images["orm"] = img("orm", True)
    run("EMIT", images["orm"], 2 if FAST else 6, io["orm"])
    images["emission"] = img("emission", False)
    run("EMIT", images["emission"], 1 if FAST else 4, io["emission"])
    images["normal"] = img("normal", True)
    run("NORMAL", images["normal"], 2 if FAST else 6)
    for i in images.values():
        i.pack()
    return images


def final_material(images):
    m = bpy.data.materials.new("Hull")
    k = NodeKit(m)
    bsdf = k.new("ShaderNodeBsdfPrincipled")
    out = k.new("ShaderNodeOutputMaterial")
    k.link(bsdf.outputs[0], out.inputs["Surface"])
    ta = k.new("ShaderNodeTexImage")
    ta.image = images["albedo"]
    k.link(ta.outputs["Color"], bsdf.inputs["Base Color"])
    to = k.new("ShaderNodeTexImage")
    to.image = images["orm"]
    so = k.new("ShaderNodeSeparateColor")
    k.link(to.outputs["Color"], so.inputs[0])
    k.link(so.outputs[1], bsdf.inputs["Roughness"])
    k.link(so.outputs[2], bsdf.inputs["Metallic"])
    tn = k.new("ShaderNodeTexImage")
    tn.image = images["normal"]
    nm = k.new("ShaderNodeNormalMap")
    k.link(tn.outputs["Color"], nm.inputs["Color"])
    k.link(nm.outputs[0], bsdf.inputs["Normal"])
    te = k.new("ShaderNodeTexImage")
    te.image = images["emission"]
    k.link(te.outputs["Color"], bsdf.inputs["Emission Color"])
    bsdf.inputs["Emission Strength"].default_value = 3.0
    return m


# ------------------------------------------------------------------ arc anchors
def arc_anchors():
    """Points just above the hull (with normals) where the charge arcs may land, and for each the
    anchors 1.6-4.6 m away (the next hop of a crawling arc). Written as arcadia_anchors.json in Godot
    model space (glTF: x, z, -y)."""
    pts = []

    def add(p, n):
        pts.append((Vector(p), Vector(n).normalized()))
    for i in range(22):
        t = 0.07 + 0.88 * i / 21
        for s in (0.5, 1.5, 2.5, 3.5, 5.5, 6.5, 9.5, 10.5, 12.5, 13.5, 14.5, 15.5):
            if (s in (0.5, 15.5)) and 0.15 < t < 0.95:
                continue    # canopy and spine sit there
            p, n, _, _ = hull_frame(t, s)
            add(p + n * 0.16, n)   # clear of the armour plates
    for i in range(14):
        y = -3.6 + i * 0.9
        z = _ZT(t_of(y)) - 0.03 + 0.62
        for x in (0.32, -0.32):
            add((x, y, z), (0, 0, 1))
    for sx in (1, -1):
        for x in (2.4, 3.35, 4.3, 5.25, 6.2):
            for f in (0.1, 0.5, 0.9):
                add(wing_top(x, f) * Vector((sx, 1, 1)) + AZ * 0.12, (0, 0, 1))
        for i in range(14):
            y = -3.3 + i * 0.9
            for a in (math.pi / 2, 0.0 if sx > 0 else math.pi, math.pi / 4 if sx > 0 else 3 * math.pi / 4):
                n = Vector((math.cos(a), 0, math.sin(a)))
                add(Vector((sx * NX, y, NZ)) + n * (NR + 0.14), n)
        for i in range(5):
            y = 6.4 + i * 0.95
            for a in (math.radians(-35), math.radians(-5), math.radians(25)):   # the outboard flank
                aa = a if sx > 0 else math.pi - a
                n = Vector((math.cos(aa), 0, math.sin(aa)))
                add(Vector((sx * EX, y, EZ)) + n * 1.2, n)
    out = []
    for p, n in pts:
        out.append([round(p.x, 3), round(p.z, 3), round(-p.y, 3), round(n.x, 3), round(n.z, 3), round(-n.y, 3)])
    nbr = []
    for i, (p, _) in enumerate(pts):
        near = sorted(((p - q).length, j) for j, (q, _) in enumerate(pts) if j != i and 1.6 <= (p - q).length <= 4.6)
        nbr.append([j for _, j in near[::2][:12]])
    import json
    path = C.MODELS / "ship" / "arcadia_anchors.json"
    path.write_text(json.dumps({"points": out, "next": nbr}, separators=(",", ":")) + "\n")
    print(f"[ship] arc anchors: {len(out)}")


# ------------------------------------------------------------------ build
def build():
    C.reset()
    rng = random.Random(41)
    decal_img = decal_atlas() if BAKE else None
    hull = Builder()
    fuselage(hull)
    plates(hull, rng)
    spine(hull, rng)
    glass = Builder()
    canopy(glass, hull)
    engines(hull, rng)
    wings(hull, rng)
    tail_fins(hull)
    belly(hull, rng)
    thrusters(hull)
    hull_greebles(hull, rng)
    win = Builder()
    windows(win)

    m_glass = pbr("Canopy", (0.02, 0.05, 0.07), 0.05, 0.6, emit=(0.06, 0.30, 0.40), strength=0.6)
    m_win = pbr("Windows", (1.0, 0.86, 0.62), 0.4, 0.0, emit=(1.0, 0.80, 0.55), strength=4.0)
    m_coil = pbr("CoilGlow", (0.15, 0.55, 0.75), 0.3, 0.2, emit=(0.35, 0.85, 1.0), strength=1.5)
    m_eng = pbr("EngineGlow", (0.7, 0.9, 1.0), 0.3, 0.0, emit=(0.55, 0.85, 1.0), strength=6.0)
    m_thr = pbr("ThrusterGlow", (0.9, 0.7, 0.5), 0.4, 0.0, emit=(1.0, 0.75, 0.45), strength=1.0)
    m_nav = {"red": pbr("NavRed", (1.0, 0.1, 0.08), 0.3, 0.0, emit=(1.0, 0.06, 0.04), strength=6.0),
             "green": pbr("NavGreen", (0.1, 1.0, 0.3), 0.3, 0.0, emit=(0.05, 1.0, 0.25), strength=6.0),
             "white": pbr("NavWhite", (1.0, 1.0, 1.0), 0.3, 0.0, emit=(1.0, 1.0, 1.0), strength=6.0)}
    nav_lights(hull, m_nav)   # adds housings to the hull, objects to the scene
    m_flat = pbr("HullFlat", (0.6, 0.62, 0.64), 0.45, 0.2)
    hull_o = hull.obj("Hull", [m_flat])
    glass.obj("Canopy", [m_glass])
    win.obj("Windows", [m_win])
    coil_rings(m_coil)
    engine_glows(m_eng)
    thruster_glows(m_thr)

    print(f"[ship] before bevel: tris={C.tri_count()}")
    # bevel the hull's hard edges (weighted normals keep the big faces flat)
    bpy.ops.object.select_all(action="DESELECT")
    hull_o.select_set(True)
    bpy.context.view_layer.objects.active = hull_o
    bv = hull_o.modifiers.new("bevel", "BEVEL")
    bv.width = 0.016
    bv.segments = 1
    bv.limit_method = "ANGLE"
    bv.angle_limit = math.radians(34)
    bv.use_clamp_overlap = True
    bv.harden_normals = True
    for p in hull_o.data.polygons:
        p.use_smooth = True
    bpy.ops.object.modifier_apply(modifier=bv.name)
    for o in bpy.context.scene.objects:
        if o.type == "MESH" and o.name != "Hull":
            bpy.ops.object.select_all(action="DESELECT")
            o.select_set(True)
            bpy.context.view_layer.objects.active = o
            bpy.ops.object.shade_smooth_by_angle(angle=math.radians(40))
    # UVs for the bake
    bpy.ops.object.select_all(action="DESELECT")
    hull_o.select_set(True)
    bpy.context.view_layer.objects.active = hull_o
    hull_o.data.uv_layers.active = hull_o.data.uv_layers["UVMap"]
    bpy.ops.object.mode_set(mode="EDIT")
    bpy.ops.mesh.select_all(action="SELECT")
    bpy.ops.uv.smart_project(angle_limit=math.radians(60), island_margin=0.0015, area_weight=0.0,
                             correct_aspect=True, scale_to_bounds=False)
    bpy.ops.uv.pack_islands(margin=0.002, rotate=True)
    bpy.ops.object.mode_set(mode="OBJECT")
    if BAKE:
        images = bake(hull_o, decal_img)
        hull_o.data.materials.clear()
        hull_o.data.materials.append(final_material(images))
    # triangulate (tangents for the normal map need triangles), keeping the weighted normals
    for o in list(bpy.context.scene.objects):
        if o.type != "MESH":
            continue
        bpy.ops.object.select_all(action="DESELECT")
        o.select_set(True)
        bpy.context.view_layer.objects.active = o
        tm = o.modifiers.new("tri", "TRIANGULATE")
        tm.keep_custom_normals = True
        tm.quad_method = "SHORTEST_DIAGONAL"
        bpy.ops.object.modifier_apply(modifier=tm.name)
    # strip bake-only data
    me = hull_o.data
    if "decal_uv" in me.uv_layers:
        me.uv_layers.remove(me.uv_layers["decal_uv"])
    for o in bpy.context.scene.objects:
        if o.type == "MESH":
            if "pid" in o.data.attributes:
                o.data.attributes.remove(o.data.attributes["pid"])
            if o.name != "Hull" and "decal_uv" in o.data.uv_layers:
                o.data.uv_layers.remove(o.data.uv_layers["decal_uv"])
    # export
    out = C.MODELS / "ship"
    out.mkdir(parents=True, exist_ok=True)
    path = out / "arcadia.glb"
    bpy.ops.object.select_all(action="SELECT")
    bpy.ops.export_scene.gltf(filepath=str(path), export_format="GLB", use_selection=True, export_apply=True,
                              export_yup=True, export_tangents=True, export_vertex_color="NONE",
                              export_image_format="AUTO")
    arc_anchors()
    tris = C.tri_count()
    names = sorted(o.name for o in bpy.context.scene.objects)
    print(f"[ship] arcadia.glb tris={tris} objects={len(names)}")
    print("[ship] nodes:", ", ".join(names))


if __name__ == "__main__":
    build()
