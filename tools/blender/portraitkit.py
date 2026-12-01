"""Render-only geometry for the v4.2 portraits (spec v4.2 §2, T11): mesh helpers (SDF meshing,
tubes, lathes, swept cloth bands with knit coordinates) and the parametric human head (Head): a
smooth radial base built to anthropometric landmarks with SDF features on top, a face of its own
for every character. Used by gen_v42_portraits.py; nothing here is exported to the game.

Frame: metres, +Z up, the face looks toward -Y (the camera side), the character's left is +X.
The head's eye line is z = 0; the chin is near z = -0.115, the crown near z = +0.12.
Deterministic: every random choice comes from a seeded numpy generator.
"""
import math

import bpy
import numpy as np

import sdfkit as S
from sdfkit import cap, chain, ell, smax, smin, sph

F = np.float64


def clamp01(x):
    return np.clip(x, 0.0, 1.0)


def sstep(a, b, x):
    t = clamp01((x - a) / (b - a))
    return t * t * (3 - 2 * t)


def gauss(x, s):
    return np.exp(-(x / s) ** 2)


# ================================================================== Blender mesh helpers
def make_mesh(name, verts, faces, mat=None, smooth=True, link=True):
    """A mesh object from (V,3) verts and (Q,k) faces (all faces the same size)."""
    me = bpy.data.meshes.new(name)
    verts = np.asarray(verts, dtype=np.float32)
    faces = np.asarray(faces, dtype=np.int64)
    k = faces.shape[1]
    me.vertices.add(len(verts))
    me.vertices.foreach_set("co", verts.ravel())
    me.loops.add(faces.size)
    me.loops.foreach_set("vertex_index", faces.ravel().astype(np.int32))
    me.polygons.add(len(faces))
    me.polygons.foreach_set("loop_start", (np.arange(len(faces)) * k).astype(np.int32))
    me.update(calc_edges=True)
    me.validate(clean_customdata=False)
    if smooth:
        me.shade_smooth()
    ob = bpy.data.objects.new(name, me)
    if link:
        bpy.context.scene.collection.objects.link(ob)
    if mat is not None:
        ob.data.materials.append(mat)
    return ob


def add_vcol(ob, name, values):
    """A per-point float colour attribute (the shader reads it with an Attribute node)."""
    me = ob.data
    a = me.attributes.new(name, "FLOAT", "POINT")
    a.data.foreach_set("value", np.asarray(values, dtype=np.float32))
    return a


def sdf_object(name, fn, lo, hi, h, mat=None, smooth_iters=2, subdiv=1):
    verts, quads = S.mesh_sdf(fn, lo, hi, h, smooth=smooth_iters)
    ob = make_mesh(name, verts, quads, mat)
    if subdiv:
        m = ob.modifiers.new("sub", "SUBSURF")
        m.levels = 0
        m.render_levels = subdiv
    return ob, verts, quads




def tube(name, pts, radius, mat, n=12, closed=False, profile=None, twist_up=(0, 0, 1)):
    """A tube mesh along pts (list of 3-vectors) with radius (float or per point); profile scales the
    cross-section (sx, sy) for straps."""
    pts = np.asarray(pts, dtype=float)
    m = len(pts)
    rad = np.full(m, radius) if np.ndim(radius) == 0 else np.asarray(radius, dtype=float)
    sx, sy = profile or (1.0, 1.0)
    verts, faces = [], []
    up = np.array(twist_up, dtype=float)
    for i in range(m):
        if closed:
            tg = pts[(i + 1) % m] - pts[i - 1]
        else:
            tg = pts[min(i + 1, m - 1)] - pts[max(i - 1, 0)]
        tg = tg / max(np.linalg.norm(tg), 1e-9)
        u = np.cross(tg, up)
        if np.linalg.norm(u) < 1e-6:
            u = np.cross(tg, np.array([1.0, 0, 0]))
        u /= np.linalg.norm(u)
        v = np.cross(u, tg)
        for j in range(n):
            a = 2 * math.pi * j / n
            verts.append(pts[i] + (u * math.cos(a) * sx + v * math.sin(a) * sy) * rad[i])
    rings = m if closed else m - 1
    for i in range(rings):
        i2 = (i + 1) % m
        for j in range(n):
            j2 = (j + 1) % n
            faces.append((i * n + j, i * n + j2, i2 * n + j2, i2 * n + j))
    ob = make_mesh(name, np.array(verts), np.array(faces), mat)
    if not closed:
        # caps
        me = ob.data
        import bmesh
        bm = bmesh.new()
        bm.from_mesh(me)
        bmesh.ops.holes_fill(bm, edges=bm.edges, sides=n)
        bm.to_mesh(me)
        bm.free()
    m_ = ob.modifiers.new("sub", "SUBSURF")
    m_.levels = 0
    m_.render_levels = 1
    return ob


def lathe(name, prof, mat, n=48, center=(0, 0, 0), rot=None, scale=(1, 1, 1)):
    """Surface of revolution of prof [(r, z), ...] round the local Z axis."""
    verts, faces = [], []
    for (r, z) in prof:
        for j in range(n):
            a = 2 * math.pi * j / n
            verts.append((r * math.cos(a) * scale[0], r * math.sin(a) * scale[1], z * scale[2]))
    for i in range(len(prof) - 1):
        for j in range(n):
            j2 = (j + 1) % n
            faces.append((i * n + j, i * n + j2, (i + 1) * n + j2, (i + 1) * n + j))
    v = np.array(verts)
    if rot is not None:
        v = v @ np.asarray(rot).T
    v += np.asarray(center)
    ob = make_mesh(name, v, np.array(faces), mat)
    m_ = ob.modifiers.new("sub", "SUBSURF")
    m_.levels = 0
    m_.render_levels = 1
    return ob


