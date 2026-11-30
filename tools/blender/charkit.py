"""Character kit for the v4 citizens, protagonists and NPCs (spec v4 §3).

Builds a standing figure facing Blender -Y (Godot +Z), feet at z = 0, left = +X, from the
mesh primitives of gen_v3_assets (MB, tube, lathe, loft ...). A figure is split into parts
whose object origins are the joints the game rotates:
    Body        origin at the pelvis (hip centre); torso, neck, clothes on the torso
    Head        origin at the top of the neck (nod / turn pivot)
    Thigh_L/R   origin at the hip joint          Shin_L/R    origin at the knee (shin + foot)
    UpperArm_L/R origin at the shoulder joint    Forearm_L/R origin at the elbow (forearm + hand)
    Tail        origin at the tail root (animal-folk)
Material names (the game reads them, see game/scripts/world/crowd.gd):
    Skin*   tinted per person (skin or fur)   SkinLip / SkinEar are darker / appendage variants;
            "Ear" in a name marks ears and antennae, which tests leave out of the head height
    Cloth   tinted clothing (palette A)       ClothB  second tinted clothing (palette B)
    Hair*   tinted hair (hair palette)        Glow    emissive accent
    anything else keeps its colour (EyeWhite, Iris, Pupil, Sole, Leather, Metal ...)
"""
import math

from mathutils import Matrix, Vector

import common as C
import gen_v3_assets as V

TAU = math.tau


def smoothstep(a, b, x):
    t = min(1.0, max(0.0, (x - a) / (b - a)))
    return t * t * (3 - 2 * t)


def gauss(x, s):
    return math.exp(-(x / s) ** 2)


# ------------------------------------------------------------------ mesh builder with smooth faces
class MB(V.MB):
    """V.MB plus a per-face smooth flag: organic primitives are smooth, boxes and soles flat."""

    def __init__(self):
        super().__init__()
        self.sm = []
        self.smooth = True

    def add(self, verts, faces, material, M=None):
        r = super().add(verts, faces, material, M)
        self.sm.extend([self.smooth] * len(faces))
        return r

    def build(self, name, origin=(0, 0, 0)):
        ob = super().build(name, origin)
        ob.data.polygons.foreach_set("use_smooth", self.sm)
        ob.data.update()
        return ob


class flat:
    """with flat(mb): box(...)  -- flat-shaded primitives inside the block."""

    def __init__(self, mb):
        self.mb = mb

    def __enter__(self):
        self.prev = self.mb.smooth
        self.mb.smooth = False

    def __exit__(self, *a):
        self.mb.smooth = self.prev


class Q:
    """Detail level: segment counts scale with Q.k (1 = crowd citizen, ~1.7 = protagonist).
    lod = True (v4.2): the far model of a citizen; small details (seams, laces, lids, locks of hair
    and fur, pocket rims) are left out so decimation does not turn them into shards."""
    k = 1.0
    lod = False

    @staticmethod
    def n(base, lo=3):
        return max(lo, int(round(base * Q.k)))


# ------------------------------------------------------------------ proportions
class Fig:
    """Landmarks of a standing figure (metres). heads = height / head height (chin to crown)."""

    def __init__(self, H=1.74, heads=6.7, shoulders=1.0, hips=1.0, girth=1.0, limbs=1.0, fem=0.0,
                 neck=1.0, skull_top=0.94):
        self.H, self.fem, self.girth, self.limbs = H, fem, girth, limbs
        self.hh = H / heads
        self.crown = H
        self.chin = H - self.hh
        self.skull_top = self.chin + self.hh * skull_top   # crown without hair
        self.neck_j = self.chin + 0.1 * self.hh
        self.neck_base = H * 0.822
        self.sh = Vector((H * 0.1 * shoulders, 0.004 * H, H * 0.806))
        self.el = Vector((self.sh.x + H * 0.008, 0.012 * H, H * 0.627))
        self.wr = Vector((self.sh.x + H * 0.012, -0.004 * H, H * 0.488))
        self.hip = Vector((H * 0.053 * hips, 0.0, H * 0.515))
        self.knee = Vector((self.hip.x * 0.92, -0.004 * H, H * 0.285))
        self.ank = Vector((self.hip.x * 0.94, 0.006 * H, H * 0.047))
        self.pelvis = Vector((0, 0, self.hip.z))
        self.neck_c = Vector((0, 0.012 * H, self.neck_j))
        self.shoulders, self.hips = shoulders, hips

    def side(self, v, s):
        """Mirror a left (+X) landmark to side s (+1 left, -1 right)."""
        return Vector((v.x * s, v.y, v.z))

    def torso(self, inflate=0.0, top=None, bottom=None):
        """Torso sections [(cx, cy, z, half_w, half_d)] from the crotch to the neck base, inflated by
        `inflate` metres (clothes over the body). Female figures: narrower waist, wider hips."""
        H, f, g = self.H, self.fem, self.girth
        sh, hp = self.shoulders, self.hips
        rows = [  # z/H, half width/H, half depth/H, centre y/H (+ = back)
            (0.455, 0.060 * hp, 0.050, 0.006),
            (0.485, 0.093 * hp + 0.008 * f, 0.066, 0.010),
            (0.520, 0.100 * hp + 0.012 * f, 0.071, 0.012),
            (0.560, 0.093 * hp + 0.008 * f, 0.066, 0.006),
            (0.605, 0.081 - 0.008 * f, 0.059, 0.000),
            (0.660, 0.090 * sh - 0.004 * f, 0.064 + 0.004 * f, -0.004),
            (0.715, 0.102 * sh - 0.006 * f, 0.070 + 0.006 * f, -0.008),
            (0.765, 0.106 * sh - 0.008 * f, 0.066, -0.004),
            (0.803, 0.104 * sh - 0.010 * f, 0.056, 0.004),
            (0.822, 0.052 * sh, 0.038, 0.010),
        ]
        out = []
        for z, w, d, cy in rows:
            zz = z * H
            if top is not None and zz > top + 1e-6:
                continue
            if bottom is not None and zz < bottom - 1e-6:
                continue
            out.append((0.0, cy * H, zz, w * H * g + inflate, d * H * g + inflate))
        return out


# ------------------------------------------------------------------ generic shapes
def shell(mb, c, R, mat, seg, rings, shape=None, v0=0.0, v1=math.pi, a0=None, cap0=True, cap1=True,
          bottom_fn=None):
    """Ellipsoid surface (radii R) around c, rings from the bottom pole (v = 0) to the top
    (v = pi), counter-clockwise about +Z (faces outward). shape(p) deforms local points.
    v0/v1 trim the polar range; bottom_fn(azimuth) -> v of the lower edge per column (caps)."""
    a0 = (TAU / seg) * 0.5 if a0 is None else a0
    rings_pts = []
    for i in range(rings + 1):
        t = i / rings
        ring = []
        for j in range(seg):
            a = a0 + j / seg * TAU
            vb = bottom_fn(a) if bottom_fn else v0
            v = vb + (v1 - vb) * t
            z = -math.cos(v)
            r = math.sin(v)
            p = Vector((math.cos(a) * r * R[0], math.sin(a) * r * R[1], z * R[2]))
            ring.append(Vector(c) + (shape(p) if shape else p))
        if (i == 0 and v0 <= 1e-6 and bottom_fn is None) or (i == rings and v1 >= math.pi - 1e-6):
            ring = [sum(ring, Vector()) / len(ring)]
        rings_pts.append(ring)
    return V.rings_mesh(mb, rings_pts, mat, cap0, cap1)


def ell(mb, c, r, mat, seg=8, rings=5, rot=(0, 0, 0)):
    """Ellipsoid (V.sphere with a detail-scaled tessellation)."""
    return V.sphere(mb, c, r, mat, seg=Q.n(seg, 4), rings=Q.n(rings, 3), rot=rot)


def limb(mb, pts, radii, mat, n=10, prof=None, cap0=True, cap1=True, up=None):
    return V.tube(mb, pts, radii, mat, n=Q.n(n, 4), prof=prof, cap0=cap0, cap1=cap1, up=up)


def ring_band(mb, z0, z1, hw, hd, mat, cx=0.0, cy=0.0, n=14, p=2.4):
    """Belt / hem / collar band around the torso (open tube between two superellipse sections)."""
    secs = [(cx, cy, z0, hw, hd), (cx, cy, z1, hw, hd)]
    return V.loft_z(mb, secs, mat, n=Q.n(n, 6), p=p, cap0=False, cap1=False)


def fbox(mb, c, s, mat, rot=(0, 0, 0), bev=0.0):
    with flat(mb):
        return V.box(mb, c, s, mat, rot=rot, bev=bev)


def fbeam(mb, p0, p1, w, d, mat, bev=0.0, up=(0, 0, 1)):
    with flat(mb):
        return V.beam(mb, p0, p1, w, d, mat, bev=bev, up=up)


def torso_point(secs, z, a, k=1.0):
    """A point on a lofted torso at height z and angle a (0 = +X, -pi/2 = front), radius factor k."""
    for s0, s1 in zip(secs, secs[1:]):
        if s0[2] <= z <= s1[2]:
            t = (z - s0[2]) / max(1e-6, s1[2] - s0[2])
            cx, cy, zz, w, d = [u * (1 - t) + v * t for u, v in zip(s0, s1)]
            ca, sa = math.cos(a), math.sin(a)
            x = math.copysign(abs(ca) ** (2 / 2.4), ca) * w * k
            y = math.copysign(abs(sa) ** (2 / 2.4), sa) * d * k
            return Vector((cx + x, cy + y, z))
    s = secs[0] if z < secs[0][2] else secs[-1]
    return Vector((s[0], s[1], s[2]))


def torso_front(secs, z, x=0.0, k=1.0):
    """Front surface (most -Y point) of the torso at height z and lateral offset x."""
    best = None
    for i in range(64):
        a = -math.pi / 2 + (i / 63 - 0.5) * math.pi * 0.95
        p = torso_point(secs, z, a, k)
        if best is None or abs(p.x - x) < abs(best.x - x):
            best = p
    return best


# ------------------------------------------------------------------ human head
class HeadSpec:
    def __init__(self, jaw=0.68, chin=1.0, nose=1.0, lips=1.0, brow=1.0, eye_h=0.53, ears=True,
                 hair="crop", cheek=1.0, width=1.0, depth=1.0, beard=None, lip_mat=None, iris="Iris",
                 brow_mat="Hair", hair_mat="Hair", lid=1.0, crown=None):
        self.__dict__.update(locals())
        del self.__dict__["self"]


