"""Render-only realistic busts for the v4.2 portraits (spec v4.2 §2): an anatomical head sculpted
from signed-distance primitives, eyes with a refracting cornea, strand hair (Blender hair curves),
skin / eye / hair / fabric shaders and a studio rig (3-point light, soft environment, depth of
field). Used by gen_v42_portraits.py; nothing here is exported to the game.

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


# ================================================================== head
class Head:
    """An adult head built to anthropometric landmarks (adult male averages in metres, eye line z = 0,
    pupils at x = +-0.031). Spec keys (1.0 = average):
    W width, D depth, H skull height, fem (0 male .. 1 female), jaw (jaw-angle width), chin, nose
    (length / projection), nose_w, lips, brow, cheek, eye_open, tilt (canthal tilt, m), lid (upper-lid
    crease 0 = hooded .. 1 = deep), age (0 .. 1), ear, neck, mouth_w, smile."""

    DEFAULTS = dict(W=1.0, D=1.0, H=1.0, fem=0.0, jaw=1.0, chin=1.0, nose=1.0, nose_w=1.0, lips=1.0,
                    brow=1.0, cheek=1.0, eye_open=1.0, tilt=0.0012, lid=0.6, age=0.3, ear=1.0, neck=1.0,
                    eye_sep=1.0, mouth_w=1.0, smile=0.0)

    def __init__(self, **kw):
        s = dict(self.DEFAULTS)
        s.update(kw)
        self.s = s
        fem = s["fem"]
        self.R_eye = 0.0118
        self.eye = np.array([0.031 * s["W"] ** 0.5 * s["eye_sep"], -0.0742, 0.0])   # left eye centre (+X)
        # palpebral fissure in the face plane (x, z) relative to the eye centre
        ow = 0.0128 * (1.0 + 0.03 * fem)
        hu = (0.0052 + 0.0008 * fem) * s["eye_open"]
        hl = 0.0054 + 0.0003 * fem
        self.fissure = dict(inner=(-ow, -0.0012), outer=(ow * 1.02, -0.0004 + s["tilt"]),
                            top=(-0.0018, hu), bottom=(0.0016, -hl))
        (self.cu, self.ru), (self.cl, self.rl) = self._circle(self.fissure["inner"], self.fissure["top"], self.fissure["outer"]), \
            self._circle(self.fissure["inner"], self.fissure["bottom"], self.fissure["outer"])
        nz = s["nose"]
        self.tip = np.array([0.0, -0.1125 - 0.006 * (nz - 1), -0.0365 - 0.003 * (nz - 1)])
        self.mouth_z = -0.0712
        self.ear_c = np.array([0.0745 * s["W"], 0.020, -0.014])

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

    # -------------------------------------------------- the skin surface
    def warp(self, p):
        """Female faces: a shorter lower face (the space below the nose base is stretched, so the
        features modelled there come out about 7 % shorter)."""
        f = self.s["fem"]
        if f <= 0:
            return p
        q = p.copy()
        z = q[:, 2]
        q[:, 2] = np.where(z < -0.045, -0.045 + (z + 0.045) / (1.0 - 0.07 * f), z)
        return q

    def sdf(self, p):
        s = self.s
        W, D, Hh, fem, age = s["W"], s["D"], s["H"], s["fem"], s["age"]
        m = 1.0 - fem
        e, R = self.eye, self.R_eye
        tip = self.tip
        nw = s["nose_w"]
        sc = S.Sculpt(self.warp(p))
        # ---- skull
        sc.ell((0, 0.012, 0.035 * Hh), (0.0735 * W, 0.094 * D, 0.090 * Hh), 0.0)
        sc.ell((0, -0.050, 0.045 * Hh), (0.057 * W, 0.040, 0.045 * Hh), 0.02)                    # forehead
        sc.ell((0.058 * W, -0.032, -0.008), (0.011, 0.028, 0.009), 0.018, mirror=True)           # zygomatic arch
        # ---- brow ridge and nasal root
        brr = (0.0050 + 0.0014 * m) * (0.8 + 0.2 * s["brow"])
        bp = [(0.0, -0.0885 + 0.002 * fem, 0.0135), (0.017, -0.0875 + 0.002 * fem, 0.0145), (0.034 * W, -0.0832, 0.0150),
              (0.049 * W, -0.0715, 0.0125)]
        sc.chain(bp, [brr, brr, brr * 0.95, brr * 0.7], k=0.014, kc=0.012, mirror=True)
        sc.cap((0, -0.0830, 0.002), tip + np.array([0, 0.0068, 0.0062]), 0.0054 * nw, 0.0062 * nw, k=0.008)   # bridge
        # ---- mid face
        fw = 1.0 - 0.09 * fem                       # a narrower, finer lower face for female heads
        sc.ell((0, -0.055, -0.032), (0.047 * W * fw, 0.042, 0.040), 0.016)                        # maxilla
        ck = s["cheek"]
        sc.ell((0.043 * W, -0.0630, -0.016), (0.016 * ck, 0.015 * ck, 0.012), 0.018, mirror=True)  # malar
        sc.ell((0.041 * W * fw, -0.050, -0.046), (0.015, 0.020, 0.020 + 0.003 * age), 0.020, mirror=True)  # cheeks
        sc.ell((0, -0.050, -0.052), (0.054 * W * fw, 0.040, 0.054), 0.020)                         # soft tissue of the face
        # ---- jaw and chin
        jw = s["jaw"]
        gon = np.array([0.0462 * W * jw, 0.006, -0.074 + 0.004 * fem])
        jr = 0.0074 + 0.0018 * m
        sc.chain([gon, (0.031 * W, -0.066, -0.101), (0.016, -0.085, -0.108)], [jr, jr * 0.95, 0.0092], k=0.014, mirror=True)
        sc.cap(gon, (0.057 * W, 0.012, -0.03), jr, 0.009, k=0.014, mirror=True)                 # ramus
        sc.ell((0.045 * W * fw * jw ** 0.5, -0.008, -0.045), (0.009, 0.016, 0.020), 0.018, mirror=True)   # masseter
        ch = s["chin"]
        sc.ell((0, -0.0868 - 0.0015 * (ch - 1), -0.1035), (0.0165 + 0.0045 * m, 0.0135, 0.0145 * ch), 0.010)
        sc.ell((0, -0.045, -0.098), (0.042 * W * jw, 0.044, 0.016), 0.018)                        # under the jaw
        sc.ell((0, -0.060, -0.090), (0.038 * W * fw * jw ** 0.5, 0.034, 0.024), 0.014)            # lower face
        sc.ell((0.038 * W * fw, -0.044, -0.070), (0.016, 0.026, 0.025), 0.018, mirror=True)      # lower cheek
        # ---- mouth
        lp, mw = s["lips"], s["mouth_w"] * (1.0 - 0.05 * fem)
        mz = self.mouth_z
        sc.ell((0, -0.0830, -0.069), (0.030 * mw, 0.019, 0.024), 0.012)                           # dental arch
        cz = mz + 0.0003 + 0.0022 * s["smile"]
        up = [(0.0, -0.1032, mz + 0.0050 * lp), (0.0085, -0.1022, mz + 0.0056 * lp), (0.0165 * mw, -0.0984, mz + 0.0029),
              (0.0235 * mw, -0.0928, cz)]
        sc.chain(up, [0.0040 * lp, 0.0037 * lp, 0.0025 * lp, 0.0010], k=0.0030, kc=0.003, mirror=True)
        lo = [(0.0, -0.0998, mz - 0.0058 * lp), (0.0095, -0.0988, mz - 0.0055 * lp), (0.0175 * mw, -0.0956, mz - 0.0028),
              (0.0235 * mw, -0.0928, cz - 0.0002)]
        sc.chain(lo, [0.0050 * lp, 0.0046 * lp, 0.0028 * lp, 0.0010], k=0.0032, kc=0.003, mirror=True)
        sl = [(0.0, -0.1056, mz), (0.012 * mw, -0.1018, mz - 0.0001), (0.0245 * mw, -0.0928, cz)]
        sc.chain(sl, [0.0006, 0.0006, 0.0005], k=0.0006, mirror=True, cut=True)                  # lip line
        # ---- nose
        sc.ell((0, tip[1] + 0.0090, tip[2] - 0.0050), (0.0145 * nw, 0.0110, 0.0080), 0.006)      # lower nose
        sc.ell(tip, (0.0080 * nw, 0.0085, 0.0076), 0.005)                                         # tip
        sc.ell((0.0115 * nw, tip[1] + 0.0170, tip[2] - 0.0078), (0.0060 * nw, 0.0070, 0.0056), 0.004, mirror=True)  # alae
        sc.ell((0.0060 * nw, tip[1] + 0.0108, tip[2] - 0.0148), (0.0030 * nw, 0.0050, 0.0026), 0.0012, mirror=True,
               R=S.rot_matrix(0, 0, 0.45), cut=True)                                              # nostrils
        # ---- eyes: lids around the eyeball, the fissure opened through them
        if s["lid"] < 0.45:   # the roll of the upper lid over its crease (a hooded lid when lid -> 0)
            def lidf(q):
                fold = ell(q, (e[0] + 0.0010, e[1] - 0.0072, e[2] + 0.0078), (0.0130, 0.0040, 0.0026 + 0.002 * (0.45 - s["lid"])))
                return smin(sph(q, e, R + 0.0019), fold, 0.0025)
            sc.add(lidf, e, R + 0.006, 0.0055, mirror=True)
        else:
            sc.sph(e, R + 0.0019, 0.0055, mirror=True)

        def cutf(q):
            return np.maximum(np.maximum(self.aperture2d(q), q[:, 1] - (e[1] - 0.003)), np.linalg.norm(q - e, axis=1) - (R + 0.0048))
        sc.cut(cutf, e, R + 0.0048, 0.0008, mirror=True)
        sc.sph(e, R + 0.00035, 0.0003, mirror=True, cut=True)                                      # the eyeball's bed
        if s["lid"] > 0.05:   # supratarsal crease
            cr = [(e[0] - 0.0115, e[1] - 0.0095, e[2] + 0.0068), (e[0] + 0.001, e[1] - 0.0118, e[2] + 0.0084),
                  (e[0] + 0.0125, e[1] - 0.0070, e[2] + 0.0060)]
            sc.chain(cr, [0.0005, 0.0006 * s["lid"] + 0.0002, 0.0005], k=0.0012, mirror=True, cut=True)
        # ---- ears
        if s["ear"] > 0:
            sc.add(self._ear, self.ear_c, 0.036 * s["ear"], 0.003, mirror=True)
        # ---- neck
        nk = s["neck"] * (1.0 - 0.12 * fem)
        sc.add(lambda q: cap(q * np.array([0.92, 1.0, 1.0]), (0, 0.024, -0.05), (0, 0.030, -0.22), 0.0565 * nk, 0.061 * nk),
               (0, 0.027, -0.135), 0.15, 0.024)
        sc.cap((0.056 * W, 0.040, -0.040), (0.014, -0.034, -0.195), 0.0090 * nk, 0.0115 * nk, k=0.016, mirror=True)  # SCM
        if m > 0.3:
            sc.ell((0, -0.040, -0.118), (0.008, 0.009, 0.012), 0.012 * m)                          # larynx
        return sc.d

    def _ear(self, pm):
        """The left ear (mirrored): helix rim, antihelix, concha bowl, tragus and lobe."""
        k = self.s["ear"]
        R = S.rot_matrix(0, 0, 0.30) @ S.rot_matrix(0, -0.22, 0)      # flares out at the back, tilts back
        q = S.local(pm, self.ear_c, R)
        # ear frame: x out of the head, y toward the back, z up
        d = ell(q, (-0.001, 0.0, 0.0), (0.0055, 0.0158 * k, 0.0292 * k))
        rim, rr = [], []
        for i in range(15):
            a = -1.55 + i / 14 * 3.85
            rim.append((0.0030, -0.0025 + 0.0150 * k * math.sin(a), 0.0268 * k * math.cos(a) + 0.0025))
            rr.append(0.0022 if i < 12 else 0.0030)
        d = smin(d, chain(q, rim, rr, k=0.002), 0.002)
        d = smin(d, ell(q, (0.0005, 0.0035, -0.0245 * k), (0.0038, 0.0085, 0.0085)), 0.004)       # lobe
        d = smax(d, -ell(q, (0.0062, 0.0018, -0.0030 * k), (0.0048, 0.0078 * k, 0.0100 * k)), 0.0016)  # concha
        d = smax(d, -ell(q, (0.0058, 0.0058, 0.0115 * k), (0.0036, 0.0088 * k, 0.0115 * k)), 0.0014)  # scapha
        d = smin(d, chain(q, [(0.0042, 0.0042, -0.0080 * k), (0.0046, 0.0062, 0.0055 * k), (0.0042, 0.0020, 0.0160 * k)],
                          [0.0015, 0.0017, 0.0011]), 0.0016)                                          # antihelix
        d = smin(d, ell(q, (0.0032, -0.0092, -0.0040 * k), (0.0034, 0.0028, 0.0042)), 0.0018)       # tragus
        return d

    # -------------------------------------------------- per-vertex shading masks
    def regions(self, v):
        """Masks in [0, 1] for vertex positions v (N, 3): lip (vermilion), red (blood under the skin),
        lid (around the eye), under (under-eye shadow), beard (stubble area), brow (eyebrow band)."""
        s = self.s
        v = self.warp(v)
        vm = v.copy()
        vm[:, 0] = np.abs(vm[:, 0])
        e, mz = self.eye, self.mouth_z
        mw = s["mouth_w"] * (1.0 - 0.05 * s["fem"])
        xw = vm[:, 0] / (0.0252 * mw)
        dz = vm[:, 2] - mz
        h_up = 0.0088 * s["lips"] * np.sqrt(clamp01(1 - xw ** 2.4)) + 0.0004
        h_lo = 0.0115 * s["lips"] * np.sqrt(clamp01(1 - xw ** 2.0)) + 0.0004
        lip = np.where(dz > 0, sstep(h_up, h_up - 0.0016, dz), sstep(-h_lo, -h_lo + 0.0020, dz))
        lip *= sstep(-0.093, -0.0975, vm[:, 1])
        def blob(c, r):
            return gauss(np.linalg.norm((vm - np.array(c)) / np.array(r), axis=1), 1.0)
        red = 0.6 * blob((0.040, -0.075, -0.028), (0.02, 0.03, 0.02))
        red += 0.55 * gauss(np.linalg.norm((v - self.tip) / 0.013, axis=1), 1.0)
        red += 0.8 * blob((self.ear_c[0] + 0.004, self.ear_c[1], self.ear_c[2]), (0.012, 0.03, 0.035))
        red += 0.3 * blob((0.0, -0.090, -0.104), (0.016, 0.02, 0.014))
        de = np.linalg.norm(vm - e, axis=1)
        lid = sstep(self.R_eye + 0.010, self.R_eye + 0.0025, de)
        under = blob((e[0] - 0.002, e[1] - 0.010, -0.0105), (0.013, 0.02, 0.0055))
        jl = -0.028 - 0.022 * sstep(0.025, 0.062, vm[:, 0])
        beard = sstep(jl + 0.003, jl - 0.010, vm[:, 2]) * sstep(0.03, 0.005, vm[:, 1] - 0.0) * sstep(-0.16, -0.13, vm[:, 2])
        beard = np.maximum(beard, blob((0.0, -0.101, -0.059), (0.024, 0.02, 0.0065)))
        beard *= (1.0 - lip)
        brow = blob((0.031, -0.086, 0.0165), (0.021, 0.02, 0.0042)) * sstep(0.004, 0.012, vm[:, 2] - 0.0)
        return dict(lip=clamp01(lip), red=clamp01(red), lid=lid, under=under, beard=clamp01(beard), brow=clamp01(brow))