def band(name, path, width, thick, mat, up=None, n_w=28, folds=None, closed=False, subdiv=1, adaptive=False, edge_round=0.5):
    """A strip of cloth swept along path (M, 3): a scarf, a sash, a knot's tail. The cross-section is
    a flat rounded rectangle, width (scalar or per point) along the up vectors (M, 3) (made
    perpendicular to the path) and thick through the strip; folds(s, v) (arc length, offset across,
    both in metres, arrays) gives the ripple along the thickness normal, so pleats and drapes bend
    the whole strip. Point attributes ku (metres along the strip) and kv (metres across) carry the
    knit or weave."""
    P = np.asarray(path, dtype=F)
    M = len(P)
    W = np.full(M, width, dtype=F) if np.ndim(width) == 0 else np.asarray(width, dtype=F)
    T = np.gradient(P, axis=0) if not closed else (np.roll(P, -1, axis=0) - np.roll(P, 1, axis=0))
    T /= np.maximum(np.linalg.norm(T, axis=1, keepdims=True), 1e-12)
    U = np.tile([0.0, 0.0, 1.0], (M, 1)) if up is None else np.asarray(up, dtype=F)
    U = U - (U * T).sum(axis=1, keepdims=True) * T
    U /= np.maximum(np.linalg.norm(U, axis=1, keepdims=True), 1e-12)
    N = np.cross(T, U)
    seg = np.linalg.norm(np.diff(P, axis=0), axis=1)
    s_ = np.concatenate([[0.0], np.cumsum(seg)])
    vs = np.linspace(-0.5, 0.5, n_w)
    verts, ku, kv = [], [], []
    for i in range(M):
        v = vs * W[i]
        off = folds(np.full(n_w, s_[i]), v) if folds else np.zeros(n_w)
        # thickness tapers round the two long edges (a soft, rolled selvedge)
        tk = thick * 0.5 * (1.0 - edge_round * np.abs(vs * 2.0) ** 6)
        for side in (1.0, -1.0):
            vv = v if side > 0 else v[::-1]
            oo = off if side > 0 else off[::-1]
            tt = tk if side > 0 else tk[::-1]
            for j in range(n_w):
                verts.append(P[i] + U[i] * vv[j] + N[i] * (oo[j] + side * tt[j]))
                ku.append(s_[i])
                kv.append(vv[j] + 0.5 * W[i])
    R = 2 * n_w
    faces = []
    rings = M if closed else M - 1
    for i in range(rings):
        i2 = (i + 1) % M
        for j in range(R):
            j2 = (j + 1) % R
            faces.append((i * R + j, i * R + j2, i2 * R + j2, i2 * R + j))
    ob = make_mesh(name, np.array(verts), np.array(faces), mat)
    if not closed:
        import bmesh
        me = ob.data
        bm = bmesh.new()
        bm.from_mesh(me)
        bmesh.ops.holes_fill(bm, edges=bm.edges, sides=R)
        bm.to_mesh(me)
        bm.free()
    nv = len(ob.data.vertices)
    for nm, vals in (("ku", ku), ("kv", kv)):
        a = ob.data.attributes.new(nm, "FLOAT", "POINT")
        a.data.foreach_set("value", np.asarray(vals, dtype=np.float32)[:nv])
    if subdiv:
        m = ob.modifiers.new("sub", "SUBSURF")
        m.levels = 0
        m.render_levels = subdiv
        if adaptive:
            m.use_adaptive_subdivision = True
            m.adaptive_pixel_size = 1.5
    return ob


def nrm(v):
    return v / np.maximum(np.linalg.norm(v, axis=-1, keepdims=True), 1e-12)


# ================================================================== the head's smooth base
def ray_ellipsoid(o, u, ce, a):
    """Distance along the unit rays u (N, 3) from o (inside) to the ellipsoid of centre ce and semi-axes a."""
    oo = (np.asarray(o, F) - np.asarray(ce, F)) / np.asarray(a, F)
    uu = u / np.asarray(a, F)
    A = (uu * uu).sum(axis=1)
    B = 2.0 * (uu @ oo)
    Cc = oo @ oo - 1.0
    return (-B + np.sqrt(np.maximum(B * B - 4.0 * A * Cc, 0.0))) / (2.0 * A)


class Bump:
    """A smooth radial offset of the head's base: amp metres in the direction of point P seen from the
    base centre c, an elliptical Gaussian with angular radii (sh, sv) along the horizontal and vertical
    tangents, turned by rot radians in the tangent plane."""

    def __init__(self, c, P, sh, sv, amp, rot=0.0):
        u0 = nrm(np.asarray(P, F) - c)
        eh = np.cross((0.0, 0.0, 1.0), u0)
        if np.linalg.norm(eh) < 1e-6:
            eh = np.array([1.0, 0.0, 0.0])
        eh = nrm(eh)
        ev = np.cross(u0, eh)
        if rot:
            eh, ev = math.cos(rot) * eh + math.sin(rot) * ev, -math.sin(rot) * eh + math.cos(rot) * ev
        self.u0, self.eh, self.ev = u0, eh, ev
        self.sh, self.sv, self.amp = sh, sv, amp
        self.cos_lim = math.cos(min(3.2 * max(sh, sv), 1.5))

    def __call__(self, u, out):
        f = u @ self.u0
        idx = np.nonzero(f > self.cos_lim)[0]
        if len(idx) == 0 or self.amp == 0:
            return
        v = u[idx]
        a = (v @ self.eh) / self.sh
        b = (v @ self.ev) / self.sv
        out[idx] += self.amp * np.exp(-(a * a + b * b))