def human_head(mb, F, S, M):
    """Head of a human (or humanoid) figure F with spec S and materials M (dict: skin, lip, hair,
    brow, white, iris, pupil, dark). Returns landmark points {eye_l, eye_r, nose, mouth, ear_l...}."""
    hh = F.hh
    skull_h = F.skull_top - F.chin
    R = Vector((0.335 * hh * S.width, 0.43 * hh * S.depth, skull_h / 2))
    c = Vector((0, 0.006 * F.H, F.chin + R.z))

    def shape(p):
        h = (p.z + R.z) / (2 * R.z)
        front = max(0.0, -p.y / R.y)
        side = min(1.0, abs(p.x) / R.x)
        k = S.jaw + (1 - S.jaw) * smoothstep(0.02, 0.5, h)
        x, y = p.x * k, p.y
        if p.y < 0:
            y *= 0.84 + 0.12 * smoothstep(0.6, 0.98, h)
        else:
            y *= 1.0 + 0.1 * gauss(h - 0.62, 0.2)
            y *= 1.0 - 0.38 * (1.0 - smoothstep(0.05, 0.5, h))
        y -= 0.07 * R.y * front * gauss(h - 0.06, 0.08) * S.chin
        x *= 1.0 + 0.06 * gauss(h - 0.46, 0.09) * front * S.cheek
        for s in (-1, 1):
            dx = (p.x - s * 0.38 * R.x) / (0.24 * R.x)
            dz = (h - S.eye_h) / 0.075
            y += 0.075 * R.y * math.exp(-(dx * dx + dz * dz)) * front
        y -= 0.035 * R.y * front * gauss(h - (S.eye_h + 0.085), 0.045) * (1 - side) * S.brow
        z = p.z
        if h < 0.12 and p.y > -0.2 * R.y:   # under the jaw rises toward the neck
            z += (0.12 - h) * 0.5 * R.z * (1 - front)
        return Vector((x, y, z))

    seg, rings = Q.n(16, 10), Q.n(12, 8)
    shell(mb, c, R, M["skin"], seg, rings, shape=shape, a0=math.radians(0))

    def surf(az_deg, h, push=0.0):
        """Deformed surface point at azimuth az (deg, -90 = front) and relative height h, pushed out."""
        v = math.acos(max(-1.0, min(1.0, 1 - 2 * h)))
        a = math.radians(az_deg)
        p = Vector((math.cos(a) * math.sin(v) * R.x, math.sin(a) * math.sin(v) * R.y, -math.cos(v) * R.z))
        q = shape(p)
        n = q.normalized()
        return c + q + n * push

    def front_at(x, h):
        """Surface point on the face at lateral offset x and relative height h."""
        best, bd = None, 1e9
        for i in range(90):
            az = -90 + math.copysign(i, x if x != 0 else 1)
            q = surf(az, h)
            if abs(q.x - x) < bd:
                best, bd = q, abs(q.x - x)
        return best

    L = {"front_at": front_at}
    # eyes in their sockets
    er = 0.06 * hh
    for s, nm in ((1, "l"), (-1, "r")):
        ex = s * 0.37 * R.x
        fz = c.z - R.z + 2 * R.z * S.eye_h
        ctr = Vector((ex, front_at(ex, S.eye_h).y + er * 0.5, fz))
        ell(mb, ctr, (er, er * 0.92, er * 0.9), M["white"], seg=7, rings=5)
        iris_c = ctr + Vector((0, -er * 0.8, 0))
        ell(mb, iris_c, (er * 0.5, er * 0.3, er * 0.5), M["iris"], seg=6, rings=3)
        ell(mb, iris_c + Vector((0, -er * 0.22, 0)), (er * 0.24, er * 0.12, er * 0.24), M["pupil"], seg=5, rings=3)
        # upper lid: a skin cap over the top third of the eye
        shell(mb, ctr + Vector((0, -er * 0.04, er * 0.1)), Vector((er * 1.12, er * 1.08, er * 0.98)) * S.lid, M["skin"],
              Q.n(7, 6), Q.n(2, 2), v0=math.pi * 0.62, cap0=False)
        # brow on the brow ridge
        b0 = front_at(ex - s * er * 1.0, S.eye_h + 0.1) + Vector((0, -0.002, 0))
        b1 = front_at(ex + s * er * 0.2, S.eye_h + 0.12) + Vector((0, -0.002, 0))
        b2 = front_at(ex + s * er * 1.4, S.eye_h + 0.095) + Vector((0, -0.001, 0))
        V.tube(mb, V.smooth([b0, b1, b2], 2), [0.2 * er * S.brow, 0.26 * er * S.brow, 0.24 * er * S.brow,
                                                0.18 * er * S.brow, 0.1 * er * S.brow],
               M["brow"], n=Q.n(4, 4), sx=0.45, up=(0, -1, 0))
        L["eye_" + nm] = ctr
    # nose: bridge -> tip, nostril wings
    top = surf(-90, S.eye_h + 0.02, 0.0)
    tip_h = 0.31
    tip = surf(-90, tip_h, 0.0) + Vector((0, -0.075 * hh * S.nose, 0))
    bridge = [top + Vector((0, 0.006, 0)), (top * 0.5 + tip * 0.5) + Vector((0, -0.006 * hh, 0)), tip]
    V.tube(mb, bridge, [0.024 * hh, 0.034 * hh * S.nose, 0.045 * hh * S.nose], M["skin"], n=Q.n(5, 4), up=(0, -1, 0))
    ell(mb, tip + Vector((0, 0.016 * hh, -0.02 * hh)), (0.068 * hh * S.nose, 0.042 * hh, 0.034 * hh), M["skin"],
        seg=6, rings=4)
    for s in (-1, 1):
        ell(mb, tip + Vector((s * 0.042 * hh, 0.024 * hh, -0.032 * hh)), (0.016 * hh, 0.012 * hh, 0.008 * hh),
            M["dark"], seg=4, rings=3)
    L["nose"] = tip
    # mouth: lips and the parting line
    mz = 0.17
    mpos = surf(-90, mz, 0.0)
    lip = M.get("lip", M["skin"])
    ell(mb, mpos + Vector((0, 0.008 * hh, 0.017 * hh)), (0.1 * hh, 0.022 * hh, 0.016 * hh * S.lips), lip, seg=7, rings=3)
    ell(mb, mpos + Vector((0, 0.009 * hh, -0.018 * hh)), (0.088 * hh, 0.024 * hh, 0.02 * hh * S.lips), lip, seg=7, rings=3)
    fbox(mb, mpos + Vector((0, -0.012 * hh, 0.0)), (0.15 * hh, 0.006 * hh, 0.005 * hh), M["dark"])
    L["mouth"] = mpos
    # ears
    if S.ears:
        for s in (-1, 1):
            ec = surf(-90 + s * 90 - s * 4, 0.46, 0.0) + Vector((-s * 0.004 * hh, 0.02 * hh, 0))
            ell(mb, ec, (0.035 * hh, 0.085 * hh, 0.135 * hh), M["skin"], seg=6, rings=4, rot=(0.15, 0, -s * 0.12))
            ell(mb, ec + Vector((s * 0.018 * hh, -0.01 * hh, -0.01 * hh)), (0.016 * hh, 0.048 * hh, 0.075 * hh),
                M.get("lip", M["dark"]), seg=5, rings=3, rot=(0.15, 0, -s * 0.12))
            L["ear_" + ("l" if s > 0 else "r")] = ec
    L.update({"c": c, "R": R, "surf": surf, "shape": shape})
    hair(mb, F, S, M, c, R, shape)
    if S.beard:
        beard(mb, F, S, M, surf)
    return L


def hair(mb, F, S, M, c, R, shape):
    """Hair styles on the skull: crop, buzz, bun, pony, curly, swept, none."""
    style = S.hair
    if style in (None, "none"):
        return
    hm = M[S.hair_mat] if S.hair_mat in M else M["hair"]
    if style == "wrap":
        hm = M["wrap"]
    thick = {"buzz": 0.012, "crop": 0.035, "bun": 0.03, "pony": 0.03, "curly": 0.07, "swept": 0.05,
             "long": 0.04, "wrap": 0.075}.get(style, 0.03) * F.hh
    # lower edge per azimuth: high on the forehead, above the ears, low at the nape
    front_h = {"swept": 0.8, "buzz": 0.83, "curly": 0.78, "wrap": 0.72}.get(style, 0.8)

    def edge(a):
        # a: azimuth (rad); front = -pi/2
        f = max(0.0, -math.sin(a))     # 1 at the front
        b = max(0.0, math.sin(a))      # 1 at the back
        h = 0.62 * (1 - f - b) + front_h * f + (0.3 if style != "buzz" else 0.4) * b
        if style in ("long",):
            h = 0.62 * (1 - f - b) + front_h * f + 0.05 * b
        return math.acos(max(-1.0, min(1.0, 1 - 2 * h)))

    def hshape(p):
        q = shape(p)
        n = q.normalized()
        h = (p.z + R.z) / (2 * R.z)
        extra = 1.0 + (0.35 if style == "curly" else 0.0) * math.sin(p.x * 140) * math.sin(p.z * 120)
        lo = 0.75 if style == "wrap" else 0.18
        lift = thick * extra * (lo + (1 - lo) * smoothstep(0.3, 0.75, h)) + 0.0015
        return q + n * lift

    seg = Q.n(16, 10)
    shell(mb, c, R, hm, seg, Q.n(4, 3), shape=hshape, bottom_fn=edge, a0=math.radians(0), cap0=False)
    top = c + Vector((0, 0, R.z)) + Vector((0, 0, thick))
    if Q.k > 1.2 and style in ("crop", "bun", "pony", "swept", "curly"):   # protagonists: locks over the hairline
        for i in range(7):
            a = math.radians(-90 + (i - 3) * 22)
            p0 = c + shape(Vector((math.cos(a) * 0.3 * R.x, math.sin(a) * 0.3 * R.y, R.z * 0.95))) * 1.05
            p2 = c + shape(Vector((math.cos(a) * R.x * 0.9, math.sin(a) * R.y * 0.9, R.z * 0.42))) + Vector(
                (math.cos(a), math.sin(a), 0)) * thick * 0.6
            p1 = (p0 + p2) * 0.5 + (p0 + p2 - 2 * c).normalized() * thick * 0.9
            V.tube(mb, V.smooth([p0, p1, p2], 2), [thick * 0.5, thick * 0.65, thick * 0.6, thick * 0.4, 0.0], hm, n=Q.n(4, 4))
    if style == "swept":   # a forelock swept to the side
        V.tube(mb, V.smooth([top + Vector((-0.2 * F.hh, -0.32 * F.hh, -0.05 * F.hh)),
                             top + Vector((0.0, -0.3 * F.hh, 0.0)), top + Vector((0.22 * F.hh, -0.15 * F.hh, -0.02 * F.hh))], 2),
               [0.03 * F.hh, 0.07 * F.hh, 0.07 * F.hh, 0.05 * F.hh, 0.01 * F.hh], hm, n=Q.n(6, 4), sx=0.5, up=(0, 0, 1))
    if style == "bun":
        ell(mb, c + Vector((0, R.y * 0.75, R.z * 0.55)), 0.16 * F.hh, hm, seg=8, rings=6)
    if style == "pony":
        p0 = c + Vector((0, R.y * 0.9, R.z * 0.35))
        pts = V.smooth([p0, p0 + Vector((0, 0.08 * F.hh, -0.25 * F.hh)), p0 + Vector((0, 0.06 * F.hh, -0.7 * F.hh))], 2)
        V.tube(mb, pts, [0.07 * F.hh, 0.09 * F.hh, 0.08 * F.hh, 0.06 * F.hh, 0.0], hm, n=Q.n(6, 4))


def beard(mb, F, S, M, surf):
    """Short beard and moustache (S.beard = 'full' | 'stubble' | 'moustache')."""
    hm = M["hair"]
    hh = F.hh
    if S.beard in ("full", "stubble"):
        # a hair layer over the jaw and chin: thick at the chin, thinning up the cheeks, open at the lips
        k = 0.05 if S.beard == "full" else 0.012
        rows, cols = Q.n(5, 4), Q.n(10, 6)
        verts, faces = [], []
        for i in range(rows + 1):
            h = 0.36 * i / rows
            for j in range(cols + 1):
                az = -90 + (j / cols - 0.5) * 190
                f = abs(az + 90) / 95.0
                lips = math.exp(-((az + 90) / 28) ** 2 - ((h - 0.18) / 0.06) ** 2)
                t = k * hh * (1.0 - 0.6 * f) * (1.0 - smoothstep(0.24, 0.36, h) * (1 - f)) * (1.0 - 0.95 * lips) + 0.002
                verts.append(surf(az, h, t))
        for i in range(rows):
            for j in range(cols):
                a0 = i * (cols + 1) + j
                faces.append((a0, a0 + 1, a0 + cols + 2, a0 + cols + 1))
        mb.add(verts, faces, hm)
    if S.beard in ("full", "moustache"):
        m = surf(-90, 0.235, 0.012 * hh)
        V.tube(mb, V.smooth([m + Vector((0.12 * hh, 0.01 * hh, -0.03 * hh)), m, m + Vector((-0.12 * hh, 0.01 * hh, -0.03 * hh))], 2),
               [0.015 * hh, 0.03 * hh, 0.035 * hh, 0.03 * hh, 0.015 * hh], hm, n=Q.n(5, 4), sx=0.6, up=(0, -1, 0))


# ------------------------------------------------------------------ hands and feet
def hand(mb, F, s, wrist, mats, fingers=4, paw=False, length=1.0, curl=0.35, width=1.0):
    """A relaxed hand hanging at the side: palm toward the body (-X for the left hand), thumb to
    the front. Finger masses as tapered tubes; paw=True gives padded animal fingers."""
    H = F.H
    skin = mats["skin"]
    L = 0.108 * H * length          # wrist to fingertip
    W = 0.05 * H * width            # palm width (front-back)
    T = 0.018 * H                   # palm thickness (sideways)
    pl = 0.52 * L                   # palm length
    w = Vector(wrist)
    inward = Vector((-s, 0, 0))
    # palm: a short loft along -Z
    secs = []
    for t, k_w, k_t in ((0.0, 0.62, 0.8), (0.35, 0.95, 1.0), (0.8, 1.0, 0.92), (1.0, 0.92, 0.75)):
        z = w.z - t * pl
        secs.append((w.x + inward.x * T * 0.15 * t, w.y, z, T * 0.5 * k_t, W * 0.5 * k_w))
    rings = []   # bottom (knuckles) -> top (wrist): faces point outward
    for cx, cy, z, hw, hd in reversed(secs):
        rings.append(V.section((cx, cy, z), (1, 0, 0), (0, 1, 0), hw, hd, Q.n(8, 6), 2.6))
    V.rings_mesh(mb, rings, skin)
    base_z = w.z - pl
    fl = (L - pl)
    n = fingers
    for i in range(n):
        f = (i + 0.5) / n
        y = w.y + (f - 0.5) * W * 0.86
        ln = fl * (0.86 + 0.14 * math.sin(math.pi * f)) * (0.92 if i == 0 else 1.0)
        p0 = Vector((w.x + inward.x * T * 0.12, y, base_z + 0.006 * H))
        p1 = p0 + Vector((inward.x * ln * 0.12 * curl, -0.01 * ln, -ln * 0.55))
        p2 = p1 + Vector((inward.x * ln * 0.3 * curl, -0.02 * ln, -ln * 0.42))
        r = W / n * 0.5 * (1.05 if paw else 0.92)
        V.tube(mb, [p0, p1, p2], [r, r * 0.92, r * 0.72], skin, n=Q.n(4, 4))
    # thumb on the front edge
    t0 = Vector((w.x + inward.x * T * 0.2, w.y - W * 0.38, w.z - pl * 0.3))
    t1 = t0 + Vector((inward.x * 0.01 * H, -0.02 * H, -0.03 * H))
    t2 = t1 + Vector((inward.x * 0.012 * H, -0.004 * H, -0.026 * H))
    rt = W * 0.13
    V.tube(mb, [t0, t1, t2], [rt * 1.15, rt, rt * 0.8], skin, n=Q.n(5, 4))
    if paw:
        ell(mb, Vector((w.x + inward.x * T * 0.45, w.y, w.z - pl * 0.6)), (T * 0.15, W * 0.3, pl * 0.3), mats.get("pad", skin), seg=6, rings=3)


def shoe(mb, F, s, mats, style="boot", scale=1.0, sole_h=None):
    """Shoe around the ankle of side s: lofted upper (heel -> toe, -Y forward) on a flat sole.
    style: boot (with a shaft), shoe, paw (bare animal foot with pads and toes), long (rabbit)."""
    H = F.H * scale
    a = F.side(F.ank, s)
    up = mats["upper"]
    sole = mats.get("sole", up)
    sh = 0.013 * H if sole_h is None else sole_h
    rows = [  # y/H from the ankle (+ back), z centre/H, half width/H, half height/H
        (0.040, 0.034, 0.020, 0.026), (0.026, 0.040, 0.029, 0.034), (0.004, 0.044, 0.032, 0.040),
        (-0.036, 0.034, 0.034, 0.031), (-0.074, 0.024, 0.036, 0.021), (-0.100, 0.019, 0.029, 0.016),
        (-0.112, 0.017, 0.016, 0.010)]
    if style == "long":
        rows = [(r[0] * (1.9 if r[0] < 0 else 1.0), r[1] * 0.8, r[2] * 0.95, r[3] * 0.85) for r in rows]
    if style == "paw":
        rows = [(r[0] * 0.92, r[1] * 0.85, r[2] * 1.05, r[3] * 0.9) for r in rows]
    rings = []
    for y, z, hw, hz in rows:
        c = Vector((a.x, a.y + y * H, sh + z * H * 0.9 if style != "paw" else z * H))
        rings.append(V.section(c, (1, 0, 0), (0, 0, 1), hw * H, hz * H, Q.n(8 if style == "paw" else 10, 6), 2.2))
    V.rings_mesh(mb, rings, up)
    toe_y = a.y + rows[-1][0] * H
    heel_y = a.y + rows[0][0] * H
    if style != "paw":
        outline = []
        for i in range(Q.n(12, 8)):
            t = i / Q.n(12, 8) * TAU
            # rounded sole: wider at the ball, narrower at the heel, a slight waist under the arch
            yy = math.cos(t)
            y = heel_y + 0.01 * H + (toe_y - heel_y - 0.012 * H) * (0.5 - 0.5 * yy)
            k = 0.62 + 0.38 * smoothstep(0.2, 0.75, 0.5 - 0.5 * yy) - 0.1 * gauss((0.5 - 0.5 * yy) - 0.42, 0.12)
            outline.append((a.x + math.sin(t) * 0.036 * H * k, y))
        with flat(mb):
            V.prism(mb, [(x, y) for x, y in outline], 0.0, sh, sole)
    else:   # toes and pads on a bare paw
        pad = mats.get("pad", up)
        for i in range(4):
            f = (i + 0.5) / 4 - 0.5
            ell(mb, Vector((a.x + f * 0.05 * H, toe_y + 0.012 * H, 0.011 * H)), (0.009 * H, 0.012 * H, 0.011 * H), up, seg=4, rings=3)
        ell(mb, Vector((a.x, toe_y + 0.035 * H, 0.003 * H)), (0.022 * H, 0.016 * H, 0.004 * H), pad, seg=5, rings=3)
        ell(mb, Vector((a.x, heel_y - 0.012 * H, 0.003 * H)), (0.014 * H, 0.012 * H, 0.004 * H), pad, seg=5, rings=3)
    if style == "boot":
        top = a + Vector((0, 0.004 * H, 0.1 * H))
        V.tube(mb, [a + Vector((0, 0.006 * H, 0.03 * H)), top], [0.035 * H, 0.031 * H], up, n=Q.n(10, 6), cap0=False, cap1=False)
        ring = mats.get("cuff", sole)
        V.tube(mb, [top + Vector((0, 0, -0.007 * H)), top + Vector((0, 0, 0.004 * H))], [0.0335 * H, 0.0335 * H], ring,
               n=Q.n(10, 6), cap0=False, cap1=False)
    return toe_y, heel_y


# ------------------------------------------------------------------ limbs
def thigh(mb, F, s, mat, girth=1.0, top_r=None):
    H = F.H
    h = F.side(F.hip, s)
    k = F.side(F.knee, s)
    mid = h * 0.45 + k * 0.55 + Vector((0, -0.008 * H, 0))
    r0 = (top_r or 0.054 * H) * girth
    limb(mb, [h + Vector((-s * 0.004 * H, 0, 0.035 * H)), h, mid, k], [r0 * 0.92, r0, 0.042 * H * girth, 0.033 * H * girth],
         mat, n=12)
    return h, k


def shin(mb, F, s, mat, girth=1.0, stop=None, n=10, kneecap=True):
    """Kneecap, calf and lower leg down to `stop` height (the shoe covers the rest)."""
    H = F.H
    k = F.side(F.knee, s)
    a = F.side(F.ank, s)
    stop = a.z + 0.06 * H if stop is None else stop
    t = (k.z - stop) / max(1e-6, k.z - a.z)
    end = k + (a - k) * t
    calf = k + (a - k) * 0.3 + Vector((0, 0.01 * H, 0))
    limb(mb, [k + Vector((0, 0, 0.03 * H)), k, calf, end], [0.03 * H * girth, 0.032 * H * girth, 0.036 * H * girth,
                                                             0.024 * H * girth], mat, n=n)
    if kneecap:
        ell(mb, k + Vector((0, -0.02 * H * girth, 0.002 * H)), (0.017 * H, 0.012 * H, 0.019 * H), mat, seg=5, rings=3)
    return k, end


def upper_arm(mb, F, s, mat, girth=1.0, deltoid=None):
    H = F.H
    sh = F.side(F.sh, s)
    el = F.side(F.el, s)
    mid = sh * 0.5 + el * 0.5 + Vector((s * 0.004 * H, 0, 0))
    ell(mb, sh + Vector((s * 0.0 * H, 0, -0.018 * H)), (0.03 * H * girth, 0.033 * H * girth, 0.03 * H * girth),
        deltoid or mat, seg=9, rings=5)
    limb(mb, [sh, mid, el], [0.031 * H * girth, 0.029 * H * girth, 0.024 * H * girth], mat, n=10)
    return sh, el


def forearm(mb, F, s, mat, girth=1.0, stop=0.92):
    H = F.H
    el = F.side(F.el, s)
    wr = F.side(F.wr, s)
    end = el + (wr - el) * stop
    mid = el + (wr - el) * 0.3 + Vector((0, -0.003 * H, 0))
    limb(mb, [el + (el - wr).normalized() * 0.02 * H, el, mid, end], [0.022 * H * girth, 0.025 * H * girth, 0.026 * H * girth,
                                                                      0.019 * H * girth], mat, n=10)
    return el, wr


def cuff(mb, F, s, mat, at=0.9, r=0.021, w=0.012):
    H = F.H
    el, wr = F.side(F.el, s), F.side(F.wr, s)
    p = el + (wr - el) * at
    d = (wr - el).normalized()
    V.tube(mb, [p - d * w * H * 0.5, p + d * w * H * 0.5], [r * H, r * H], mat, n=Q.n(10, 6))


# ------------------------------------------------------------------ fur and tails
def fluff(mb, c, R, mat, seg=10, rings=6, tufts=0.18, rot=(0, 0, 0)):
    """A furry volume: an ellipsoid whose rings alternate in and out (tufts)."""
    def shape(p):
        a = math.atan2(p.y, p.x)
        k = 1.0 + tufts * (0.5 + 0.5 * math.sin(a * 7.0 + p.z * 60.0))
        return Vector((p.x * k, p.y * k, p.z))
    M = V.xform((0, 0, 0), rot) if tuple(rot) != (0, 0, 0) else None
    start = len(mb.v)
    shell(mb, (0, 0, 0), R, mat, Q.n(seg, 6), Q.n(rings, 4), shape=shape)
    for i in range(start, len(mb.v)):
        p = mb.v[i]
        if M is not None:
            p = M @ p
        mb.v[i] = p + Vector(c)