class Head:
    """An adult head built to anthropometric landmarks (metres, eye line z = 0, the face toward -Y).

    The large forms (cranium, face, cheekbones, temples, jaw, chin, cheek fat) are one smooth radial
    surface: the radial union of a cranium and a face ellipsoid seen from a centre inside the head,
    plus elliptical Gaussian bumps at the anatomical landmarks. Smooth by construction, no seams. The
    features that fold or overhang are signed-distance sculpture on top: the nose (dorsum, tip lobule
    with its domes, alae with the alar groove, columella, nostrils), the lips (vermilion with a cupid's
    bow, tubercle, philtrum, commissures), the eyelids round the eyeball (crease, hooding, an
    epicanthic fold, the lower-lid roll, bags), the ears, the neck, and the age folds (nasolabial,
    marionette, tear trough).

    Spec keys (1.0 = average unless noted):
      skull  W width, D depth, H height, crown (top fullness), occiput (back), forehead (0 upright,
             rounded .. 1 sloped), temple (hollow depth)
      brow   brow (ridge prominence), orbit (eye depth in the socket)
      cheek  cheekbone (prominence), cheek_h (height offset, m), cheek_fat (0 lean .. 1 full), fat
      jaw    jaw (width), jaw_angle (gonial flare), jaw_def (jaw-to-neck definition), chin (height),
             chin_w, chin_proj, cleft (0 .. 1), face_h (lower-face height)
      nose   nose (length), nose_w (alar width), bridge (dorsum height: 0.5 low .. 1.3 high), hump
             (0 .. 1), nose_tip (lobule size), nose_up (tip rotation: + upturned, - drooping),
             nose_proj (tip projection)
      mouth  lips, lip_up, lip_lo (vermilion fullness), mouth_w, bow (cupid's bow definition),
             smile (corners up, 0 .. 1)
      eyes   eye_open, eye_w (fissure width), tilt (canthal tilt, m), lid (upper-lid crease 0 hidden ..
             1 deep), epi (epicanthic fold 0 .. 1), eye_sep
      other  ear, ear_out (protrusion), neck, fem (0 male .. 1 female), age (0 .. 1)
      woman  0 .. 1 (T11b, default 0 = off): an adult woman's bone structure and soft tissue beyond
             fem's cues, by anthropometric norms (Farkas): a rounder, more upright forehead with
             frontal eminences and no brow ridge; a shorter face (nasion-gnathion ~11.3 cm), a shorter
             nose and philtrum; wider eye fissures closer to the nose; a higher cheek apex over full
             cheeks; a soft jaw (gonial width ~9 cm) with no flare and a small round chin; a slimmer neck
             with soft cords; a defined vermilion border (the white roll) and soft mouth corners.
             At 0 every one of these is skipped, so the other faces build exactly as before."""

    DEFAULTS = dict(W=1.0, D=1.0, H=1.0, crown=1.0, occiput=1.0, forehead=0.5, temple=1.0,
                    brow=1.0, orbit=1.0, cheekbone=1.0, cheek_h=0.0, cheek_fat=0.5, fat=0.5,
                    jaw=1.0, jaw_angle=1.0, jaw_def=1.0, chin=1.0, chin_w=1.0, chin_proj=1.0, cleft=0.0, face_h=1.0,
                    nose=1.0, nose_w=1.0, bridge=1.0, hump=0.0, nose_tip=1.0, nose_up=0.0, nose_proj=1.0,
                    lips=1.0, lip_up=1.0, lip_lo=1.0, mouth_w=1.0, bow=1.0, smile=0.0,
                    eye_open=1.0, eye_w=1.0, tilt=0.0012, lid=0.6, epi=0.0, eye_sep=1.0, asym=(0.0, 0.0, 0.0, 0.0),
                    ear=1.0, ear_out=1.0, neck=1.0, fem=0.0, age=0.3, woman=0.0)

    def __init__(self, **kw):
        s = dict(self.DEFAULTS)
        s.update(kw)
        self.s = s
        fem, age = s["fem"], s["age"]
        wo = self.wo = s["woman"]
        self.R_eye = 0.0118
        self.eye = np.array([0.0315 * s["W"] ** 0.3 * s["eye_sep"], -0.0742 - 0.0035 * (s["orbit"] - 1.0), 0.0])
        ow = 0.0142 * s["eye_w"] * (1.0 + 0.02 * fem)
        hu = (0.0044 + 0.0009 * fem) * s["eye_open"] * (1.0 - 0.10 * age)
        hl = 0.0047 + 0.0003 * fem
        self.fissure = dict(inner=(-ow, -0.0010), outer=(ow * 1.02, -0.0004 + s["tilt"]),
                            top=(-0.0016, hu), bottom=(0.0018, -hl))
        if wo > 0:
            # the fissure reaches further toward the nose (en-en ~3.2 cm, en-ex ~3.1 cm) and opens a
            # little more; the upper lid's highest point sits nearer the middle
            self.fissure = dict(inner=(-ow * (1.0 + 0.10 * wo), -0.0010), outer=(ow * (1.02 + 0.02 * wo), -0.0004 + s["tilt"]),
                                top=(-0.0016 - 0.0006 * wo, hu * (1.0 + 0.10 * wo)), bottom=(0.0018, -hl * (1.0 + 0.04 * wo)))
        (self.cu, self.ru), (self.cl, self.rl) = self._circle(self.fissure["inner"], self.fissure["top"], self.fissure["outer"]), \
            self._circle(self.fissure["inner"], self.fissure["bottom"], self.fissure["outer"])
        self.mouth_z = -0.0712
        self.lf = s["face_h"] * (1.0 - 0.06 * fem)          # lower-face height (the warp below the nose)
        if wo > 0:
            # a shorter lower face and philtrum: the mouth sits higher and the chin comes up
            self.mouth_z = -0.0712 + 0.0040 * wo
            self.lf = self.lf * (1.0 - 0.045 * wo)
        self._base_setup()
        # the features sit on the base: measure it where they attach
        self.yb_nas = self._front_y(0.0, 0.0055)
        self.yb_sub = self._front_y(0.0, -0.045)
        self.yb_m = self._front_y(0.0, self.mouth_z)
        nz = s["nose"]
        self.nasion = np.array([0.0, self.yb_nas - 0.0035 * s["bridge"], 0.0055])
        self.tip = np.array([0.0, self.yb_sub - 0.0165 - 0.0040 * (nz - 1) - 0.0060 * (s["nose_proj"] - 1),
                             -0.0370 - 0.0042 * (nz - 1) + 0.0030 * s["nose_up"]])
        if wo > 0:   # a shorter nose (n-sn ~5.0 cm), a touch less projecting
            self.tip = self.tip + np.array([0.0, 0.0010 * wo, 0.0028 * wo])
        x_ear = self._surface_x(0.016, -0.016)
        self.ear_c = np.array([x_ear + 0.0050, 0.016, -0.016])

    @staticmethod
    def _circle(a, b, c):
        (ax, ay), (bx, by), (cx, cy) = a, b, c
        d = 2 * (ax * (by - cy) + bx * (cy - ay) + cx * (ay - by))
        ux = ((ax * ax + ay * ay) * (by - cy) + (bx * bx + by * by) * (cy - ay) + (cx * cx + cy * cy) * (ay - by)) / d
        uy = ((ax * ax + ay * ay) * (cx - bx) + (bx * bx + by * by) * (ax - cx) + (cx * cx + cy * cy) * (bx - ax)) / d
        return np.array([ux, uy]), math.hypot(ax - ux, ay - uy)

    def aperture2d(self, pm):
        """Signed distance to the almond-shaped eye opening in the face plane (x, z)."""
        q = np.stack([pm[:, 0] - self.eye[0], pm[:, 2] - self.eye[2]], axis=1)
        return np.maximum(np.linalg.norm(q - self.cu, axis=1) - self.ru, np.linalg.norm(q - self.cl, axis=1) - self.rl)

    # -------------------------------------------------- the radial base
    def _base_setup(self):
        s = self.s
        W, D, H, fem, age, fat = s["W"], s["D"], s["H"], s["fem"], s["age"], s["fat"]
        m = 1.0 - fem
        c = self.c = np.array([0.0, 0.004, -0.008])
        fw = 1.0 - 0.07 * fem                                       # a narrower lower face for female heads
        self.E1 = (np.array([0.0, 0.007, 0.024 * H]), np.array([0.0765 * W, 0.0945 * D, 0.0915 * H]))
        jw = s["jaw"]
        self.E2 = (np.array([0.0, -0.022, -0.035]), np.array([0.0625 * W * fw, 0.0760, 0.0560]))           # mid face
        self.E3 = (np.array([0.0, -0.029, -0.078]), np.array([0.0480 * W * fw * jw * (1.0 - 0.10 * fem), 0.0680, 0.0380]))   # mandible
        cp, cwi = s["chin_proj"], s["chin_w"]
        self.E4 = (np.array([0.0, -0.072 - 0.004 * (cp - 1), -0.0995 - 0.002 * (s["chin"] - 1)]),
                   np.array([0.0205 * cwi * (1.0 - 0.12 * fem) + 0.004 * m, 0.0290 - 0.0030 * fem, 0.0175 * s["chin"]]))   # chin pad
        if self.wo > 0:   # a rounder, less tall cranium; a rounder mandible at a woman's width (fem alone leaves it
            # narrower than the norm, a V); a small round chin pad, set back a little
            wo = self.wo
            self.E1 = (self.E1[0] - np.array([0.0, 0.0, 0.0015 * wo]), self.E1[1] * np.array([1.0, 1.0 - 0.02 * wo, 1.0 - 0.025 * wo]))
            self.E3 = (self.E3[0] + np.array([0.0, 0.0, 0.0020 * wo]), self.E3[1] * np.array([1.0 + 0.12 * wo, 1.0, 1.0 - 0.05 * wo]))
            self.E4 = (self.E4[0] + np.array([0.0, 0.0015 * wo, 0.0010 * wo]),
                       self.E4[1] * np.array([1.0 - 0.10 * wo, 1.0 - 0.06 * wo, 1.0 - 0.06 * wo]))
        B = []

        def bump(P, sh, sv, amp, rot=0.0, mirror=False):
            out = [Bump(c, P, sh, sv, amp, rot)]
            if mirror:
                out.append(Bump(c, (-P[0], P[1], P[2]), sh, sv, amp, -rot))
            B.extend(out)
            return out
        lean = 1.0 - fat
        # skull
        bump((0.0, -0.090, 0.040 + 0.012 * (1 - s["forehead"])), 0.60, 0.30, 0.0095 + 0.003 * fem - 0.004 * (s["forehead"] - 0.5))
        bump((0.0, 0.045, 0.112), 0.55, 0.45, 0.003 * (s["crown"] - 1.0) + 0.002)
        bump((0.0, 0.100, 0.020), 0.45, 0.35, 0.005 * (s["occiput"] - 1.0) + 0.002)
        bump((0.066, -0.040, 0.034), 0.22, 0.22, -(0.0025 + 0.0025 * age + 0.002 * lean) * s["temple"], mirror=True)
        # brow ridge and glabella
        br = s["brow"] * (1.0 - 0.65 * fem)
        g = dict(brow=bump((0.030, -0.094, 0.017), 0.20, 0.075, 0.0045 * br + 0.0008, mirror=True))
        g["glabella"] = bump((0.0, -0.096, 0.015), 0.14, 0.08, 0.0020 + 0.0045 * br)
        # the orbits: the base sinks round the eyeballs so the lids show
        bump((0.032, -0.090, 0.000), 0.10, 0.08, 0.0055 - 0.0025 * s["orbit"], mirror=True)
        # cheekbones: the zygomatic arch (width) and the malar eminence (front)
        ck, ch = s["cheekbone"], s["cheek_h"]
        g["arch"] = bump((0.067, -0.036, -0.006 + ch), 0.20, 0.09, 0.0045 * ck, mirror=True)
        bump((0.044, -0.080, -0.021 + ch), 0.20, 0.15, (0.0080 + 0.0015 * fem) * ck, rot=0.35, mirror=True)
        # cheek fat: the malar fat pad by the nose, the buccal area under the cheekbone (hollow when lean)
        cf = s["cheek_fat"]
        bump((0.031, -0.091, -0.040 - 0.006 * age), 0.11, 0.12, 0.0010 + 0.0035 * cf - 0.0012 * age, mirror=True)
        bump((0.052, -0.066, -0.052), 0.16, 0.13, -0.0035 + 0.0055 * cf + 0.002 * fat - 0.0015 * age, mirror=True)
        # maxilla / upper lip and the chin
        g["maxilla"] = bump((0.0, -0.102, -0.060), 0.16, 0.10, 0.0050)
        g["sulcus"] = bump((0.0, -0.096, -0.090), 0.12, 0.045, -0.0016)                   # mentolabial sulcus

        if s["cleft"] > 0:
            bump((0.0, -0.100, -0.104), 0.025, 0.05, -0.0012 * s["cleft"])
        # jaw: the gonial angle, the jaw line, jowls with age
        ja = s["jaw_angle"] * (1.0 - 0.6 * fem)
        g["ramus"] = bump((0.056, 0.000, -0.055), 0.18, 0.20, (0.0070 + 0.0015 * fat) * (1.0 - 0.5 * fem), mirror=True)   # ramus, masseter
        g["gonial"] = bump((0.052, -0.004, -0.080), 0.15, 0.11, 0.0045 * ja * s["jaw"], mirror=True)
        g["jawline"] = bump((0.040, -0.060, -0.096), 0.16, 0.07, 0.0025 * s["jaw"] * (1 - 0.5 * fem), rot=0.5, mirror=True)
        bump((0.040, -0.074, -0.098), 0.10, 0.07, 0.0045 * age * (0.4 + fat), mirror=True)
        if self.wo > 0:
            self._woman_base(bump, g)
        self.bumps = B
        self.k_e = 0.018

    def _woman_base(self, bump, g):
        """The woman cues on the base (woman > 0 only): the forehead rounder and more upright with
        two soft frontal eminences, the brow ridge and glabella smoothed away, the cheek apex higher
        and fuller with the hollow under the cheekbone filled, the jaw soft (no gonial flare, a small
        masseter, a little soft fullness over the angle), a small round chin with a softer mentolabial sulcus. g holds the
        landmark bumps already placed, whose amplitudes are scaled here."""
        s, wo = self.s, self.wo
        for k, f in dict(brow=1.0 - 0.75 * wo, glabella=1.0 - 0.55 * wo, arch=1.0 - 0.15 * wo, sulcus=1.0 - 0.30 * wo,
                         ramus=1.0 - 0.25 * wo, gonial=1.0 - 0.60 * wo, jawline=1.0 - 0.50 * wo, maxilla=1.0 - 0.45 * wo).items():
            for b in g[k]:
                b.amp *= f
        ch = s["cheek_h"] + 0.004 * wo
        # forehead: upright and round up to the hairline, two frontal eminences
        bump((0.0, -0.086, 0.058), 0.55, 0.26, 0.0062 * wo)
        bump((0.024, -0.086, 0.048), 0.17, 0.15, 0.0020 * wo, mirror=True)
        # the supraorbital rim smoothed into the forehead above the brows
        bump((0.032, -0.088, 0.026), 0.20, 0.08, 0.0012 * wo, mirror=True)
        # the cheek apex (malar fat over the eminence), high and full
        bump((0.040, -0.082, -0.018 + ch), 0.15, 0.13, 0.0030 * wo, mirror=True)
        # the hollow under the cheekbone filled: one smooth convex curve from the cheek to the jaw
        bump((0.050, -0.064, -0.050), 0.17, 0.15, 0.0018 * wo, mirror=True)
        # the jaw angle softened into one curve, the chin small and round
        bump((0.050, -0.012, -0.072), 0.22, 0.18, 0.0035 * wo, mirror=True)       # soft fullness over the jaw angle (no corner)
        bump((0.030, -0.080, -0.100), 0.12, 0.07, -0.0010 * wo, mirror=True)

    def radial(self, u):
        """The radial union of the cranium and the mid-face ellipsoids (both contain the centre)."""
        return smax(ray_ellipsoid(self.c, u, *self.E1), ray_ellipsoid(self.c, u, *self.E2), self.k_e)

    def base(self, q):
        """The smooth base: the radial union, the mandible and the chin pad (smooth unions), all pushed
        out along the rays by the landmark bumps."""
        v = q - self.c
        rho = np.linalg.norm(v, axis=1)
        u = v / np.maximum(rho, 1e-9)[:, None]
        d = (rho - self.radial(u)) * 0.8
        d = smin(d, ell(q, *self.E3), 0.016)
        d = smin(d, ell(q, *self.E4), 0.011)
        off = np.zeros(len(q))
        for b in self.bumps:
            b(u, off)
        return d - 0.8 * off

    def _front_y(self, x, z):
        """y of the base surface on its front (-Y) side at (x, z) (in the unwarped frame)."""
        lo_, hi_ = 0.0, 0.16
        for _ in range(40):
            mid = (lo_ + hi_) * 0.5
            if self.base(np.array([[x, -mid, z]]))[0] < 0:
                lo_ = mid
            else:
                hi_ = mid
        return -lo_

    def _surface_x(self, y, z):
        """x of the base surface on its +X side at (y, z)."""
        lo_, hi_ = 0.0, 0.12
        for _ in range(40):
            mid = (lo_ + hi_) * 0.5
            if self.base(np.array([[mid, y, z]]))[0] < 0:
                lo_ = mid
            else:
                hi_ = mid
        return lo_

    # -------------------------------------------------- the skin surface
    def warp(self, p):
        """The lower-face height (the space below the nose base is stretched by 1 / lf, so the features
        modelled there come out lf times as tall) and a little asymmetry, as in every real face: one
        mouth corner and one brow a touch higher, the nose tip off the midline, one side of the jaw
        fuller (asym = (mouth, brow, nose, jaw), each about -1 .. 1). The eyes are left level."""
        q = p.copy()
        if abs(self.lf - 1.0) > 1e-6:
            z = q[:, 2]
            q[:, 2] = np.where(z < -0.045, -0.045 + (z + 0.045) / self.lf, z)
        am, ab, an, aj = self.s["asym"]
        if am or ab or an or aj:
            x, y, z = p[:, 0], p[:, 1], p[:, 2]
            side = np.tanh(x / 0.02)
            q[:, 2] -= 0.0009 * am * side * gauss(z - self.mouth_z, 0.014) * gauss(x, 0.05)
            q[:, 2] -= 0.0010 * ab * side * gauss(z - 0.018, 0.010) * gauss(np.abs(x) - 0.03, 0.02)
            q[:, 0] -= 0.0007 * an * gauss(z + 0.035, 0.016) * sstep(-0.085, -0.105, y)
            q[:, 0] *= 1.0 - 0.020 * aj * side * sstep(-0.04, -0.08, z)
        return q

    def sdf(self, p):
        s = self.s
        fem, age = s["fem"], s["age"]
        m = 1.0 - fem
        e, R = self.eye, self.R_eye
        sc = S.Sculpt(self.warp(p))
        sc.add(self.base, self.c, 0.3, 0.0)
        # ---- neck
        nk = s["neck"] * (1.0 - 0.12 * fem)
        jd = 0.012 + 0.012 * (1.0 - s["jaw_def"]) + 0.012 * age * s["fat"]
        if self.wo > 0:
            self._woman_neck(sc, nk, jd)
        else:
            sc.add(lambda q: cap(q * np.array([0.92, 1.0, 1.0]), (0, 0.022, -0.070), (0, 0.032, -0.24), 0.0490 * nk, 0.0560 * nk),
                   (0, 0.027, -0.15), 0.17, jd)  # noqa
            sc.cap((0.056 * s["W"], 0.036, -0.045), (0.014, -0.030, -0.205), 0.0085 * nk, 0.0110 * nk, k=0.016, mirror=True)  # SCM
        if m > 0.3:
            sc.ell((0, -0.034, -0.138), (0.007, 0.008, 0.011), 0.010 * m)                                   # larynx
        self._nose(sc)
        self._mouth(sc)
        self._eyes(sc)
        self._folds(sc)
        # ---- ears
        if s["ear"] > 0:
            sc.add(self._ear, self.ear_c, 0.038 * s["ear"], 0.003, mirror=True)
        return sc.d

    def _woman_neck(self, sc, nk, jd):
        """A woman's neck (woman > 0): slimmer (about 9 cm across), with soft sternocleidomastoid
        cords that show only as gentle planes, no larynx."""
        s, wo = self.s, self.wo
        nk = nk * (1.0 - 0.05 * wo)
        sc.add(lambda q: cap(q * np.array([0.94, 1.0, 1.0]), (0, 0.024, -0.070), (0, 0.034, -0.24), 0.0490 * nk, 0.0560 * nk),
               (0, 0.027, -0.15), 0.17, jd)  # noqa
        sc.cap((0.054 * s["W"], 0.036, -0.048), (0.013, -0.028, -0.205), 0.0085 * nk * (1.0 - 0.35 * wo), 0.0110 * nk * (1.0 - 0.35 * wo),
               k=0.016 + 0.006 * wo, mirror=True)  # SCM

    def _nose(self, sc):
        s = self.s
        nw, tb, br = s["nose_w"], s["nose_tip"], s["bridge"]
        tip, N = self.tip, self.nasion
        if self.wo > 0:   # narrower alae and a smaller, finer tip lobule
            nw, tb = nw * (1.0 - 0.08 * self.wo), tb * (1.0 - 0.12 * self.wo)
        # dorsum: nasion -> keystone (hump) -> supratip, a narrow ridge on the nasal bones and cartilage
        mid = N + (tip - N) * 0.46 + np.array([0.0, -0.0018 * s["hump"] - 0.0008, 0.0006 * s["hump"]])
        sup = tip + np.array([0.0, 0.0062, 0.0070])
        rr = 0.0047 * nw * (1.15 - 0.15 * br)
        if self.wo > 0:   # a narrower dorsum, slightly scooped, with a small supratip break
            mid = mid + np.array([0.0, 0.0006 * self.wo, 0.0])
            sup = sup + np.array([0.0, 0.0006 * self.wo, 0.0])
            rr = rr * (1.0 - 0.14 * self.wo)
        sc.chain([N + np.array([0, 0.0025, 0.002]), mid, sup], [rr * 1.05, rr * 0.92, rr * 1.12], k=0.0085, kc=0.004)
        # lower nose and tip lobule with the two domes
        sc.ell((0, tip[1] + 0.0094, tip[2] - 0.0052), (0.0138 * nw, 0.0105, 0.0078), 0.006)
        sc.ell(tip, (0.0078 * nw * tb, 0.0080 * tb, 0.0072 * tb), 0.0045)
        sc.sph((0.0034 * nw, tip[1] - 0.0002, tip[2] + 0.0006), 0.0052 * tb, 0.003, mirror=True)
        # alae and the alar groove round them
        ac = np.array([0.0112 * nw, tip[1] + 0.0172, tip[2] - 0.0080])
        sc.ell(ac, (0.0058 * nw, 0.0068, 0.0054), 0.0035, mirror=True, R=S.rot_matrix(0, 0, -0.25))
        grove = [ac + np.array([-0.0035, 0.0050, 0.0050]), ac + np.array([0.0030, 0.0040, 0.0035]),
                 ac + np.array([0.0060, 0.0010, -0.0010]), ac + np.array([0.0050, -0.0030, -0.0055])]
        if self.wo > 0:   # a softer alar crease, no pits at its ends
            sc.chain(grove, [0.0002, 0.0006, 0.0006, 0.0002], k=0.0022, mirror=True, cut=True)
        else:
            sc.chain(grove, [0.0005, 0.0007, 0.0007, 0.0005], k=0.0016, mirror=True, cut=True)
        # columella and the nostrils
        sub = np.array([0.0, tip[1] + 0.0145, tip[2] - 0.0115])
        sc.cap(tip + np.array([0, 0.003, -0.006]), sub, 0.0030 * nw, 0.0034 * nw, k=0.003)
        sc.ell((0.0060 * nw, tip[1] + 0.0112, tip[2] - 0.0146), (0.0030 * nw, 0.0050, 0.0024), 0.0012, mirror=True,
               R=S.rot_matrix(0, 0, 0.45), cut=True)

    def _lips(self):
        """The upper and lower vermilion fullness: fuller for women, thinner with age."""
        s = self.s
        lu = s["lips"] * s["lip_up"] * (1.0 + 0.14 * s["fem"]) * (1.0 - 0.25 * s["age"])
        ll = s["lips"] * s["lip_lo"] * (1.0 + 0.08 * s["fem"]) * (1.0 - 0.2 * s["age"])
        return lu, ll

    def _mouth(self, sc):
        s = self.s
        if self.wo > 0:
            return self._woman_mouth(sc)
        lu, ll = self._lips()
        mw = s["mouth_w"] * 1.06 * (1.0 - 0.05 * s["fem"])
        mz = self.mouth_z
        cz = mz + 0.0003 + 0.0024 * s["smile"]
        bw = s["bow"]
        dy = self.yb_m + 0.1020

        def Y(pts):
            return [(x, y + dy, z) for (x, y, z) in pts]
        # the upper lip vermilion with the cupid's bow peaks
        up = [(0.0, -0.1034, mz + 0.0047 * lu), (0.0050, -0.1030, mz + 0.0051 * lu + 0.0004 * bw), (0.0110 * mw, -0.1012, mz + 0.0046 * lu),
              (0.0175 * mw, -0.0978, mz + 0.0027 * lu), (0.0238 * mw, -0.0926, cz)]
        sc.chain(Y(up), [0.0037 * lu, 0.0037 * lu, 0.0034 * lu, 0.0023 * lu, 0.0009], k=0.0028, kc=0.0026, mirror=True)
        sc.sph((0.0, -0.1062 + dy, mz + 0.0044 * lu), 0.0017 * lu, 0.0015)                                    # tubercle
        # the philtrum: two columns from the bow peaks to the columella, a groove between
        sub = np.array([0.0, self.tip[1] + 0.0145, self.tip[2] - 0.0115])
        sc.cap((0.0048, -0.1028 + dy, mz + 0.0085 * lu), (0.0034, sub[1] + 0.0005, sub[2] - 0.0010), 0.0013, 0.0011, k=0.0022, mirror=True)
        sc.cap((0.0, -0.1046 + dy, mz + 0.0095 * lu), (0.0, sub[1] - 0.0004, sub[2] - 0.0022), 0.0011, 0.0008, k=0.0018, cut=True)
        # lower lip: fuller, two soft lobes
        lo = [(0.0, -0.1002, mz - 0.0058 * ll), (0.0080, -0.0995, mz - 0.0058 * ll), (0.0160 * mw, -0.0962, mz - 0.0034 * ll),
              (0.0238 * mw, -0.0926, cz - 0.0002)]
        sc.chain(Y(lo), [0.0045 * ll, 0.0044 * ll, 0.0029 * ll, 0.0010], k=0.0030, kc=0.003, mirror=True)
        # the lip line and the commissures
        sl = [(0.0, -0.1062, mz), (0.006, -0.1056, mz - 0.0001), (0.0125 * mw, -0.1022, mz - 0.0002), (0.0248 * mw, -0.0926, cz)]
        sc.chain(Y(sl), [0.0006, 0.0006, 0.0006, 0.0005], k=0.0006, mirror=True, cut=True)
        sc.sph((0.0254 * mw, -0.0915 + dy, cz), 0.0011, 0.0016, mirror=True, cut=True)
        sc.sph((0.0300 * mw, -0.0870 + dy, cz - 0.001), 0.0040, 0.008, mirror=True)                              # modiolus

    def _woman_mouth(self, sc):
        """A woman's mouth (woman > 0): full, smoothly rounded vermilion (no lumps where the lip's
        segments meet), the upper lip not standing out as a shelf, a defined border with the white
        roll and a clear cupid's bow, fine philtral columns over a shallow dimple, soft corners that
        tuck in under a small modiolus."""
        s, wo = self.s, self.wo
        lu, ll = self._lips()
        mw = s["mouth_w"] * 1.06 * (1.0 - 0.05 * s["fem"])
        mz = self.mouth_z
        cz = mz + 0.0003 + 0.0024 * s["smile"]
        bw = s["bow"]
        dy = self.yb_m + 0.1020 + 0.0016 * wo

        def Y(pts):
            return [(x, y + dy, z) for (x, y, z) in pts]
        up = [(0.0, -0.1034, mz + 0.0047 * lu), (0.0050, -0.1030, mz + 0.0051 * lu + 0.0004 * bw), (0.0110 * mw, -0.1013, mz + 0.0045 * lu),
              (0.0175 * mw, -0.0980, mz + 0.0026 * lu), (0.0236 * mw, -0.0930, cz)]
        sc.chain(Y(up), [0.0036 * lu, 0.0035 * lu, 0.0032 * lu, 0.0021 * lu, 0.0008], k=0.0030, kc=0.0045, mirror=True)
        sc.sph((0.0, -0.1058 + dy, mz + 0.0043 * lu), 0.0014 * lu, 0.0020)                                    # tubercle
        # the white roll along the upper border
        roll = [(0.0, -0.1046, mz + 0.0080 * lu - 0.0003 * bw), (0.0050, -0.1042, mz + 0.0084 * lu + 0.0004 * bw),
                (0.0110 * mw, -0.1022, mz + 0.0074 * lu), (0.0175 * mw, -0.0988, mz + 0.0049 * lu), (0.0222 * mw, -0.0942, cz + 0.0012)]
        sc.chain(Y(roll), [0.00045, 0.0005, 0.0005, 0.0004, 0.00025], k=0.0008, kc=0.002, mirror=True)
        # the philtrum: fine columns, a shallow dimple between
        sub = np.array([0.0, self.tip[1] + 0.0145, self.tip[2] - 0.0115])
        sc.cap((0.0046, -0.1034 + dy, mz + 0.0086 * lu), (0.0032, sub[1] + 0.0008, sub[2] - 0.0010), 0.0009, 0.0007, k=0.0030, mirror=True)
        sc.cap((0.0, -0.1046 + dy, mz + 0.0098 * lu), (0.0, sub[1] - 0.0002, sub[2] - 0.0022), 0.0008, 0.0006, k=0.0026, cut=True)
        # the lower lip: full, two soft lobes
        lo = [(0.0, -0.1002, mz - 0.0058 * ll), (0.0080, -0.0996, mz - 0.0057 * ll), (0.0160 * mw, -0.0964, mz - 0.0033 * ll),
              (0.0234 * mw, -0.0930, cz - 0.0002)]
        sc.chain(Y(lo), [0.0046 * ll, 0.0045 * ll, 0.0029 * ll, 0.0009], k=0.0032, kc=0.0045, mirror=True)
        # the lip line, the corners tucked in, a small soft modiolus
        sl = [(0.0, -0.1062, mz), (0.006, -0.1056, mz - 0.0001), (0.0125 * mw, -0.1022, mz - 0.0002), (0.0240 * mw, -0.0928, cz)]
        sc.chain(Y(sl), [0.0005, 0.0005, 0.0005, 0.0004], k=0.0006, mirror=True, cut=True)
        sc.ell((0.0242 * mw, -0.0922 + dy, cz), (0.0012, 0.0007, 0.0006), 0.0016, mirror=True, cut=True)
        sc.sph((0.0300 * mw, -0.0872 + dy, cz - 0.001), 0.0022, 0.008, mirror=True)

    def _eyes(self, sc):
        s = self.s
        e, R = self.eye, self.R_eye
        lid, epi, age = s["lid"], s["epi"], s["age"]
        sh = R + 0.0019
        if lid < 0.45 or epi > 0:   # the roll of the upper lid over its crease (hooded when lid -> 0)
            hood = 0.0026 + 0.0022 * max(0.45 - lid, 0.0) + 0.0012 * age

            def lidf(q):
                d = sph(q, e, sh)
                fold = ell(q, (e[0] + 0.0012, e[1] - 0.0074, e[2] + 0.0080), (0.0135, 0.0040, hood))
                d = smin(d, fold, 0.0025)
                if epi > 0:   # the epicanthic fold: the upper lid skin carried down over the inner corner
                    ep = ell(q, (e[0] - 0.0128, e[1] - 0.0080, e[2] + 0.0012), (0.0042, 0.0030, 0.0040 + 0.001 * epi))
                    d = smin(d, ep, 0.0022 * epi)
                return d
            sc.add(lidf, e, R + 0.0075, 0.0055, mirror=True)
        else:
            sc.sph(e, sh, 0.0055, mirror=True)
        # the lower-lid roll (pretarsal orbicularis) and bags with age
        sc.ell((e[0] + 0.0012, e[1] - 0.0092, e[2] - 0.0068), (0.0105, 0.0026, 0.0018), 0.0022, mirror=True)
        if age > 0.3:
            sc.ell((e[0] + 0.0010, e[1] - 0.0078, e[2] - 0.0118), (0.0125, 0.0030, 0.0042), 0.004 * age, mirror=True)

        def cutf(q):
            return np.maximum(np.maximum(self.aperture2d(q), q[:, 1] - (e[1] - 0.003)), np.linalg.norm(q - e, axis=1) - (R + 0.0048))
        sc.cut(cutf, e, R + 0.0048, 0.0008, mirror=True)
        sc.sph(e, R + 0.00035, 0.0003, mirror=True, cut=True)                                      # the eyeball's bed
        if lid > 0.05:   # supratarsal crease
            cr = [(e[0] - 0.0115, e[1] - 0.0097, e[2] + 0.0062 + 0.0006 * (1 - lid)), (e[0] + 0.001, e[1] - 0.0118, e[2] + 0.0080),
                  (e[0] + 0.0128, e[1] - 0.0072, e[2] + 0.0058)]
            sc.chain(cr, [0.0004, 0.0005 * lid + 0.0002, 0.0004], k=0.0012, mirror=True, cut=True)
        # the lower-lid crease
        lc = [(e[0] - 0.0095, e[1] - 0.0093, e[2] - 0.0090), (e[0] + 0.002, e[1] - 0.0100, e[2] - 0.0098),
              (e[0] + 0.0120, e[1] - 0.0080, e[2] - 0.0070)]
        sc.chain(lc, [0.0003, 0.0003 + 0.0004 * age, 0.0003], k=0.0010, mirror=True, cut=True)

    def _folds(self, sc):
        s = self.s
        if self.wo > 0:   # a young woman's cheek meets the lip in a soft roll: no carved fold (no pits at its ends)
            return
        age, sm = s["age"], s["smile"]
        dep = (0.00035 + 0.0011 * age + 0.0004 * sm) * (1.0 - 0.6 * s["fem"])
        tip = self.tip
        ac = np.array([0.0112 * s["nose_w"], tip[1] + 0.0172, tip[2] - 0.0080])
        mw = s["mouth_w"] * 1.06 * (1.0 - 0.05 * s["fem"])
        # the nasolabial fold: from above the ala down and out, past the mouth corner
        nl = [ac + np.array([0.0045, 0.0030, 0.0040]), ac + np.array([0.0080, 0.0030, -0.0070]),
              (0.0290 * mw + 0.002, -0.0935, -0.0640), (0.0325 * mw + 0.003, -0.0895, -0.0790)]
        sc.chain(nl, [dep * 0.6, dep, dep * 0.9, dep * 0.5], k=0.0014 + 0.002 * age, mirror=True, cut=True)
        if age > 0.45:   # marionette lines and the tear trough
            a2 = (age - 0.45) / 0.55
            sc.chain([(0.0262 * mw, -0.0915, -0.0760), (0.0290 * mw, -0.0905, -0.0880), (0.0320, -0.0850, -0.1000)],
                     [0.0003, 0.0007 * a2 + 0.0002, 0.0002], k=0.002, mirror=True, cut=True)
            e = self.eye
            sc.chain([(e[0] - 0.0120, e[1] - 0.0085, e[2] - 0.0085), (e[0] - 0.0050, e[1] - 0.0105, e[2] - 0.0150),
                      (e[0] + 0.0060, e[1] - 0.0098, e[2] - 0.0175)], [0.0003, 0.0006 * a2 + 0.0002, 0.0003], k=0.002, mirror=True,
                     cut=True)

    def _ear(self, pm):
        """The left ear (mirrored): helix rim, antihelix, concha bowl, tragus and lobe."""
        k = self.s["ear"]
        R = S.rot_matrix(0, 0, 0.22 + 0.12 * self.s["ear_out"]) @ S.rot_matrix(0, -0.22, 0)      # flares out at the back, tilts back
        q = S.local(pm, self.ear_c, R)
        # ear frame: x out of the head, y toward the back, z up
        d = ell(q, (-0.001, 0.0, 0.0), (0.0055, 0.0158 * k, 0.0300 * k))
        rim, rr = [], []
        for i in range(15):
            a = -1.55 + i / 14 * 3.85
            rim.append((0.0030, -0.0025 + 0.0150 * k * math.sin(a), 0.0275 * k * math.cos(a) + 0.0025))
            rr.append(0.0022 if i < 12 else 0.0030)
        d = smin(d, chain(q, rim, rr, k=0.002), 0.002)
        d = smin(d, ell(q, (0.0005, 0.0035, -0.0250 * k), (0.0038, 0.0085, 0.0090)), 0.004)       # lobe
        d = smax(d, -ell(q, (0.0062, 0.0018, -0.0030 * k), (0.0048, 0.0078 * k, 0.0100 * k)), 0.0016)  # concha
        d = smax(d, -ell(q, (0.0058, 0.0058, 0.0115 * k), (0.0036, 0.0088 * k, 0.0115 * k)), 0.0014)  # scapha
        d = smin(d, chain(q, [(0.0042, 0.0042, -0.0080 * k), (0.0046, 0.0062, 0.0055 * k), (0.0042, 0.0020, 0.0160 * k)],
                          [0.0015, 0.0017, 0.0011]), 0.0016)                                          # antihelix
        d = smin(d, ell(q, (0.0032, -0.0092, -0.0040 * k), (0.0034, 0.0028, 0.0042)), 0.0018)       # tragus
        return d

    # -------------------------------------------------- per-vertex shading masks
    def regions(self, v):
        """Masks in [0, 1] for vertex positions v (N, 3): lip (vermilion), red (blood under the skin),
        lid (round the eye), under (under-eye shadow), beard (stubble area), brow (eyebrow band), tzone
        (the oily forehead, nose and chin), thin (ears, alae, lids: deeper, redder scattering), vein
        (temples, lids: faint blue), crow (crow's feet), fore (forehead lines), neck, fold (nasolabial)."""
        s = self.s
        v = self.warp(v)
        vm = v.copy()
        vm[:, 0] = np.abs(vm[:, 0])
        e, mz = self.eye, self.mouth_z
        mw = s["mouth_w"] * 1.06 * (1.0 - 0.05 * s["fem"])
        lu, ll = self._lips()
        xw = vm[:, 0] / (0.0250 * mw)
        dz = vm[:, 2] - mz
        bow = 0.0006 * s["bow"] * np.exp(-((vm[:, 0] - 0.005) / 0.004) ** 2) - 0.0005 * s["bow"] * np.exp(-(vm[:, 0] / 0.0025) ** 2)
        h_up = (0.0085 * lu + bow) * np.sqrt(clamp01(1 - xw ** 2.4)) + 0.0004
        h_lo = 0.0110 * ll * np.sqrt(clamp01(1 - xw ** 2.0)) + 0.0004
        lip = np.where(dz > 0, sstep(h_up, h_up - 0.0012, dz), sstep(-h_lo, -h_lo + 0.0018, dz))
        lip *= sstep(-0.0935, -0.0975, vm[:, 1])

        def blob(c, r):
            return gauss(np.linalg.norm((vm - np.array(c)) / np.array(r), axis=1), 1.0)
        red = 0.65 * blob((0.042, -0.078, -0.030), (0.022, 0.03, 0.022))
        red += 0.55 * gauss(np.linalg.norm((v - self.tip) / 0.014, axis=1), 1.0)
        red += 0.8 * blob((self.ear_c[0] + 0.004, self.ear_c[1], self.ear_c[2]), (0.012, 0.03, 0.035))
        red += 0.3 * blob((0.0, -0.092, -0.104), (0.016, 0.02, 0.014))
        red += 0.25 * blob((0.0, -0.094, 0.030), (0.03, 0.02, 0.02))
        de = np.linalg.norm(vm - e, axis=1)
        lid = sstep(self.R_eye + 0.010, self.R_eye + 0.0025, de)
        under = blob((e[0] - 0.002, e[1] - 0.010, -0.0110), (0.013, 0.02, 0.0055))
        jl = -0.030 - 0.022 * sstep(0.025, 0.062, vm[:, 0])
        beard = sstep(jl + 0.003, jl - 0.010, vm[:, 2]) * sstep(0.03, 0.005, vm[:, 1] - 0.0) * sstep(-0.17, -0.135, vm[:, 2])
        beard = np.maximum(beard, blob((0.0, -0.101, -0.059), (0.024, 0.02, 0.0065)))
        beard *= (1.0 - lip)
        brow = blob((0.031, -0.086, 0.0165), (0.021, 0.02, 0.0042)) * sstep(0.004, 0.012, vm[:, 2] - 0.0)
        nose = gauss(np.linalg.norm((v - self.tip) * [1 / 0.012, 1 / 0.02, 1 / 0.03], axis=1), 1.0)
        tz = np.maximum(blob((0.0, -0.095, 0.045), (0.035, 0.04, 0.03)), nose)
        tz = np.maximum(tz, blob((0.0, -0.095, -0.105), (0.014, 0.03, 0.012)) * 0.7)
        ec = self.ear_c
        thin = np.maximum(gauss(np.linalg.norm((vm - ec) / [0.010, 0.022, 0.034], axis=1), 1.0) * sstep(ec[0] - 0.006, ec[0], vm[:, 0]),
                          blob((0.0112, self.tip[1] + 0.0172, self.tip[2] - 0.008), (0.008, 0.008, 0.007)))
        thin = np.maximum(thin, lid * 0.7)
        vein = blob((0.062, -0.055, 0.030), (0.012, 0.03, 0.022)) * 0.8 + lid * 0.5
        crow = blob((e[0] + 0.0185, e[1] + 0.006, e[2] + 0.0005), (0.0075, 0.02, 0.011))
        fore = blob((0.0, -0.090, 0.050), (0.050, 0.04, 0.018))
        neck = sstep(-0.12, -0.15, vm[:, 2]) * sstep(0.0, -0.02, vm[:, 1] - 0.0) + sstep(-0.13, -0.17, vm[:, 2]) * 0.4
        ac = np.array([0.0112, self.tip[1] + 0.0172, self.tip[2] - 0.008])
        fold = gauss(np.abs(vm[:, 0] - (ac[0] + 0.006 + 0.42 * (ac[2] - vm[:, 2]))) / 0.004, 1.0) * sstep(ac[2] + 0.004, ac[2] - 0.004, vm[:, 2]) \
            * sstep(-0.082, -0.075, vm[:, 2]) * sstep(-0.080, -0.088, vm[:, 1])
        out = dict(lip=clamp01(lip), red=clamp01(red), lid=lid, under=under, beard=clamp01(beard), brow=clamp01(brow),
                   tzone=clamp01(tz), thin=clamp01(thin), vein=clamp01(vein), crow=clamp01(crow), fore=clamp01(fore),
                   neck=clamp01(neck), fold=clamp01(fold))
        if self.wo > 0:   # flush: the natural colour over the cheek apex, fading toward the ear and the jaw
            ch = s["cheek_h"] + 0.004 * self.wo
            out["flush"] = clamp01(blob((0.041, -0.080, -0.020 + ch), (0.017, 0.03, 0.014)) * (1.0 - lip))
            # the lash line: the dense roots of the upper lashes darken the upper lid margin (no make-up)
            ap = self.aperture2d(vm)
            up = sstep(e[2] - 0.0015, e[2] + 0.0010, vm[:, 2]) * sstep(self.R_eye + 0.0060, self.R_eye + 0.0035, de)
            out["lashline"] = clamp01(sstep(0.0016, 0.0002, np.abs(ap)) * up)
        return out