def bushy_tail(mb, pts, radii, mats, n=10, tufts=0.22):
    """Tail tube with a jagged (furry) profile; mats cycles per band (rings)."""
    pts = [Vector(p) for p in V.smooth(pts, 2)]
    rr = V.interp(radii, len(pts))
    rings = []
    m = len(pts)
    nn = Q.n(n, 6)
    N = None
    prev = None
    for i in range(m):
        T = (pts[min(i + 1, m - 1)] - pts[max(i - 1, 0)]).normalized()
        if N is None:
            N = V.perp(T)
        else:
            N = prev.rotation_difference(T) @ N
            N = (N - N.dot(T) * T).normalized()
        prev = T
        B = T.cross(N)
        r = rr[i]
        if r <= 1e-6:
            rings.append([pts[i]])
            continue
        ring = []
        for j in range(nn):
            a = j / nn * TAU
            k = 1.0 + tufts * (1.0 if (j + i) % 2 == 0 else -0.4)
            ring.append(pts[i] + (N * math.cos(a) + B * math.sin(a)) * r * k)
        rings.append(ring)
    bm = [mats[(i // 2) % len(mats)] for i in range(m)]
    V.rings_mesh(mb, rings, mats[0], band_mats=bm)


# ------------------------------------------------------------------ finishing
def build_parts(parts, F, tail_root=None):
    """parts: {name: MB}. Builds every part object at its joint origin."""
    origins = {
        "Body": F.pelvis, "Head": F.neck_c,
        "Thigh_L": F.side(F.hip, 1), "Thigh_R": F.side(F.hip, -1),
        "Shin_L": F.side(F.knee, 1), "Shin_R": F.side(F.knee, -1),
        "UpperArm_L": F.side(F.sh, 1), "UpperArm_R": F.side(F.sh, -1),
        "Forearm_L": F.side(F.el, 1), "Forearm_R": F.side(F.el, -1),
    }
    if tail_root is not None:
        origins["Tail"] = Vector(tail_root)
    objs = []
    for name, mb in parts.items():
        objs.append(mb.build(name, origin=origins[name]))
    return objs


def new_parts(tail=False):
    names = ["Body", "Head", "Thigh_L", "Thigh_R", "Shin_L", "Shin_R", "UpperArm_L", "UpperArm_R", "Forearm_L", "Forearm_R"]
    if tail:
        names.append("Tail")
    return {n: MB() for n in names}


def mats_std(skin_col, hair_col=(0.12, 0.08, 0.06), iris_col=(0.25, 0.16, 0.08), lip=(0.7, 0.42, 0.38)):
    return {
        "skin": C.material("Skin", skin_col, rough=0.55),
        "lip": C.material("SkinLip", lip, rough=0.45),
        "hair": C.material("Hair", hair_col, rough=0.6),
        "brow": C.material("Hair", hair_col, rough=0.6),
        "white": C.material("EyeWhite", (0.93, 0.92, 0.9), rough=0.25),
        "iris": C.material("Iris", iris_col, rough=0.3),
        "pupil": C.material("Pupil", (0.02, 0.02, 0.025), rough=0.2),
        "dark": C.material("Shadow", (0.08, 0.05, 0.05), rough=0.8),
        "glow": V.glow((0.45, 0.95, 1.0), 3.0),
    }


# ------------------------------------------------------------------ animal-folk and alien heads
class MuzzleSpec:
    def __init__(self, kind="fox", muzzle=0.5, ears="tall", ear_len=0.55, width=1.0, cheeks=True, mask=False):
        self.__dict__.update(locals())
        del self.__dict__["self"]


def animal_head(mb, F, S, M):
    """Animal-folk head: round skull, muzzle and lower jaw, nose, big eyes, cheek fur and ears.
    M: skin (fur), pale (muzzle / cheeks), dark, nose, iris, pupil, white, ear_in, mask (optional)."""
    hh = F.hh
    z0 = F.chin
    fur, pale = M["skin"], M.get("pale", M["skin"])
    R = Vector((0.36 * hh * S.width, 0.4 * hh, 0.42 * hh))
    c = Vector((0, 0.03 * hh, z0 + hh - R.z))

    def shape(p):
        h = (p.z + R.z) / (2 * R.z)
        y = p.y * (0.9 if p.y < 0 else 1.0)
        x = p.x * (0.86 + 0.14 * smoothstep(0.1, 0.5, h))
        return Vector((x, y, p.z))

    shell(mb, c, R, fur, Q.n(12, 10), Q.n(9, 7), shape=shape)
    L = S.muzzle * hh
    m0 = Vector((0, c.y - R.y * 0.62, z0 + 0.4 * hh))
    tip = Vector((0, m0.y - L, z0 + 0.3 * hh))
    mid = m0 * 0.5 + tip * 0.5 + Vector((0, 0, 0.02 * hh))
    V.tube(mb, [m0 + Vector((0, 0.06 * hh, 0.02 * hh)), m0, mid, tip],
           [0.2 * hh, 0.22 * hh, 0.15 * hh, 0.075 * hh], fur, n=Q.n(10, 6), sx=0.82, up=(0, 0, 1))
    j0 = Vector((0, c.y - R.y * 0.4, z0 + 0.13 * hh))
    jt = Vector((0, tip.y + 0.12 * L, z0 + 0.19 * hh))
    V.tube(mb, [j0, j0 * 0.5 + jt * 0.5 + Vector((0, 0, -0.03 * hh)), jt], [0.16 * hh, 0.12 * hh, 0.05 * hh], pale,
           n=Q.n(8, 6), sx=0.7, up=(0, 0, 1))
    # muzzle top patch (pale) for raccoon and fox; mouth line
    nose_c = tip + Vector((0, -0.03 * hh, 0.03 * hh))
    ell(mb, nose_c, (0.07 * hh, 0.05 * hh, 0.05 * hh), M["nose"], seg=6, rings=4)
    for s in (-1, 1):
        V.tube(mb, [jt + Vector((s * 0.02 * hh, -0.02 * hh, 0.035 * hh)), j0 * 0.4 + jt * 0.6 + Vector((s * 0.09 * hh, 0, 0.06 * hh)),
                    j0 * 0.75 + jt * 0.25 + Vector((s * 0.13 * hh, 0, 0.09 * hh))], [0.012 * hh, 0.012 * hh, 0.008 * hh],
               M["dark"], n=4)
    # cheeks and chin fur
    if S.cheeks:
        for s in (-1, 1):
            fluff(mb, Vector((s * 0.24 * hh, c.y - 0.14 * hh, z0 + 0.27 * hh)), Vector((0.12 * hh, 0.14 * hh, 0.13 * hh)), pale,
                  seg=7, rings=4, tufts=0.2)
    # eyes
    out = {}
    for s, nm in ((1, "l"), (-1, "r")):
        ec = Vector((s * 0.18 * hh * S.width, c.y - R.y * 0.82, z0 + 0.58 * hh))
        if S.mask:
            ell(mb, ec + Vector((s * 0.02 * hh, 0.02 * hh, -0.01 * hh)), (0.14 * hh, 0.06 * hh, 0.1 * hh), M["mask"], seg=8, rings=4,
                rot=(0, s * 0.3, 0))
        er = 0.068 * hh
        ell(mb, ec, (er, er * 0.8, er), M["iris"], seg=6, rings=4)
        ell(mb, ec + Vector((0, -er * 0.7, 0)), (er * 0.5, er * 0.18, er * 0.62), M["pupil"], seg=5, rings=3)
        ell(mb, ec + Vector((s * er * 0.3, -er * 0.85, er * 0.38)), er * 0.2, M["white"], seg=4, rings=3)
        out["eye_" + nm] = ec
        # brow tuft
        ell(mb, ec + Vector((s * 0.02 * hh, 0.0, 0.11 * hh)), (0.07 * hh, 0.035 * hh, 0.025 * hh), pale if S.mask else fur,
            seg=5, rings=3, rot=(0, -s * 0.25, 0))
    if S.mask:   # bandit band across the muzzle bridge
        ell(mb, Vector((0, c.y - R.y * 0.86, z0 + 0.55 * hh)), (0.08 * hh, 0.05 * hh, 0.06 * hh), M["mask"], seg=6, rings=4)
    # ears (material names contain "Ear": left out of the head height)
    ear_fur, ear_in = M["ear"], M["ear_in"]
    for s in (-1, 1):
        if S.ears == "round":
            b = Vector((s * 0.24 * hh, c.y + 0.04 * hh, z0 + 0.86 * hh))
            ell(mb, b + Vector((s * 0.03 * hh, 0, 0.1 * hh)), (0.11 * hh, 0.05 * hh, 0.12 * hh), ear_fur, seg=8, rings=5,
                rot=(0, s * 0.45, 0))
            ell(mb, b + Vector((s * 0.03 * hh, -0.03 * hh, 0.1 * hh)), (0.07 * hh, 0.03 * hh, 0.08 * hh), ear_in, seg=6, rings=4,
                rot=(0, s * 0.45, 0))
        else:
            lean = 0.35 if S.ears == "tall" else 0.12
            b = Vector((s * 0.17 * hh, c.y + 0.02 * hh, z0 + 0.88 * hh))
            top = b + Vector((s * lean * S.ear_len * hh, 0.08 * hh * S.ear_len, S.ear_len * hh))
            wide = 0.15 if S.ears == "tall" else 0.13
            pts = V.smooth([b, b * 0.5 + top * 0.5 + Vector((s * 0.01 * hh, 0, 0)), top], 2)[::1]
            radii = V.interp([wide * hh, wide * 0.95 * hh, 0.0] if S.ears == "tall" else
                             [wide * 0.7 * hh, wide * hh, wide * 0.4 * hh], len(pts))
            V.tube(mb, pts, radii, ear_fur, n=Q.n(6, 5), sx=1.0, sy=0.38, up=(-s, 0, 0))
            inner = [p + Vector((0, -0.03 * hh, 0)) for p in pts[:-1]]
            V.tube(mb, inner, [r * 0.6 for r in radii[:-1]], ear_in, n=Q.n(5, 4), sx=1.0, sy=0.2, up=(-s, 0, 0))
            if "tip" in M:
                V.tube(mb, pts[-3:], radii[-3:], M["tip"], n=Q.n(6, 5), sx=1.05, sy=0.42, up=(-s, 0, 0))
    out.update({"c": c, "R": R, "nose": nose_c})
    return out


def alien_head(mb, F, M, crest=True):
    """Tall smooth cranium, large dark almond eyes with glowing rims, nostril slits, a thin mouth."""
    hh = F.hh
    z0 = F.chin
    R = Vector((0.31 * hh, 0.45 * hh, 0.5 * hh))
    c = Vector((0, 0.06 * hh, z0 + R.z))

    def shape(p):
        h = (p.z + R.z) / (2 * R.z)
        k = 0.42 + 0.58 * smoothstep(0.0, 0.55, h)
        x = p.x * k * (1.0 + 0.12 * gauss(h - 0.78, 0.18))
        y = p.y * (0.82 if p.y < 0 else 1.0 + 0.3 * smoothstep(0.5, 0.95, h))
        if p.y > 0:
            y *= 1.0 - 0.45 * (1.0 - smoothstep(0.05, 0.45, h))
        front = max(0.0, -p.y / R.y)
        for s in (-1, 1):
            dx = (p.x - s * 0.42 * R.x) / (0.3 * R.x)
            dz = (h - 0.5) / 0.09
            y += 0.12 * R.y * math.exp(-(dx * dx + dz * dz)) * front
        return Vector((x, y, p.z))

    shell(mb, c, R, M["skin"], Q.n(16, 10), Q.n(12, 8), shape=shape)
    out = {}
    for s in (-1, 1):
        ec = Vector((s * 0.15 * hh, c.y - R.y * 0.62, z0 + 0.5 * hh))
        ell(mb, ec, (0.095 * hh, 0.05 * hh, 0.06 * hh), M["pupil"], seg=8, rings=5, rot=(0, s * 0.42, 0))
        ell(mb, ec + Vector((0, 0.006 * hh, 0)), (0.108 * hh, 0.045 * hh, 0.07 * hh), M["glow"], seg=8, rings=4, rot=(0, s * 0.42, 0))
        ell(mb, ec + Vector((s * 0.03 * hh, -0.04 * hh, 0.02 * hh)), 0.014 * hh, M["white"], seg=4, rings=3)
        # cheek markings
        V.tube(mb, [Vector((s * 0.2 * hh, c.y - R.y * 0.5, z0 + 0.36 * hh)), Vector((s * 0.24 * hh, c.y - R.y * 0.35, z0 + 0.26 * hh))],
               [0.012 * hh, 0.006 * hh], M["glow"], n=4)
        V.tube(mb, [Vector((s * 0.025 * hh, c.y - R.y * 0.8, z0 + 0.33 * hh)), Vector((s * 0.02 * hh, c.y - R.y * 0.8, z0 + 0.28 * hh))],
               [0.008 * hh, 0.004 * hh], M["dark"], n=4)
        out["eye_" + ("l" if s > 0 else "r")] = ec
    fbox(mb, Vector((0, c.y - R.y * 0.7, z0 + 0.16 * hh)), (0.12 * hh, 0.01 * hh, 0.008 * hh), M["dark"])
    if crest:
        for i, a in enumerate((-0.25, 0.0, 0.25)):
            p0 = c + Vector((math.sin(a) * R.x * 0.5, -R.y * 0.1, R.z * 0.93))
            p1 = c + Vector((math.sin(a) * R.x * 0.55, R.y * 0.75, R.z * 0.55))
            V.tube(mb, V.smooth([p0, p0 * 0.5 + p1 * 0.5 + Vector((0, 0, 0.04 * hh)), p1], 2),
                   [0.01 * hh, 0.03 * hh, 0.03 * hh, 0.02 * hh, 0.004 * hh], M["skin"], n=4)
    out.update({"c": c, "R": R})
    return out


# ================================================================== v4.2 detail kit (spec v4.2 §7)
# The v4 citizens read as wooden blocks: boxy torso sections, ten-sided limbs, paddle hands,
# flat-shaded boxes for pockets and packs. The functions below build the v4.2 citizens: round
# lofted bodies with cloth folds and seams, patch pockets, superellipsoid bags, hands with
# jointed fingers, sculpted faces (nose, lips, lids, ears), hair in clumps, laced shoes, furry
# animal heads and tails. bake_ao() then shades creases into the vertex colours (the crowd
# shader multiplies them in). The v4 functions above stay as they were (protagonists, colossi).

def _cr(rows, per):
    """Catmull-Rom resample of tuples (any length); row i lands on output index i * per."""
    P = [tuple(r) for r in rows]
    if per <= 1 or len(P) < 3:
        return P
    out = []
    for i in range(len(P) - 1):
        p0, p1, p2, p3 = P[max(i - 1, 0)], P[i], P[i + 1], P[min(i + 2, len(P) - 1)]
        for k in range(per):
            t = k / per
            t2, t3 = t * t, t * t * t
            out.append(tuple(0.5 * ((2 * b) + (-a + c) * t + (2 * a - 5 * b + 4 * c - d) * t2 + (-a + 3 * b - 3 * c + d) * t3)
                             for a, b, c, d in zip(p0, p1, p2, p3)))
    out.append(P[-1])
    return out


def sq(mb, c, size, mat, rot=(0, 0, 0), e=0.3, seg=12, rings=8):
    """Rounded box (superellipsoid) of full size `size`: e = 0.1 nearly a box .. 1 an ellipsoid."""
    hx, hy, hz = size[0] / 2, size[1] / 2, size[2] / 2
    seg, rings = Q.n(seg, 6), Q.n(rings, 4)

    def f(w, m):
        return math.copysign(abs(w) ** m, w)
    pts = []
    for i in range(rings + 1):
        v = -math.pi / 2 + math.pi * i / rings
        ring = []
        for j in range(seg):
            u = -math.pi + TAU * (j + 0.5) / seg
            ring.append(Vector((f(math.cos(v), e) * f(math.cos(u), e) * hx, f(math.cos(v), e) * f(math.sin(u), e) * hy,
                                f(math.sin(v), e) * hz)))
        if i in (0, rings):
            ring = [sum(ring, Vector()) / len(ring)]
        pts.append(ring)
    return V.rings_mesh(mb, pts, mat, M=V.xform(c, rot))


def loft42(mb, secs, mat, n=24, p=2.1, disp=None, per=2, cap0=True, cap1=True):
    """Vertical loft through sections [(cx, cy, z, hw, hd)] (bottom -> top), smoothed between them
    (Catmull-Rom, `per` rows per section). disp(z, a) -> outward offset in metres (folds); a is
    the angle about the section centre (0 = +X, -pi/2 = front)."""
    n = Q.n(n, 8)
    rows = _cr(secs, per)
    rings = []
    for cx, cy, z, w, d in rows:
        if w <= 1e-6:
            rings.append([Vector((cx, cy, z))])
            continue
        ring = []
        for j in range(n):
            a = math.pi / n + j / n * TAU
            ca, sa = math.cos(a), math.sin(a)
            x = math.copysign(abs(ca) ** (2 / p), ca) * w
            y = math.copysign(abs(sa) ** (2 / p), sa) * d
            off = disp(z, a) if disp else 0.0
            nrm = Vector((x / max(w * w, 1e-6), y / max(d * d, 1e-6), 0.0))
            nrm = nrm.normalized() if nrm.length > 1e-9 else Vector((ca, sa, 0))
            ring.append(Vector((cx + x, cy + y, z)) + nrm * off)
        rings.append(ring)
    return V.rings_mesh(mb, rings, mat, cap0, cap1)


def tube42(mb, pts, radii, mat, n=12, per=2, disp=None, up=None, sx=1.0, sy=1.0, cap0=True, cap1=True):
    """Smooth tapered tube (Catmull-Rom through pts, `per` rings per point); disp(t, a) -> radius
    factor - 1 (folds, muscles): t = 0..1 along the tube, a = angle of the ring vertex."""
    pts = V.smooth([Vector(p) for p in pts], per) if per > 1 and len(pts) > 2 else [Vector(p) for p in pts]
    rr = V.interp(list(radii), len(pts)) if isinstance(radii, (list, tuple)) else [radii] * len(pts)
    n = Q.n(n, 4)
    m = len(pts)
    prof = None
    if disp:
        def prof(j, i):
            return 1.0 + disp(i / max(1, m - 1), j / n * TAU)
    return V.tube(mb, pts, rr, mat, n=n, prof=prof, up=up, sx=sx, sy=sy, cap0=cap0, cap1=cap1)


def seam(mb, pts, mat, r=0.0035, n=4):
    """A stitched seam or piping: a thin tube along points lying on a garment."""
    if Q.lod:
        return None
    pts = [Vector(p) for p in pts]
    return V.tube(mb, V.smooth(pts, 2) if len(pts) > 2 else pts, r, mat, n=n, cap0=False, cap1=False)


def torso_line(secs, zs, a, out=0.0, k=1.0):
    """Points down (or up) a lofted garment at angle a for each height in zs, pushed `out`."""
    d = Vector((math.cos(a), math.sin(a), 0))
    return [torso_point(secs, z, a, k) + d * out for z in zs]


def torso_ring(secs, z, out=0.0, n=24, a0=-math.pi, a1=math.pi):
    """Points around a lofted garment at height z (angles a0..a1), pushed `out` metres outward."""
    pts = []
    for i in range(n + 1):
        a = a0 + (a1 - a0) * i / n
        pts.append(torso_point(secs, z, a) + Vector((math.cos(a), math.sin(a), 0)) * out)
    return pts


def patch(mb, secs, z0, z1, a_mid, half, mat, out=0.004, bulge=0.005, rim=None, rows=3, cols=4, flap=None, button=None):
    """A patch pocket (or panel) on a lofted garment: a curved slightly bulging panel from z0 to z1
    and a_mid +- half (radians about the torso), a stitched rim, an optional flap and button."""
    rows, cols = Q.n(rows, 2), Q.n(cols, 3)
    grid = []
    for i in range(rows + 1):
        u = i / rows
        z = z0 + (z1 - z0) * u
        row = []
        for j in range(cols + 1):
            v = j / cols
            a = a_mid - half + 2 * half * v
            p = torso_point(secs, z, a)
            d = Vector((math.cos(a), math.sin(a), 0))
            row.append(p + d * (out + bulge * math.sin(math.pi * u) * math.sin(math.pi * v)))
        grid.append(row)
    verts, faces = [], []
    for row in grid:
        verts.extend(row)
    for i in range(rows):
        for j in range(cols):
            a = i * (cols + 1) + j
            faces.append((a, a + 1, a + cols + 2, a + cols + 1))
    mb.add(verts, faces, mat)
    border = [grid[0][j] for j in range(cols + 1)] + [grid[i][cols] for i in range(1, rows + 1)] + \
             [grid[rows][j] for j in range(cols - 1, -1, -1)] + [grid[i][0] for i in range(rows - 1, -1, -1)]
    if Q.lod:
        return
    if rim is not None:
        V.tube(mb, border, 0.0026, rim, n=4, cap0=False, cap1=False)
    if flap is not None:
        fz = z1 + (z1 - z0) * 0.04
        fl = []
        for j in range(cols + 1):
            a = a_mid - half * 1.06 + 2 * half * 1.06 * j / cols
            p = torso_point(secs, fz, a)
            fl.append(p + Vector((math.cos(a), math.sin(a), 0)) * (out + 0.004))
        V.tube(mb, fl, [0.006 + 0.004 * math.sin(math.pi * j / cols) for j in range(cols + 1)], flap, n=5, sx=1.0, sy=0.45,
               up=(0, 0, 1))
    if button is not None:
        p = torso_point(secs, z1 - (z1 - z0) * 0.02, a_mid)
        ell(mb, p + Vector((math.cos(a_mid), math.sin(a_mid), 0)) * (out + 0.009), 0.0065, button, seg=6, rings=3)


def head42(mb, F, S, M):
    """A sculpted human head: skull with brow ridge, eye sockets, cheekbones, jaw angle and chin;
    eyeballs with iris, pupil, lids and a lash line; a lofted nose with wings and nostrils; full
    lips with a cupid's bow; ears with rim, bowl and lobe. Returns landmarks like human_head."""
    hh = F.hh
    skull_h = F.skull_top - F.chin
    R = Vector((0.335 * hh * S.width, 0.43 * hh * S.depth, skull_h / 2))
    c = Vector((0, 0.006 * F.H, F.chin + R.z))

    def shape(p):
        h = (p.z + R.z) / (2 * R.z)
        front = max(0.0, -p.y / R.y)
        side = min(1.0, abs(p.x) / R.x)
        k = S.jaw + (1 - S.jaw) * smoothstep(0.02, 0.5, h)
        x, y = p.x * k, p.y
        if p.y < 0:
            y *= 0.84 + 0.12 * smoothstep(0.62, 0.98, h)
        else:
            y *= 1.0 + 0.13 * gauss(h - 0.64, 0.18)                # occiput
            y *= 1.0 - 0.42 * (1.0 - smoothstep(0.08, 0.52, h))     # nape and jaw angle
        y -= 0.08 * R.y * front * gauss(h - 0.06, 0.07) * S.chin    # chin
        y -= 0.03 * R.y * front * gauss(h - 0.2, 0.08) * (1 - side)  # mouth area
        x *= 1.0 + 0.07 * gauss(h - 0.47, 0.08) * front * S.cheek   # cheekbones
        x *= 1.0 - 0.05 * gauss(h - 0.66, 0.08) * (1 - front)       # temples
        for s in (-1, 1):                                            # eye sockets
            dx = (p.x - s * 0.38 * R.x) / (0.25 * R.x)
            dz = (h - S.eye_h) / 0.08
            y += 0.085 * R.y * math.exp(-(dx * dx + dz * dz)) * front
        y -= 0.045 * R.y * front * gauss(h - (S.eye_h + 0.09), 0.04) * (1 - side * 0.6) * S.brow   # brow ridge
        z = p.z
        if h < 0.12 and p.y > -0.2 * R.y:
            z += (0.12 - h) * 0.5 * R.z * (1 - front)
        return Vector((x, y, z))

    shell(mb, c, R, M["skin"], Q.n(20, 10), Q.n(15, 8), shape=shape, a0=0.0)

    def surf(az_deg, h, push=0.0):
        v = math.acos(max(-1.0, min(1.0, 1 - 2 * h)))
        a = math.radians(az_deg)
        p = Vector((math.cos(a) * math.sin(v) * R.x, math.sin(a) * math.sin(v) * R.y, -math.cos(v) * R.z))
        q = shape(p)
        return c + q + q.normalized() * push

    def front_at(x, h):
        best, bd = None, 1e9
        for i in range(90):
            q = surf(-90 + math.copysign(i, x if x != 0 else 1), h)
            if abs(q.x - x) < bd:
                best, bd = q, abs(q.x - x)
        return best

    L = {"front_at": front_at}
    er = 0.06 * hh
    lash = M.get("dark")
    for s, nm in ((1, "l"), (-1, "r")):
        ex = s * 0.37 * R.x
        fz = c.z - R.z + 2 * R.z * S.eye_h
        ctr = Vector((ex, front_at(ex, S.eye_h).y + er * 0.55, fz))
        ell(mb, ctr, (er, er * 0.95, er * 0.92), M["white"], seg=9, rings=6)
        iris_c = ctr + Vector((0, -er * 0.86, 0))
        ell(mb, iris_c, (er * 0.5, er * 0.16, er * 0.5), M["iris"], seg=8, rings=3)
        ell(mb, iris_c + Vector((0, -er * 0.12, 0)), (er * 0.24, er * 0.07, er * 0.24), M["pupil"], seg=6, rings=3)
        # lids: upper cap over the top third, a thinner lower rim, a dark lash line on the upper edge
        shell(mb, ctr + Vector((0, -er * 0.05, er * 0.1)), Vector((er * 1.13, er * 1.1, er * 1.0)) * S.lid, M["skin"],
              Q.n(9, 6), Q.n(3, 2), v0=math.pi * 0.6, cap0=False)
        lid_pts = [ctr + Vector((s * er * k, -er * (0.92 - 0.25 * abs(k)), er * (0.34 - 0.1 * k * k))) for k in (-1.05, -0.5, 0, 0.5, 1.05)]
        if lash is not None and not Q.lod:
            V.tube(mb, lid_pts, [er * 0.06, er * 0.11, er * 0.11, er * 0.08, er * 0.03], lash, n=4, cap0=False, cap1=False)
        low = [ctr + Vector((s * er * k, -er * (0.86 - 0.3 * abs(k)), -er * (0.62 - 0.12 * k * k))) for k in (-0.95, -0.4, 0.2, 0.9)]
        if not Q.lod:
            V.tube(mb, low, er * 0.13, M["skin"], n=4)
        b0 = front_at(ex - s * er * 1.05, S.eye_h + 0.1) + Vector((0, -0.002, 0))
        b1 = front_at(ex + s * er * 0.2, S.eye_h + 0.125) + Vector((0, -0.003, 0))
        b2 = front_at(ex + s * er * 1.45, S.eye_h + 0.1) + Vector((0, -0.001, 0))
        V.tube(mb, V.smooth([b0, b1, b2], 2), [0.22 * er * S.brow, 0.3 * er * S.brow, 0.28 * er * S.brow, 0.2 * er * S.brow, 0.08 * er * S.brow],
               M["brow"], n=5, sx=0.42, up=(0, -1, 0))
        L["eye_" + nm] = ctr
    # nose: a loft from the root between the eyes to the tip, wings and nostrils
    nz = S.nose
    root = surf(-90, S.eye_h - 0.01, 0.0) + Vector((0, 0.006 * hh, 0))
    tip = surf(-90, 0.3, 0.0) + Vector((0, -0.055 * hh * nz, 0.0))
    mid = root.lerp(tip, 0.55) + Vector((0, -0.008 * hh * nz, 0))
    V.tube(mb, V.smooth([root, mid, tip], 2), [0.022 * hh, 0.026 * hh * nz, 0.03 * hh * nz, 0.034 * hh * nz, 0.032 * hh * nz],
           M["skin"], n=Q.n(7, 5), sx=1.0, sy=0.8, up=(0, -1, 0))
    ell(mb, tip + Vector((0, 0.008 * hh, -0.016 * hh)), (0.045 * hh * nz, 0.04 * hh, 0.036 * hh), M["skin"], seg=8, rings=5)
    for s in (-1, 1):
        ell(mb, tip + Vector((s * 0.047 * hh * nz, 0.03 * hh, -0.028 * hh)), (0.026 * hh, 0.03 * hh, 0.026 * hh), M["skin"], seg=6, rings=4)
        if not Q.lod:
            ell(mb, tip + Vector((s * 0.024 * hh, 0.018 * hh, -0.046 * hh)), (0.015 * hh, 0.014 * hh, 0.007 * hh), M["dark"], seg=5, rings=3)
    L["nose"] = tip
    # lips: upper with a cupid's bow, fuller lower lip, a dark parting line between them
    lip = M.get("lip", M["skin"])
    mw = 0.13 * hh
    up_pts, lo_pts, line = [], [], []
    for i in range(7):
        u = i / 6 - 0.5
        q = front_at(u * 2 * mw, 0.175)
        bow = 0.008 * hh * math.cos(u * math.pi * 3.0) * (1 - abs(u) * 2)
        up_pts.append(q + Vector((0, 0.002 * hh, 0.014 * hh + bow)))
        lo_pts.append(q + Vector((0, 0.003 * hh, -0.015 * hh)))
        line.append(q + Vector((0, -0.006 * hh * (1 - abs(u) * 1.6), 0.0)))
    V.tube(mb, up_pts, [0.004 * hh, 0.01 * hh, 0.014 * hh, 0.014 * hh, 0.014 * hh, 0.01 * hh, 0.004 * hh], lip, n=5, sx=0.6, up=(0, -1, 0))
    V.tube(mb, lo_pts, [0.004 * hh, 0.012 * hh * S.lips, 0.018 * hh * S.lips, 0.02 * hh * S.lips, 0.018 * hh * S.lips,
                        0.012 * hh * S.lips, 0.004 * hh], lip, n=5, sx=0.6, up=(0, -1, 0))
    if not Q.lod:
        V.tube(mb, line, 0.004 * hh, M["dark"], n=3, cap0=False, cap1=False)
    L["mouth"] = front_at(0, 0.175)
    # ears: rim (helix) curling round a darker bowl, a lobe
    if S.ears:
        for s in (-1, 1):
            ec = surf(-90 + s * 90 - s * 6, 0.47, 0.0) + Vector((s * 0.006 * hh, 0.02 * hh, 0))
            out = Vector((s, 0.12, 0)).normalized()
            ell(mb, ec + out * 0.01 * hh, (0.028 * hh, 0.07 * hh, 0.11 * hh), M.get("lip", M["dark"]), seg=6, rings=4,
                rot=(0.1, 0, -s * 0.15))
            rim = []
            for k in range(7):
                a = -0.5 * math.pi + k / 6 * 1.45 * math.pi
                rim.append(ec + out * 0.03 * hh + Vector((0, math.cos(a) * 0.075 * hh, math.sin(a) * 0.13 * hh + 0.01 * hh)))
            V.tube(mb, rim, V.interp([0.018 * hh, 0.026 * hh, 0.026 * hh, 0.02 * hh, 0.006 * hh], len(rim)), M["skin"], n=4)
            ell(mb, ec + out * 0.02 * hh + Vector((0, 0.01 * hh, -0.12 * hh)), (0.022 * hh, 0.03 * hh, 0.038 * hh), M["skin"], seg=6, rings=4)
            L["ear_" + ("l" if s > 0 else "r")] = ec
    L.update({"c": c, "R": R, "surf": surf, "shape": shape})
    hair42(mb, F, S, M, c, R, shape)
    if S.beard:
        beard(mb, F, S, M, surf)
    return L


def hair42(mb, F, S, M, c, R, shape, seed=3):
    """Hair as a cap with sculpted clumps: tapered flattened locks laid over the skull from the
    crown and the part line down to the hairline (crop, bun, pony, swept); buzz is the cap alone;
    wrap is a cloth head wrap of climbing bands and a knot."""
    import random
    rnd = random.Random(seed)
    style = S.hair
    if style in (None, "none"):
        return
    hm = M[S.hair_mat] if S.hair_mat in M else M["hair"]
    hh = F.hh
    if style == "wrap":
        hm = M["wrap"]
    thick = {"buzz": 0.012, "crop": 0.03, "bun": 0.026, "pony": 0.026, "curly": 0.06, "swept": 0.04, "wrap": 0.06}.get(style, 0.03) * hh
    front_h = {"swept": 0.8, "buzz": 0.84, "curly": 0.78, "wrap": 0.7}.get(style, 0.8)

    def edge(a):
        f = max(0.0, -math.sin(a))
        b = max(0.0, math.sin(a))
        h = 0.62 * (1 - f - b) + front_h * f + (0.3 if style != "buzz" else 0.4) * b
        return math.acos(max(-1.0, min(1.0, 1 - 2 * h)))

    def scalp(az, h, lift):
        v = math.acos(max(-1.0, min(1.0, 1 - 2 * h)))
        p = Vector((math.cos(az) * math.sin(v) * R.x, math.sin(az) * math.sin(v) * R.y, -math.cos(v) * R.z))
        q = shape(p)
        return c + q + q.normalized() * lift

    def hshape(p):
        q = shape(p)
        h = (p.z + R.z) / (2 * R.z)
        lo = 0.75 if style == "wrap" else 0.25
        return q + q.normalized() * (thick * (lo + (1 - lo) * smoothstep(0.3, 0.75, h)) * 0.55 + 0.0015)

    shell(mb, c, R, hm, Q.n(18, 10), Q.n(5, 3), shape=hshape, bottom_fn=edge, a0=0.0, cap0=False)
    if style == "wrap":   # wrapped cloth: overlapping bands that climb round the head, and a knot
        for b in range(4):
            pts = []
            for k in range(13):
                az = -math.pi / 2 + k / 12 * TAU + b * 0.7
                h = 0.66 + 0.06 * b + 0.05 * math.sin(az + b)
                pts.append(scalp(az, min(h, 0.93), thick * (0.75 + 0.1 * b)))
            V.tube(mb, pts, thick * 0.45, hm, n=Q.n(6, 4), sx=0.55, cap0=False, cap1=False)
        kc = scalp(math.pi / 2 + 0.4, 0.62, thick * 1.2)
        ell(mb, kc, (0.11 * hh, 0.09 * hh, 0.1 * hh), hm, seg=8, rings=5)
        V.tube(mb, [kc, kc + Vector((0.02 * hh, 0.1 * hh, -0.18 * hh)), kc + Vector((0.05 * hh, 0.12 * hh, -0.42 * hh))],
               [0.05 * hh, 0.045 * hh, 0.02 * hh], hm, n=5, sx=0.4, up=(0, 1, 0))
        return
    if style == "buzz":
        return
    n_locks = 0 if Q.lod else {"crop": 18, "swept": 18, "bun": 15, "pony": 15, "curly": 0}.get(style, 16)
    part = -0.35 if style in ("swept", "crop") else 0.0
    for i in range(n_locks):
        az = -math.pi / 2 + (i + rnd.uniform(-0.3, 0.3)) / n_locks * TAU
        f = max(0.0, -math.sin(az))
        b = max(0.0, math.sin(az))
        h_end = 0.62 * (1 - f - b) + front_h * f + 0.32 * b + rnd.uniform(-0.02, 0.02)
        p0 = scalp(az + (part if f > 0.3 else 0.0) * 0.2, 0.97, thick * 0.6)
        p1 = scalp(az, 0.85, thick * 0.95)
        p2 = scalp(az + rnd.uniform(-0.08, 0.08), (0.85 + h_end) * 0.5, thick * 0.9)
        p3 = scalp(az + rnd.uniform(-0.1, 0.1) + (0.25 if style == "swept" and f > 0.3 else 0.0), h_end - 0.02, thick * 0.4)
        w = thick * rnd.uniform(0.9, 1.25)
        V.tube(mb, [p0, p1, p2, p3], [w * 0.55, w, w * 0.8, 0.0], hm, n=Q.n(5, 4), sx=0.42, up=(c - p1).normalized())
    if style == "curly":
        for i in range(40):
            ell(mb, scalp(rnd.uniform(-math.pi, math.pi), rnd.uniform(0.62, 0.98), thick * 0.8), thick * rnd.uniform(0.45, 0.7), hm,
                seg=6, rings=4)
    if style == "bun":
        bc = c + Vector((0, R.y * 0.78, R.z * 0.6))
        ell(mb, bc, (0.15 * hh, 0.14 * hh, 0.14 * hh), hm, seg=10, rings=7)
    if style == "pony":
        p0 = c + Vector((0, R.y * 0.92, R.z * 0.35))
        V.tube(mb, V.smooth([p0, p0 + Vector((0, 0.1 * hh, -0.22 * hh)), p0 + Vector((0, 0.07 * hh, -0.62 * hh)),
                             p0 + Vector((0, 0.02 * hh, -0.85 * hh))], 2),
               [0.06 * hh, 0.085 * hh, 0.09 * hh, 0.08 * hh, 0.06 * hh, 0.04 * hh, 0.0], hm, n=Q.n(7, 5))


def hand42(mb, F, s, wrist, mats, fingers=4, paw=False, length=1.0, curl=0.3, width=1.0, spread=0.06):
    """A relaxed hand hanging at the side (palm toward the body, thumb to the front): a rounded
    palm with a thumb mound, knuckles, jointed fingers (three phalanges each, curling more
    toward the tips) and an opposed thumb. paw=True: shorter, thicker digits with pads."""
    H = F.H
    skin = mats["skin"]
    L = 0.108 * H * length
    W = 0.05 * H * width
    T = 0.021 * H
    pl = 0.5 * L
    w = Vector(wrist)
    inward = Vector((-s, 0, 0))
    secs = []
    for t, kw, kt, dy in ((0.0, 0.66, 0.82, 0.0), (0.25, 0.92, 1.0, -0.06), (0.55, 1.0, 1.0, -0.02), (0.85, 1.0, 0.9, 0.0), (1.0, 0.94, 0.72, 0.0)):
        secs.append((w.x + inward.x * T * 0.18 * t, w.y + dy * W, w.z - t * pl, T * 0.5 * kt, W * 0.5 * kw))
    rings = []
    for cx, cy, z, hw, hd in reversed(secs):
        rings.append(V.section((cx, cy, z), (1, 0, 0), (0, 1, 0), hw, hd, Q.n(10, 6), 2.2))
    V.rings_mesh(mb, rings, skin)
    ell(mb, Vector((w.x + inward.x * T * 0.45, w.y - W * 0.3, w.z - pl * 0.35)), (T * 0.3, W * 0.22, pl * 0.3), skin, seg=6, rings=4)
    base_z = w.z - pl
    fl = (L - pl) * (0.82 if paw else 1.0)
    for i in range(fingers):
        f = (i + 0.5) / fingers
        y = w.y + (f - 0.5) * W * 0.84
        ln = fl * (0.84 + 0.16 * math.sin(math.pi * f)) * (0.9 if i == fingers - 1 else 1.0)
        r = W / fingers * 0.5 * (1.08 if paw else 0.86)
        p = Vector((w.x + inward.x * T * 0.12, y, base_z + 0.004 * H))
        d = Vector((0, (f - 0.5) * spread, -1)).normalized()
        pts = [p]
        bend = 0.0
        for seg_len, cv in ((0.46, 0.35), (0.3, 0.55), (0.24, 0.6)):
            bend += curl * cv
            p = p + (d + inward * math.sin(bend) * 1.2).normalized() * ln * seg_len
            pts.append(p)
        V.tube(mb, pts, [r * 1.12, r * 0.98, r * 0.9, r * 0.74], skin, n=Q.n(6, 4))
        if paw:
            ell(mb, pts[-1] + inward * r * 0.5, (r * 0.55, r * 0.7, r * 0.6), mats.get("pad", skin), seg=5, rings=3)
    t0 = Vector((w.x + inward.x * T * 0.3, w.y - W * 0.4, w.z - pl * 0.3))
    t1 = t0 + Vector((inward.x * 0.004 * H, -0.008 * H, -0.013 * H))
    t2 = t1 + Vector((inward.x * 0.005 * H, -0.003 * H, -0.012 * H))
    t3 = t2 + Vector((inward.x * 0.004 * H, 0.001 * H, -0.009 * H))
    rt = W * 0.12
    V.tube(mb, [t0, t1, t2, t3], [rt * 1.3, rt * 1.05, rt * 0.92, rt * 0.62], skin, n=Q.n(6, 4))


def shoe42(mb, F, s, mats, style="boot", scale=1.0, sole_h=None):
    """A shoe: a rounded upper on a sole, a toe-cap seam and laces (boot: a shaft and a padded
    collar). paw / long: a bare animal foot with toes, claws and pads."""
    H = F.H * scale
    a = F.side(F.ank, s)
    up = mats["upper"]
    sole = mats.get("sole", up)
    sh = 0.014 * H if sole_h is None else sole_h
    rows = [(0.042, 0.032, 0.021, 0.026), (0.03, 0.04, 0.03, 0.035), (0.012, 0.045, 0.033, 0.041), (-0.012, 0.04, 0.035, 0.036),
            (-0.04, 0.032, 0.036, 0.029), (-0.07, 0.025, 0.037, 0.022), (-0.094, 0.02, 0.033, 0.017), (-0.108, 0.018, 0.024, 0.013),
            (-0.116, 0.017, 0.012, 0.009)]
    if style == "long":
        rows = [(r[0] * (1.5 if r[0] < 0 else 1.0), r[1] * 0.8, r[2] * 0.92, r[3] * 0.85) for r in rows]
    if style == "paw":
        rows = [(r[0] * 0.92, r[1] * 0.85, r[2] * 1.05, r[3] * 0.9) for r in rows]
    bare = style in ("paw", "long")
    rings = []
    for y, z, hw, hz in rows:
        cc = Vector((a.x, a.y + y * H, z * H if bare else sh + z * H * 0.9))
        rings.append(V.section(cc, (1, 0, 0), (0, 0, 1), hw * H, hz * H, Q.n(12, 6), 2.1))
    V.rings_mesh(mb, rings, up)
    toe_y = a.y + rows[-1][0] * H
    heel_y = a.y + rows[0][0] * H
    if bare:
        pad = mats.get("pad", up)
        claw = mats.get("claw", pad)
        for i in range(4):
            f = (i + 0.5) / 4 - 0.5
            tc = Vector((a.x + f * 0.052 * H, toe_y + 0.014 * H, 0.012 * H))
            ell(mb, tc, (0.01 * H, 0.014 * H, 0.012 * H), up, seg=6, rings=4)
            ell(mb, tc + Vector((0, -0.012 * H, -0.004 * H)), (0.004 * H, 0.006 * H, 0.004 * H), claw, seg=4, rings=3)
        ell(mb, Vector((a.x, toe_y + 0.036 * H, 0.003 * H)), (0.023 * H, 0.017 * H, 0.004 * H), pad, seg=6, rings=3)
        ell(mb, Vector((a.x, heel_y - 0.012 * H, 0.003 * H)), (0.015 * H, 0.013 * H, 0.004 * H), pad, seg=6, rings=3)
        return toe_y, heel_y
    outline = []
    m = Q.n(16, 10)
    for i in range(m):
        t = i / m * TAU
        yy = 0.5 - 0.5 * math.cos(t)
        y = heel_y + 0.006 * H + (toe_y - heel_y - 0.004 * H) * yy
        k = 0.64 + 0.38 * smoothstep(0.2, 0.75, yy) - 0.1 * gauss(yy - 0.42, 0.12) - 0.2 * smoothstep(0.9, 1.0, yy)
        outline.append((a.x + math.sin(t) * 0.039 * H * k, y))
    with flat(mb):
        V.prism(mb, outline, 0.0, sh, sole)
    cap = []
    for k in range(9):
        ang = math.pi * (0.1 + 0.8 * k / 8)
        cap.append(Vector((a.x + math.cos(ang) * 0.035 * H, a.y - 0.066 * H - math.sin(ang) * 0.012 * H, sh + 0.026 * H + math.sin(ang) * 0.008 * H)))
    if not Q.lod:
        V.tube(mb, cap, 0.0022 * H, mats.get("seam", sole), n=3, cap0=False, cap1=False)
    lace = mats.get("lace", sole)
    for k in range(0 if Q.lod else 3):
        y0 = a.y - 0.012 * H - k * 0.016 * H
        z0 = sh + 0.074 * H - k * 0.009 * H
        V.tube(mb, [Vector((a.x - 0.017 * H, y0 + 0.004 * H, z0)), Vector((a.x, y0 - 0.003 * H, z0 + 0.004 * H)),
                    Vector((a.x + 0.017 * H, y0 - 0.006 * H, z0))], 0.0028 * H, lace, n=4)
    if style == "boot":
        top = a + Vector((0, 0.004 * H, 0.1 * H))
        tube42(mb, [a + Vector((0, 0.008 * H, 0.03 * H)), a + Vector((0, 0.006 * H, 0.065 * H)), top],
               [0.036 * H, 0.033 * H, 0.032 * H], up, n=12, per=1, cap0=False, cap1=False,
               disp=lambda t, ang: 0.05 * math.sin(ang * 3.0 + 1.0) * t)
        V.tube(mb, [top + Vector((0, 0, -0.008 * H)), top + Vector((0, 0, 0.006 * H))], [0.0345 * H, 0.0345 * H],
               mats.get("cuff", sole), n=Q.n(12, 6), cap0=False, cap1=False)
    return toe_y, heel_y


def fold_ring(t, a, at, amp=0.06, width=0.12, phase=0.0):
    """Ring folds round a sleeve or trouser leg near t = at (a radius factor - 1)."""
    g = math.exp(-((t - at) / width) ** 2)
    return amp * g * (0.55 + 0.45 * math.sin(t * 38.0 + a * 1.0 + phase)) * (0.7 + 0.3 * math.cos(a * 2.0 + phase))


def fur_shell(mb, c, R, mat, seg=14, rings=10, tufts=0.12, shape=None, seed=0.0):
    """An ellipsoid with a furry outline: tufts that stick out most round the middle."""
    def sh(p):
        q = shape(p) if shape else p
        a = math.atan2(q.y, q.x)
        h = (p.z + R.z) / (2 * R.z)
        k = 1.0 + tufts * max(0.0, math.sin(a * 9.0 + p.z * 70.0 + seed)) * (0.4 + 0.6 * math.sin(math.pi * h))
        return Vector((q.x * k, q.y * k, q.z))
    return shell(mb, c, R, mat, Q.n(seg, 8), Q.n(rings, 6), shape=sh)


def fur_tail(mb, pts, radii, mats, band=None, tufts=8, seg=8):
    """A bushy tail: a smooth core with rings of pointed fur tufts swept back along it; band(t)
    picks the material index (raccoon rings, a fox's white tip)."""
    pts = [Vector(p) for p in V.smooth([Vector(p) for p in pts], 2)]
    rr = V.interp(list(radii), len(pts))
    m = len(pts)
    bm = [mats[band(i / (m - 1)) if band else 0] for i in range(m)]
    rings = []
    N = None
    prev = None
    nn = Q.n(seg, 6)
    for i in range(m):
        T = (pts[min(i + 1, m - 1)] - pts[max(i - 1, 0)]).normalized()
        if N is None:
            N = V.perp(T)
        else:
            N = prev.rotation_difference(T) @ N
            N = (N - N.dot(T) * T).normalized()
        prev = T
        B = T.cross(N)
        if rr[i] <= 1e-6:
            rings.append([pts[i]])
            continue
        # a soft core whose outline ripples like fur
        rings.append([pts[i] + (N * math.cos(j / nn * TAU) + B * math.sin(j / nn * TAU)) * rr[i] * (0.9 + 0.1 * ((i + j) % 2))
                      for j in range(nn)])
        if 0 < i < m - 1 and i % 2 == 1 and not Q.lod:
            for j in range(tufts):   # flat locks lying on the tail, swept toward the tip
                a = (j + 0.5 * ((i // 2) % 2)) / tufts * TAU
                d = N * math.cos(a) + B * math.sin(a)
                base = pts[i] + d * rr[i] * 0.78 - T * rr[i] * 0.4
                tip = pts[i] + d * rr[i] * 0.98 + T * rr[i] * 1.5
                V.tube(mb, [base, base.lerp(tip, 0.5) + d * rr[i] * 0.16, tip], [rr[i] * 0.34, rr[i] * 0.26, 0.0], bm[i], n=4, cap0=False,
                       sx=0.4, up=d)
    V.rings_mesh(mb, rings, bm[0], band_mats=bm)
    return pts


def animal_head42(mb, F, S, M):
    """A furry animal-folk head: a tufted skull, a cheek and chin ruff, a lofted muzzle with a soft
    nose, nostrils, a mouth line and whisker pads, eyes with lids and a catch light, brow tufts and
    furry ears with pale insides. M as animal_head."""
    hh = F.hh
    z0 = F.chin
    fur, pale = M["skin"], M.get("pale", M["skin"])
    R = Vector((0.36 * hh * S.width, 0.4 * hh, 0.42 * hh))
    c = Vector((0, 0.03 * hh, z0 + hh - R.z))

    def shape(p):
        h = (p.z + R.z) / (2 * R.z)
        y = p.y * (0.9 if p.y < 0 else 1.0)
        x = p.x * (0.86 + 0.14 * smoothstep(0.1, 0.5, h))
        if p.y > 0:
            y += 0.06 * R.y * gauss(h - 0.62, 0.15)
        return Vector((x, y, p.z))

    fur_shell(mb, c, R, fur, seg=20, rings=14, tufts=0.07, shape=shape)
    L = S.muzzle * hh
    m0 = Vector((0, c.y - R.y * 0.62, z0 + 0.4 * hh))
    tip = Vector((0, m0.y - L, z0 + 0.3 * hh))
    mid = m0 * 0.5 + tip * 0.5 + Vector((0, 0, 0.02 * hh))
    tube42(mb, [m0 + Vector((0, 0.07 * hh, 0.03 * hh)), m0, mid, tip], [0.2 * hh, 0.22 * hh, 0.15 * hh, 0.08 * hh], fur, n=14, per=2,
           sx=0.8, up=(0, 0, 1))
    j0 = Vector((0, c.y - R.y * 0.4, z0 + 0.13 * hh))
    jt = Vector((0, tip.y + 0.12 * L, z0 + 0.19 * hh))
    tube42(mb, [j0, j0 * 0.5 + jt * 0.5 + Vector((0, 0, -0.03 * hh)), jt], [0.16 * hh, 0.12 * hh, 0.05 * hh], pale, n=10, per=2,
           sx=0.7, up=(0, 0, 1))
    for s in (-1, 1):   # whisker pads with dots
        ell(mb, tip + Vector((s * 0.05 * hh, 0.06 * hh, -0.02 * hh)), (0.06 * hh, 0.07 * hh, 0.05 * hh), pale, seg=7, rings=5)
        for k in range(3):
            ell(mb, tip + Vector((s * (0.075 + 0.012 * k) * hh, (0.04 + 0.022 * k) * hh, (-0.005 - 0.014 * k) * hh)), 0.007 * hh,
                M["dark"], seg=4, rings=3)
    nose_c = tip + Vector((0, -0.03 * hh, 0.03 * hh))
    sq(mb, nose_c, (0.13 * hh, 0.09 * hh, 0.085 * hh), M["nose"], e=0.55, seg=10, rings=6)
    for s in (-1, 1):
        ell(mb, nose_c + Vector((s * 0.03 * hh, -0.04 * hh, -0.01 * hh)), (0.014 * hh, 0.01 * hh, 0.01 * hh), M["dark"], seg=4, rings=3)
    V.tube(mb, [nose_c + Vector((0, -0.01 * hh, -0.04 * hh)), nose_c + Vector((0, -0.005 * hh, -0.07 * hh))], 0.006 * hh, M["dark"], n=3)
    for s in (-1, 1):
        V.tube(mb, V.smooth([nose_c + Vector((0, -0.005 * hh, -0.07 * hh)), jt + Vector((s * 0.05 * hh, -0.01 * hh, 0.03 * hh)),
                             j0 * 0.6 + jt * 0.4 + Vector((s * 0.11 * hh, 0, 0.07 * hh))], 2), 0.007 * hh, M["dark"], n=3)
    if S.cheeks:
        for s in (-1, 1):
            fluff(mb, Vector((s * 0.23 * hh, c.y - 0.1 * hh, z0 + 0.26 * hh)), Vector((0.1 * hh, 0.12 * hh, 0.11 * hh)), pale,
                  seg=9, rings=5, tufts=0.22, rot=(0.3, 0, -s * 0.35))
    fluff(mb, Vector((0, c.y + 0.02 * hh, z0 + 0.08 * hh)), Vector((0.2 * hh, 0.14 * hh, 0.09 * hh)), pale, seg=9, rings=4, tufts=0.3)
    out = {}
    for s, nm in ((1, "l"), (-1, "r")):
        ec = Vector((s * 0.18 * hh * S.width, c.y - R.y * 0.8, z0 + 0.58 * hh))
        if S.mask:
            ell(mb, ec + Vector((s * 0.02 * hh, 0.025 * hh, -0.012 * hh)), (0.15 * hh, 0.06 * hh, 0.105 * hh), M["mask"], seg=9, rings=5,
                rot=(0, s * 0.3, 0))
        er = 0.068 * hh
        ell(mb, ec, (er, er * 0.8, er), M["iris"], seg=8, rings=5)
        ell(mb, ec + Vector((0, -er * 0.7, 0)), (er * 0.52, er * 0.18, er * 0.64), M["pupil"], seg=6, rings=3)
        ell(mb, ec + Vector((s * er * 0.32, -er * 0.86, er * 0.38)), er * 0.18, M["white"], seg=4, rings=3)
        shell(mb, ec + Vector((0, -er * 0.02, er * 0.12)), Vector((er * 1.12, er * 0.95, er * 0.98)), fur, Q.n(8, 6), Q.n(3, 2),
              v0=math.pi * 0.62, cap0=False)
        out["eye_" + nm] = ec
        V.tube(mb, [ec + Vector((-s * 0.06 * hh, -0.01 * hh, 0.1 * hh)), ec + Vector((s * 0.01 * hh, -0.02 * hh, 0.125 * hh)),
                    ec + Vector((s * 0.08 * hh, 0.0, 0.11 * hh))], [0.02 * hh, 0.03 * hh, 0.012 * hh], pale if S.mask else fur, n=5,
               sx=0.5, up=(0, -1, 0))
    if S.mask:
        ell(mb, Vector((0, c.y - R.y * 0.86, z0 + 0.55 * hh)), (0.08 * hh, 0.05 * hh, 0.06 * hh), M["mask"], seg=7, rings=4)
    ear_fur, ear_in = M["ear"], M["ear_in"]
    for s in (-1, 1):
        if S.ears == "round":
            b = Vector((s * 0.24 * hh, c.y + 0.04 * hh, z0 + 0.86 * hh))
            fur_shell(mb, b + Vector((s * 0.03 * hh, 0, 0.1 * hh)), Vector((0.11 * hh, 0.05 * hh, 0.12 * hh)), ear_fur, seg=10, rings=6, tufts=0.1)
            ell(mb, b + Vector((s * 0.03 * hh, -0.035 * hh, 0.1 * hh)), (0.07 * hh, 0.025 * hh, 0.08 * hh), ear_in, seg=7, rings=4,
                rot=(0, s * 0.45, 0))
        else:
            lean = 0.35 if S.ears == "tall" else 0.12
            b = Vector((s * 0.17 * hh, c.y + 0.02 * hh, z0 + 0.88 * hh))
            top = b + Vector((s * lean * S.ear_len * hh, 0.08 * hh * S.ear_len, S.ear_len * hh))
            wide = 0.15 if S.ears == "tall" else 0.13
            pts = V.smooth([b, b * 0.5 + top * 0.5 + Vector((s * 0.012 * hh, 0, 0)), top], 3)
            radii = V.interp([wide * hh, wide * 0.95 * hh, 0.0] if S.ears == "tall" else [wide * 0.7 * hh, wide * hh, wide * 0.4 * hh], len(pts))
            V.tube(mb, pts, radii, ear_fur, n=Q.n(8, 5), sx=1.0, sy=0.36, up=(-s, 0, 0))
            inner = [p + Vector((0, -0.032 * hh, 0)) for p in pts[:-1]]
            V.tube(mb, inner, [r * 0.62 for r in radii[:-1]], ear_in, n=Q.n(6, 4), sx=1.0, sy=0.18, up=(-s, 0, 0))
            for k in range(0 if Q.lod else 3):   # fur tufts inside the ear
                p = inner[1 + k]
                V.tube(mb, [p, p + Vector((-s * 0.02 * hh, -0.03 * hh, 0.06 * hh))], [radii[1 + k] * 0.25, 0.0], M.get("ear_tuft", ear_in), n=4)
            if "tip" in M:
                V.tube(mb, pts[-4:], radii[-4:], M["tip"], n=Q.n(8, 5), sx=1.05, sy=0.4, up=(-s, 0, 0))
    out.update({"c": c, "R": R, "nose": nose_c})
    return out


def bake_ao(objs, rays=24, dist=0.16, strength=0.7, floor=0.45, name="Col", near=None):
    """Ambient occlusion per vertex into a colour attribute (r = g = b = shade): rays over the
    hemisphere round each vertex normal against all `objs` together (an arm darkens the torso
    beside it, folds and seams darken their creases). Deterministic (a fixed ray set)."""
    import bmesh
    import bpy
    from mathutils.bvhtree import BVHTree
    bpy.context.view_layer.update()   # the parts' matrix_world (each built at its joint origin)
    bm = bmesh.new()
    for o in objs:
        me = o.data.copy()
        me.transform(o.matrix_world)
        bm.from_mesh(me)
        bpy.data.meshes.remove(me)
    tree = BVHTree.FromBMesh(bm)
    bm.free()
    golden = math.pi * (3 - math.sqrt(5))
    dirs = []
    for k in range(rays):   # cosine-weighted hemisphere (Fibonacci)
        u = (k + 0.5) / rays
        r = math.sqrt(u)
        a = k * golden
        dirs.append(Vector((r * math.cos(a), r * math.sin(a), math.sqrt(max(0.0, 1 - u)))))
    for o in objs:
        me = o.data
        mw = o.matrix_world
        reach = (near or {}).get(o.name, dist)   # e.g. a face: only its own creases, not the collar below
        nm = mw.to_3x3().inverted().transposed()
        attr = me.color_attributes.get(name) or me.color_attributes.new(name, "BYTE_COLOR", "POINT")
        me.color_attributes.active_color = attr
        vals = []
        for v in me.vertices:
            p = mw @ v.co
            n = (nm @ v.normal).normalized()
            t = n.orthogonal().normalized()
            b = n.cross(t)
            hit = 0.0
            for d in dirs:
                loc, _, _, dd = tree.ray_cast(p + n * 0.0012, (t * d.x + b * d.y + n * d.z).normalized(), reach)
                if loc is not None:
                    hit += 1.0 - 0.5 * (dd / reach) ** 2
            vals.append(max(floor, 1.0 - strength * hit / rays))
        for i, ao in enumerate(vals):
            attr.data[i].color = (ao, ao, ao, 1.0)
