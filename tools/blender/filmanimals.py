"""The animal-folk's heads for the film city (v4.2 T10b): real raccoon, red fox and rabbit heads instead
of a ball with a tube for a muzzle.

  * the heads are signed-distance sculptures in the portrait frame (metres, +Z up, the face toward -Y):
    the fox is Hana's head from her T11 portrait (gen_v42_portraits.FoxHead: a narrow skull with wide
    cheek arches, a long slender muzzle with a slight stop, a tucked lower jaw, a black rhinarium, big
    cupped ears), the raccoon and the rabbit are built the same way here from their skulls' proportions
    (the raccoon: a broad round skull, a short pointed muzzle, small round ears, cheek ruffs; the
    rabbit: a round skull, a short blunt muzzle with a split lip, big eyes set on the sides, long ears),
    each scaled so the head sits on a person's shoulders like a person's (head-to-shoulder width about
    1 : 2.6), not the small ball the v4.2 citizens had;
  * the game head (animal_head): the sculpture meshed (surface nets) and collapsed to the budget, the
    nose pad, the ears (their own material: the Ear bones), eyeballs (painted iris, the fox's slit
    pupil, wet) under the sculpted lids with a blinking upper lid, whiskers, and layered fur cards (an
    inner short layer, an outer long one) grown along the coat's direction field with lengths by region
    (a short muzzle, the cheek ruff, the throat), coloured by the coat's markings at their roots;
  * the coat in the textures: the direction field gives the fur strands of the baked normal map, the
    markings (the fox's white lip, cheeks and throat and black ear backs, the raccoon's mask and white
    brows and muzzle, the rabbit's pale chin and pink ear insides) go into the albedo as the coat's own
    colours, weighted in the ORM's blue channel (the film shader keeps them untinted). A fine mesh of
    the sculpture is the high-res source of the head's bake;
  * the pale chest blob of the v4.2 builders is not built; the throat's fur (white on the fox) grows
    down the neck instead.
"""
import math

import numpy as np
from mathutils import Vector

import common as C
import gen_v3_assets as V
import portraitkit as PK
import sdfkit as S
from charkit import Q, ell, smoothstep
from sdfkit import cap, smax, smin

sst = PK.sstep


def _nrm(v):
    return v / np.maximum(np.linalg.norm(v, axis=-1, keepdims=True), 1e-9)


# ================================================================== heads
class _Head:
    """Common parts: a model frame (the class's sculpture) scaled by `s` into the portrait frame."""
    s = 1.0
    cut_z = -0.1          # the neck is cut here (model frame), under the jaw
    eye_m = np.zeros(3)
    R_eye_m = 0.01
    slit = 0.0
    eye_fwd = (0.25, -1.0, 0.0)
    body_cols = {}

    def to_w(self, p):
        return np.asarray(p, float) * self.s

    def to_m(self, p):
        return np.asarray(p, float) / self.s

    def sdf_m(self, q):
        raise NotImplementedError

    def sdf(self, p):
        q = self.to_m(p)
        d = self.sdf_m(q)
        d = np.maximum(d, self.cut_z - q[:, 2])
        return d * self.s

    def eyes(self):
        return [np.array([s * self.eye_m[0], self.eye_m[1], self.eye_m[2]]) for s in (1, -1)]

    def lid_m(self, sc, e, R, ap):
        """Lids round an eyeball at e (model frame): a shell with an almond opening (ap: signed distance
        to the opening in the x-z plane round e) and the eyeball's room hollowed out."""
        sc.sph(e, R + 0.0016, 0.004, mirror=True)

        def cutf(q):
            return np.maximum(np.maximum(ap(q), q[:, 1] - (e[1] - 0.002)), np.linalg.norm(q - e, axis=1) - (R + 0.0045))
        sc.cut(cutf, e, R + 0.0045, 0.0007, mirror=True)
        sc.sph(e, R + 0.0003, 0.0003, mirror=True, cut=True)


class FoxHead(_Head):
    """Hana's head (T11 portrait), the citizens' scale."""

    def __init__(self):
        import gen_v42_portraits as G
        self.f = G.FoxHead()
        self.s = 1.18
        self.R_eye_m = self.f.R_eye
        self.eye_m = self.f.eye
        self.slit = 0.78
        self.cut_z = -0.104
        self.tip_m = self.f.tip
        self.ear_c_m = self.f.to_w(self.f.ear_c_m)

    def sdf_m(self, q):
        return self.f.sdf(q)

    def is_ear(self, q):
        f = self.f
        p = f.to_m(q)
        l = f.ear_local_m(np.column_stack([np.abs(p[:, 0]), p[:, 1], p[:, 2]]))
        return (l[:, 2] > 0.002) & (np.abs(l[:, 0]) < 0.036)

    def is_nose(self, q):
        return np.linalg.norm(q - self.tip_m, axis=1) < 0.0105 * self.f.K

    def marks(self, q):
        wh, bl, dk, inn = self.f.markings(q)
        lips = sst(0.0026, 0.0012, np.abs(self.f.to_m(q)[:, 2] - self.f.O[2] - np.interp(self.f.to_m(q)[:, 1],
                   [-0.16, -0.13, -0.10, -0.072, -0.058], [-0.0285, -0.0305, -0.0320, -0.0300, -0.0255]))) * (self.f.to_m(q)[:, 1] < -0.05)
        black = np.maximum(bl, lips)
        rims = np.zeros(len(q))
        for e in self.eyes():
            rims = np.maximum(rims, sst(self.R_eye_m + 0.004, self.R_eye_m + 0.0018, np.linalg.norm(q - e, axis=1)))
        black = np.maximum(black, rims)
        # T10c: a red fox's white is the lips' edge, the chin, the throat and the lower cheeks, not the
        # muzzle's sides up to the eyes: below the lip line, and behind the mouth below a line rising back
        m = self.f.to_m(q)
        y, zr = m[:, 1], m[:, 2] - self.f.O[2]
        lipz = np.interp(y, [-0.16, -0.13, -0.10, -0.072, -0.058], [-0.0285, -0.0305, -0.0320, -0.0300, -0.0255])
        line = np.where(y < -0.058, lipz + 0.005, -0.0205 + 0.35 * np.clip(y + 0.058, 0.0, 0.06))
        wh = wh * sst(line + 0.005, line - 0.002, zr)
        return {"white": np.clip(wh - black, 0, 1), "black": black, "dark": dk * (1 - black), "inner": inn}

    COLS = {"white": (0.80, 0.77, 0.70), "black": (0.028, 0.022, 0.020), "dark": (0.16, 0.075, 0.035), "inner": (0.72, 0.68, 0.62)}

    def flow_m(self, q):
        f = self.f
        p = f.to_m(q) - f.O
        x, y, z = p[:, 0], p[:, 1], p[:, 2]
        n = len(p)
        sx = np.sign(x) + (x == 0)
        ax = np.abs(x)
        back = _nrm(np.column_stack([sx * 0.15, np.ones(n), np.full(n, 0.25)]))
        side = _nrm(np.column_stack([sx * 0.35, np.ones(n), np.full(n, -0.25)]))
        ruff = _nrm(np.column_stack([sx * 1.0, np.full(n, 0.45), np.full(n, -0.7)]))
        down = _nrm(np.column_stack([sx * 0.1, np.full(n, 0.35), -np.ones(n)]))
        nape = _nrm(np.column_stack([sx * 0.2, np.full(n, 0.7), np.full(n, -0.7)]))
        up = _nrm(np.column_stack([sx * 0.15, np.full(n, 0.25), np.ones(n)]))
        wside = sst(0.008, 0.020, ax)[:, None]
        wruff = (sst(0.022, 0.040, ax) * sst(0.010, -0.008, z) * sst(-0.080, -0.055, y))[:, None]
        wdown = sst(-0.028, -0.045, z)[:, None] * sst(0.03, 0.015, ax)[:, None]
        wnape = sst(0.02, 0.05, y)[:, None]
        wear = self.is_ear(q).astype(float)[:, None]
        fl = back * (1 - wside) + side * wside
        fl = fl * (1 - wruff) + ruff * wruff
        fl = fl * (1 - wdown) + down * wdown
        fl = fl * (1 - wnape) + nape * wnape
        fl = fl * (1 - wear) + up * wear
        return _nrm(fl)

    def flen_m(self, q):
        f = self.f
        p = f.to_m(q) - f.O
        y, z = p[:, 1], p[:, 2]
        ax = np.abs(p[:, 0])
        L0 = 0.0065 + 0.0035 * sst(0.0, 0.06, y)
        L0 = L0 - 0.0032 * sst(-0.07, -0.11, y)
        ruff = sst(0.026, 0.045, ax) * sst(0.012, -0.010, z) * sst(-0.075, -0.045, y)
        L0 = L0 + 0.016 * ruff + 0.009 * sst(-0.045, -0.075, z)
        return np.where(self.is_ear(q), 0.004, L0) * f.K


class RaccoonHead(_Head):
    """A raccoon's head: a broad round skull, a short pointed muzzle, a black rhinarium, small round
    ears set wide on the crown, full cheek ruffs that make the face wide, small dark eyes."""

    def __init__(self):
        self.s = 1.2   # a person's head size on the shoulders (the skull jaw to crown about 18 cm)
        self.R_eye_m = 0.0088
        self.eye_m = np.array([0.0305, -0.071, 0.006])
        self.tip_m = np.array([0.0, -0.132, -0.017])
        self.ear_c_m = np.array([0.047, 0.004, 0.068])
        self.cut_z = -0.088
        self.ear_R = S.rot_matrix(-0.25, 0.0, 0.0) @ S.rot_matrix(0.0, 0.5, 0.0)
        self.eye_fwd = (0.32, -1.0, 0.05)

    def _ap(self, q):
        e = self.eye_m
        dx, dz = q[:, 0] - e[0], q[:, 2] - e[2]
        return np.sqrt((dx / 1.25) ** 2 + (dz / 0.9) ** 2) - 0.0072

    def _ear(self, q):
        l = S.local(q, self.ear_c_m, self.ear_R)
        d = PK.ell(l, (0, 0, 0.012), (0.022, 0.0075, 0.025))
        return smax(d, -PK.ell(l, (0, -0.007, 0.013), (0.016, 0.006, 0.019)), 0.002)

    def sdf_m(self, q):
        sc = S.Sculpt(q)
        sc.ell((0, 0.018, 0.018), (0.060, 0.072, 0.056), 0.0)                    # cranium
        sc.ell((0, -0.030, 0.012), (0.050, 0.045, 0.044), 0.022)                 # brow and forehead
        sc.ell((0.050, -0.012, -0.022), (0.036, 0.046, 0.040), 0.024, mirror=True)   # cheek ruffs
        sc.ell((0.030, -0.058, -0.006), (0.022, 0.026, 0.020), 0.014, mirror=True)   # under the eyes
        sc.add(lambda p: cap(p * np.array([1.2, 1.0, 1.0]), (0, -0.055, -0.006), (0, -0.124, -0.016), 0.025, 0.0095), (0, -0.09, -0.01), 0.07, 0.014)
        sc.cap((0, -0.060, 0.010), (0, -0.122, -0.010), 0.008, 0.0045, k=0.010)      # nose bridge
        sc.add(lambda p: cap(p * np.array([1.25, 1.0, 1.0]), (0, -0.052, -0.030), (0, -0.108, -0.031), 0.017, 0.007), (0, -0.08, -0.03), 0.06, 0.009)
        sc.ell(self.tip_m, (0.0105, 0.0085, 0.0080), 0.004)                         # rhinarium
        sc.ell((0.0046, self.tip_m[1] - 0.005, self.tip_m[2] - 0.001), (0.002, 0.003, 0.0016), 0.0008, mirror=True, cut=True)
        sc.chain([(0.0, -0.126, -0.027), (0.010, -0.112, -0.030), (0.018, -0.090, -0.030), (0.022, -0.070, -0.026)],
                 [0.0009, 0.001, 0.001, 0.0008], k=0.0012, mirror=True, cut=True)       # mouth line
        self.lid_m(sc, self.eye_m, self.R_eye_m, self._ap)
        sc.add(self._ear, self.ear_c_m + np.array([0, 0, 0.012]), 0.04, 0.008, mirror=True)
        sc.add(lambda p: cap(p, (0, 0.022, -0.02), (0, 0.03, -0.2), 0.052, 0.062), (0, 0.026, -0.11), 0.16, 0.03)   # neck
        return sc.d

    def is_ear(self, q):
        qm = np.column_stack([np.abs(q[:, 0]), q[:, 1], q[:, 2]])
        l = S.local(qm, self.ear_c_m, self.ear_R)
        return (l[:, 2] > -0.002) & (np.linalg.norm(l / np.array([0.03, 0.02, 0.04]), axis=1) < 1.0)

    def is_nose(self, q):
        return np.linalg.norm(q - self.tip_m, axis=1) < 0.0115

    def marks(self, q):
        x, y, z = q[:, 0], q[:, 1], q[:, 2]
        ax = np.abs(x)
        e = self.eye_m
        front = sst(-0.02, -0.045, y)
        # the mask: a black band across the eyes to the cheeks, a dark stripe down the nose bridge
        band = sst(0.0135, 0.008, np.abs(z - e[2] + 0.002 + 0.12 * (ax - e[0]))) * sst(0.008, 0.016, ax) * sst(0.06, 0.048, ax) * front
        stripe = sst(0.006, 0.0025, ax) * sst(0.004, 0.012, z - e[2]) * sst(0.045, 0.03, z) * sst(-0.03, -0.05, y) * 0.7
        black = np.maximum(band, stripe)
        # white: the brows over the mask, the muzzle round the nose and the chin, the ear rims
        brow = sst(0.006, 0.002, np.abs(z - (e[2] + 0.021 + 0.12 * (ax - e[0])))) * sst(0.008, 0.016, ax) * sst(0.06, 0.045, ax) * front
        muzzle = sst(-0.085, -0.1, y) * sst(0.009, 0.014, ax) * (1 - sst(0.006, 0.0, z - (-0.004)))
        chin = sst(-0.03, -0.04, z) * sst(-0.06, -0.08, y)
        qm = np.column_stack([ax, y, z])
        l = S.local(qm, self.ear_c_m, self.ear_R)
        rim = self.is_ear(q) * sst(0.85, 1.0, np.linalg.norm((l - np.array([0, 0, 0.012])) / np.array([0.022, 0.03, 0.025]), axis=1))
        cheek = sst(-0.006, -0.012, z - e[2]) * sst(-0.05, -0.036, z - e[2]) * sst(0.01, 0.018, ax) * sst(0.058, 0.044, ax) * front
        throat = sst(-0.045, -0.065, z) * sst(0.02, -0.01, y) * sst(0.05, 0.03, ax) * 0.55   # a paler grey throat
        white = np.clip(np.maximum.reduce([brow, muzzle * 0.9, chin * 0.8, rim, cheek * 0.85, throat]) * (1 - black), 0, 1)
        dark = 0.35 * sst(0.0, 0.03, y) * sst(0.04, 0.07, z)
        return {"white": white, "black": black, "dark": dark * (1 - white) * (1 - black), "inner": np.zeros(len(q))}

    COLS = {"white": (0.78, 0.77, 0.74), "black": (0.03, 0.028, 0.03), "dark": (0.12, 0.11, 0.11), "inner": (0.3, 0.25, 0.24)}

    def flow_m(self, q):
        x, y, z = q[:, 0], q[:, 1], q[:, 2]
        n = len(q)
        sx = np.sign(x) + (x == 0)
        ax = np.abs(x)
        back = _nrm(np.column_stack([sx * 0.2, np.ones(n), np.full(n, 0.2)]))
        side = _nrm(np.column_stack([sx * 0.6, np.full(n, 0.7), np.full(n, -0.5)]))
        down = _nrm(np.column_stack([sx * 0.2, np.full(n, 0.3), -np.ones(n)]))
        up = _nrm(np.column_stack([sx * 0.2, np.full(n, 0.3), np.ones(n)]))
        ws = sst(0.02, 0.05, ax)[:, None]
        wd = sst(-0.025, -0.045, z)[:, None]
        we = self.is_ear(q).astype(float)[:, None]
        fl = back * (1 - ws) + side * ws
        fl = fl * (1 - wd) + down * wd
        return _nrm(fl * (1 - we) + up * we)

    def flen_m(self, q):
        y, z = q[:, 1], q[:, 2]
        ax = np.abs(q[:, 0])
        L0 = 0.009 + 0.004 * sst(0.0, 0.05, y) - 0.005 * sst(-0.08, -0.11, y)
        L0 = L0 + 0.016 * sst(0.045, 0.07, ax) * sst(0.01, -0.02, z) + 0.01 * sst(-0.04, -0.07, z)
        return np.where(self.is_ear(q), 0.005, L0)


class RabbitHead(_Head):
    """A rabbit's head: a round skull, puffed cheeks, a short blunt muzzle with the split upper lip and a
    small Y nose, big dark eyes set on the sides, long upright ears cupped forward."""

    def __init__(self):
        self.s = 1.3   # a person's head size on the shoulders (the skull jaw to crown about 18 cm)
        self.R_eye_m = 0.0118
        self.eye_m = np.array([0.0395, -0.038, 0.012])
        self.tip_m = np.array([0.0, -0.104, -0.010])
        self.ear_c_m = np.array([0.026, 0.024, 0.074])
        self.cut_z = -0.084
        self.ear_R = S.rot_matrix(-0.32, 0.0, 0.0) @ S.rot_matrix(0.0, 0.22, 0.0)
        self.eye_fwd = (0.8, -0.6, 0.05)

    def _ap(self, q):
        e = self.eye_m
        dy, dz = q[:, 1] - e[1], q[:, 2] - e[2]
        return np.sqrt((dy / 1.1) ** 2 + (dz / 1.0) ** 2) - 0.0095

    def lid_m(self, sc, e, R, ap):   # the eyes look sideways: the opening faces out (+x)
        sc.sph(e, R + 0.0016, 0.004, mirror=True)

        def cutf(q):
            return np.maximum(np.maximum(ap(q), (e[0] + 0.002) - q[:, 0]), np.linalg.norm(q - e, axis=1) - (R + 0.0045))
        sc.cut(cutf, e, R + 0.0045, 0.0007, mirror=True)
        sc.sph(e, R + 0.0003, 0.0003, mirror=True, cut=True)

    def _ear(self, q):
        l = S.local(q, self.ear_c_m, self.ear_R)
        d = cap(l * np.array([1.0, 2.6, 1.0]), (0, 0, 0.0), (0, 0, 0.145), 0.019, 0.012)
        return smax(d, -cap((l - np.array([0, -0.0035, 0])) * np.array([1.0, 2.2, 1.0]), (0, 0, 0.01), (0, 0, 0.15), 0.014, 0.008), 0.0015)

    def sdf_m(self, q):
        sc = S.Sculpt(q)
        sc.ell((0, 0.016, 0.016), (0.052, 0.066, 0.054), 0.0)                    # cranium
        sc.ell((0.036, -0.030, -0.016), (0.030, 0.040, 0.034), 0.022, mirror=True)   # cheeks
        sc.ell((0, -0.068, -0.016), (0.031, 0.036, 0.030), 0.018)                # muzzle
        sc.ell((0.012, -0.090, -0.020), (0.013, 0.014, 0.012), 0.008, mirror=True)   # whisker pads
        sc.ell(self.tip_m, (0.0085, 0.0055, 0.0062), 0.004)                      # nose
        sc.cap((0, -0.098, -0.018), (0, -0.092, -0.032), 0.0012, k=0.0012, cut=True)   # the split lip
        sc.ell((0, -0.074, -0.040), (0.016, 0.022, 0.012), 0.008)                # chin
        sc.chain([(0.0, -0.094, -0.033), (0.010, -0.086, -0.034), (0.018, -0.072, -0.032)], [0.0009, 0.001, 0.0008], k=0.0012,
                 mirror=True, cut=True)
        self.lid_m(sc, self.eye_m, self.R_eye_m, self._ap)
        sc.add(self._ear, self.ear_c_m + np.array([0, 0, 0.07]), 0.1, 0.008, mirror=True)
        sc.add(lambda p: cap(p, (0, 0.022, -0.02), (0, 0.03, -0.2), 0.044, 0.054), (0, 0.026, -0.11), 0.16, 0.03)
        return sc.d

    def is_ear(self, q):
        qm = np.column_stack([np.abs(q[:, 0]), q[:, 1], q[:, 2]])
        l = S.local(qm, self.ear_c_m, self.ear_R)
        return (l[:, 2] > 0.004) & (np.abs(l[:, 0]) < 0.03)

    def is_nose(self, q):
        return np.linalg.norm(q - self.tip_m, axis=1) < 0.0095

    def marks(self, q):
        x, y, z = q[:, 0], q[:, 1], q[:, 2]
        ax = np.abs(x)
        chin = sst(-0.026, -0.04, z) * sst(0.0, -0.03, y)
        pad = sst(-0.082, -0.092, y) * sst(-0.012, -0.022, z)
        ring = np.zeros(len(q))
        for e in self.eyes():
            ring = np.maximum(ring, sst(self.R_eye_m + 0.0065, self.R_eye_m + 0.003, np.linalg.norm(q - e, axis=1)))
        qm = np.column_stack([ax, y, z])
        l = S.local(qm, self.ear_c_m, self.ear_R)
        inner = self.is_ear(q) * (l[:, 1] < -0.0005) * sst(0.016, 0.009, np.abs(l[:, 0]) + 0.004 * (l[:, 2] / 0.15))
        tip = self.is_ear(q) * sst(0.12, 0.14, l[:, 2]) * 0.6
        return {"white": np.clip(np.maximum.reduce([chin, pad * 0.8, ring * 0.7]), 0, 1) * (1 - inner), "black": tip * (1 - inner),
                "dark": np.zeros(len(q)), "inner": inner}

    COLS = {"white": (0.80, 0.77, 0.71), "black": (0.06, 0.05, 0.045), "dark": (0.2, 0.15, 0.12), "inner": (0.72, 0.42, 0.42)}

    def flow_m(self, q):
        x, z = q[:, 0], q[:, 2]
        n = len(q)
        sx = np.sign(x) + (x == 0)
        ax = np.abs(x)
        back = _nrm(np.column_stack([sx * 0.25, np.ones(n), np.full(n, 0.15)]))
        side = _nrm(np.column_stack([sx * 0.5, np.full(n, 0.8), np.full(n, -0.35)]))
        down = _nrm(np.column_stack([sx * 0.2, np.full(n, 0.3), -np.ones(n)]))
        up = _nrm(np.column_stack([sx * 0.05, np.full(n, 0.35), np.ones(n)]))
        ws = sst(0.02, 0.045, ax)[:, None]
        wd = sst(-0.022, -0.04, z)[:, None]
        we = self.is_ear(q).astype(float)[:, None]
        fl = back * (1 - ws) + side * ws
        fl = fl * (1 - wd) + down * wd
        return _nrm(fl * (1 - we) + up * we)

    def flen_m(self, q):
        y, z = q[:, 1], q[:, 2]
        ax = np.abs(q[:, 0])
        L0 = 0.008 + 0.003 * sst(0.0, 0.05, y) - 0.004 * sst(-0.07, -0.095, y)
        L0 = L0 + 0.008 * sst(0.035, 0.055, ax) * sst(0.0, -0.025, z) + 0.008 * sst(-0.035, -0.06, z)
        return np.where(self.is_ear(q), 0.0035, L0)


HEADS = {"fox": FoxHead, "raccoon": RaccoonHead, "rabbit": RabbitHead}
_CACHE = {}


def head_of(kind):
    if kind not in _CACHE:
        _CACHE[kind] = HEADS[kind]()
    return _CACHE[kind]


# ================================================================== frames
class Frame:
    """Model frame -> game frame: the head scaled by s, its jaw on F.chin, the neck over the body's."""

    def __init__(self, F, head):
        self.s = head.s
        z_jaw = head.cut_z + 0.012
        self.o = np.array([0.0, 0.02 * F.H - 0.028 * self.s, F.chin - z_jaw * self.s])

    def __call__(self, p):
        q = np.asarray(p, float) * self.s + self.o
        return Vector(q) if q.ndim == 1 else [Vector(x) for x in q]

    def back(self, p):
        return (np.asarray(p, float) - self.o) / self.s


def _mesh(head, h, target):
    """The sculpture (model frame) meshed at spacing h and collapsed to about `target` triangles."""
    import filmfaces as FF
    lo = np.array([-0.11, -0.2, head.cut_z - 0.005])
    hi = np.array([0.11, 0.12, 0.26])
    verts, quads = S.mesh_sdf(lambda q: np.maximum(head.sdf_m(q), head.cut_z - q[:, 2]), lo, hi, h, smooth=2)
    if target is None:
        return verts, quads
    vs, ts = FF._decimated(verts, quads, target)
    return np.array(vs), ts


# ================================================================== the game head
def animal_head(mb, F, S_, M, kind):
    """The head of an animal-folk kind (film / far build): the meshed sculpture with its materials (fur
    "Skin", the ears "SkinEar" for the Ear bones, the nose pad), eyeballs and the blinking upper lid,
    whiskers and layered fur cards (film); records the coat's direction field and markings for the bake
    (Film.fur_flow, Film.marks) and the high-res source (Film.hires). Returns landmarks like
    charkit.animal_head42."""
    import filmkit as FK
    from filmkit import Film
    lod = Q.lod
    head = head_of(kind)
    tg = Frame(F, head)
    s = head.s
    if lod:
        vs, ts = _mesh(head, 0.0085, 300)
    else:
        vs, ts = _mesh(head, 0.0036, Q.n(2600, 1200))
    cen = np.array([np.mean(vs[list(t)], axis=0) for t in ts])
    ear = head.is_ear(cen)
    nose = head.is_nose(cen)
    mk = head.marks(cen)
    mats = []
    for k in range(len(ts)):
        if nose[k]:
            mats.append(M["nose"])
        elif lod and mk["black"][k] > 0.5:
            mats.append(M["dark"])
        elif lod and (mk["white"][k] > 0.5 or mk["inner"][k] > 0.5):
            mats.append(M["pale"])
        elif ear[k]:
            mats.append(M["ear"])
        else:
            mats.append(M["skin"])
    mb.add(tg(vs), ts, mats)
    # ---- eyes: eyeballs under the sculpted lids (the iris painted by the bake), an upper lid that blinks
    er = head.R_eye_m * s
    out = {}
    for sd, nm in ((1, "l"), (-1, "r")):
        e = head.eyes()[0 if sd > 0 else 1]
        ctr = tg(e)
        fwd = Vector((sd * head.eye_fwd[0], head.eye_fwd[1], head.eye_fwd[2])).normalized()
        start = len(mb.v)
        ell(mb, ctr, (er, er, er), M["white"] if not lod else M["iris"], seg=14 if not lod else 8, rings=10 if not lod else 5)   # film: iris, pupil painted
        for k in range(start, len(mb.v)):
            d = (mb.v[k] - ctr).normalized()
            t = d.dot(fwd)
            if t > 0.7:
                mb.v[k] = mb.v[k] + d * er * 0.09 * smoothstep(0.7, 0.98, t)
        if lod:
            ell(mb, ctr + fwd * er * 0.95, (er * 0.3, er * 0.1, er * 0.5), M["pupil"], seg=6, rings=3)
        Film.eyes.append((ctr.copy(), fwd, er, tuple(M["iris"].node_tree.nodes["Principled BSDF"].inputs["Base Color"].default_value)[:3]))
        out["eye_" + nm] = ctr
        if not lod:
            up = Vector((0, 0, 1))
            side = fwd.cross(up).normalized() * (-sd)
            na, ne = 10, 4
            lv, lf = [], []
            for a_i in range(na + 1):
                al = math.radians(-70 + 140 * a_i / na)
                for e_i in range(ne + 1):
                    el = math.radians(28 + (80 - 28) * e_i / ne - 6 * math.cos(al))
                    r = er * (1.06 + 0.02 * e_i / ne)
                    lv.append(ctr + (fwd * math.cos(el) * math.cos(al) + side * math.cos(el) * math.sin(al) + up * math.sin(el)) * r)
            for a_i in range(na):
                for e_i in range(ne):
                    q0 = a_i * (ne + 1) + e_i
                    q1 = q0 + ne + 1
                    quad = (q0, q1, q1 + 1, q0 + 1)
                    lf.append(quad if sd > 0 else tuple(reversed(quad)))
            mb.add(lv, lf, M.get("lid", M["skin"]))
    Film.eye_slit = head.slit
    # c, R: the cranium as an ellipsoid (the outfits hang goggles, bands and headsets on it): the
    # cross-section where a band would sit (0.6 R.z over c)
    zb = 0.03 + 0.036
    hw = _extent(head, np.array([0.0, 0.01, zb]), (1, 0, 0))
    fr = _extent(head, np.array([0.0, 0.01, zb]), (0, -1, 0))
    bk = _extent(head, np.array([0.0, 0.01, zb]), (0, 1, 0))
    c = tg(np.array([0.0, 0.01 + (bk - fr) * 0.5, 0.03]))
    R = Vector((hw * s, (fr + bk) * 0.5 * s, 0.06 * s))
    out.update({"c": c, "R": R, "nose": tg(head.tip_m)})
    ec = head.ear_c_m
    Film.land.update({"c": c.copy(), "head_R": R.copy(), "nose": out["nose"].copy(), "eye_l": out["eye_l"].copy(), "eye_r": out["eye_r"].copy(),
                      "ear_base_l": tg(np.array([ec[0], ec[1], ec[2] - 0.004])), "ear_base_r": tg(np.array([-ec[0], ec[1], ec[2] - 0.004]))})
    if lod:
        return out
    # ---- the coat for the bake: direction, markings (game frame in, game frame out), the high-res head
    cols = {k: np.array(v, np.float32) for k, v in head.COLS.items()}
    head_c = np.array(tg(np.array([0.0, 0.0, 0.0])))
    reach = 0.3 * s

    def fur_flow(P):
        qm = tg.back(P)
        fl = head.flow_m(qm)
        near = np.linalg.norm(P - head_c, axis=1) < reach
        default = np.tile(np.array([0.0, 0.6, -1.0], np.float32), (len(P), 1))
        return np.where(near[:, None], fl, default)

    def marks(P):
        qm = tg.back(P)
        near = (np.linalg.norm(P - head_c, axis=1) < reach) & (qm[:, 2] > head.cut_z - 0.2)
        m = head.marks(qm)
        w = np.zeros(len(P), np.float32)
        col = np.zeros((len(P), 3), np.float32)
        for key in ("white", "black", "dark", "inner"):
            v = (m[key] * near).astype(np.float32)
            col += cols[key][None, :] * v[:, None]
            w += v
        col = col / np.maximum(w, 1e-6)[:, None]
        return np.clip(w, 0.0, 1.0), col
    Film.fur_flow = fur_flow
    Film.marks = marks
    hv, hq = _mesh(head, 0.0013, None)
    Film.hires = {"Head": (hv * s + tg.o, hq)}
    # ---- whiskers and the fur cards
    whiskers(mb, head, tg, M)
    fur(mb, head, tg, M, vs, ts, cols)
    return out


def whiskers(mb, head, tg, M):
    """Mystacial whiskers from the muzzle's sides, thin tapered tubes, and two over each eye."""
    import random
    rnd = random.Random(7)
    tip = head.tip_m
    mat = M.get("whisker") or M["dark"]
    for sd in (1, -1):
        for i in range(5):
            r0 = np.array([sd * (0.010 + 0.002 * (i % 3)), tip[1] + 0.012 + 0.005 * i, tip[2] - 0.006 - 0.002 * (i // 2)])
            d = _nrm(np.array([sd * 1.0, 0.25 + 0.06 * i, -0.08 + 0.05 * (i % 3)]))
            L = 0.045 + 0.012 * rnd.random()   # (model frame: tg scales it)
            pts = [tg(r0 + d * L * u + np.array([0, 0.004, -0.010]) * u * u) for u in (0.0, 0.5, 1.0)]
            V.tube(mb, pts, [0.0006, 0.0004, 0.0001], mat, n=3, cap0=False, cap1=False)


def fur(mb, head, tg, M, vs, ts, cols):
    """Layered fur cards over the head: roots sampled by area on the sculpture (not on the nose, the
    eyes or inside the ears), each card along the direction field, its length by region; an inner short
    dense layer and an outer long one. A card takes the colour of the marking at its root."""
    import filmkit as FK
    rng = np.random.default_rng(23)
    T = np.array([list(t) for t in ts])
    A = vs[T[:, 0]]
    B = vs[T[:, 1]]
    Cc = vs[T[:, 2]]
    area = 0.5 * np.linalg.norm(np.cross(B - A, Cc - A), axis=1)
    cen = (A + B + Cc) / 3.0
    ok = ~head.is_nose(cen)
    for e in head.eyes():
        ok &= np.linalg.norm(cen - e, axis=1) > head.R_eye_m + 0.004
    mk = head.marks(cen)
    ok &= mk["inner"] < 0.5
    w = area * ok
    w = w / w.sum()
    FK.card_mats(M)
    cm = FK.card_mb("Head")
    s = head.s
    fix = {}

    def mat_of(k):
        for key in ("black", "white", "inner", "dark"):
            if mk[key][k] > 0.55:
                if key not in fix:
                    fix[key] = C.material("FurCardFix" + key.capitalize(), tuple(float(x) ** (1 / 2.2) for x in cols[key]), rough=0.8)
                return fix[key]
        return M["fur_card"]
    # T10c: twice the cards at under half the width (fine strands lying along the coat, not flakes)
    for layer, count, lk, rise, wk in ((0, Q.n(640, 80), 0.8, 0.07, 0.2), (1, Q.n(440, 60), 1.2, 0.13, 0.17)):
        idx = rng.choice(len(T), size=count, p=w)
        for k in idx:
            a, b = rng.random(), rng.random()
            if a + b > 1:
                a, b = 1 - a, 1 - b
            p = A[k] + (B[k] - A[k]) * a + (Cc[k] - A[k]) * b
            n = np.cross(B[k] - A[k], Cc[k] - A[k])
            n = n / max(np.linalg.norm(n), 1e-9)
            fl = head.flow_m(p[None, :])[0]
            fl = fl - n * fl.dot(n)
            if np.linalg.norm(fl) < 1e-5:
                continue
            fl = fl / np.linalg.norm(fl)
            L = float(head.flen_m(p[None, :])[0]) * lk * 1.8 * rng.uniform(0.75, 1.2)
            d = _nrm(fl + n * rise)
            q = [p + n * 0.0008, p + d * L * 0.5 + n * L * 0.06, p + d * L + n * L * 0.03]
            width = L * wk * s
            FK.card(cm, [tg(x) for x in q], [width, width * 0.8, width * 0.25], Vector(tuple(n)), FK.fur_uv(_R(rng)), mat_of(k))


class _R:
    """random.Random's randrange on a numpy generator (filmkit's uv pickers take one)."""

    def __init__(self, rng):
        self.rng = rng

    def randrange(self, n):
        return int(self.rng.integers(n))


def animal_neck(b, F, skin, kind, M=None):
    """A furred neck under the head: the sculpture's own neck below the cut, down into the shoulders and a
    little way up inside the head; fur cards down its front and sides (white on the fox's throat)."""
    import charkit as K
    import filmkit as FK
    head = head_of(kind)
    tg = Frame(F, head)
    s = head.s
    H = F.H
    secs = []
    ax = np.array([0.0, 0.026, 0.0])
    for zp in (head.cut_z - 0.03, head.cut_z - 0.012, head.cut_z, head.cut_z + 0.012):
        o = ax + np.array([0, 0, max(zp, head.cut_z - 0.03)])
        hw = _extent(head, o, (1, 0, 0))
        fr = _extent(head, o, (0, -1, 0))
        bk = _extent(head, o, (0, 1, 0))
        g = tg(o + np.array([0.0, (bk - fr) * 0.5, 0.0]))
        shrink = 0.003 if zp > head.cut_z else -0.001
        secs.append((0.0, g.y, g.z, hw * s - shrink, (fr + bk) * 0.5 * s - shrink))
    low = secs[0]
    base = []
    zs = [F.neck_base - 0.035 * H, F.neck_base - 0.012 * H, F.neck_base + 0.01 * H]
    zs = [z for z in zs if z < low[2] - 0.01]
    for k, z in enumerate(zs):
        f = 1.0 + 0.25 * (1.0 - k / max(1, len(zs) - 1)) + 0.05
        base.append((0.0, low[1], z, low[3] * f, low[4] * f * 0.92))
    K.loft42(b, base + secs, skin, n=22, p=2.05, per=2, cap1=False)
    if not FK.film() or M is None:
        return
    # fur down the throat and the sides of the neck (the markings colour them)
    rng = np.random.default_rng(31)
    cols = {k: np.array(v, np.float32) for k, v in head.COLS.items()}
    FK.card_mats(M)
    cm = FK.card_mb("Body")
    fix = {}
    z0, z1 = (base[0][2] if base else low[2]), secs[-1][2]
    for i in range(Q.n(70, 30)):
        t = rng.uniform(0.15, 0.95)
        z = z0 + (z1 - z0) * t
        a = -math.pi / 2 + rng.uniform(-1.9, 1.9)
        hw = low[3] * (1.15 - 0.2 * t)
        hd = low[4] * (1.15 - 0.2 * t)
        p = Vector((math.cos(a) * hw, low[1] + math.sin(a) * hd, z))
        n = Vector((math.cos(a), math.sin(a), 0.0))
        d = (n * 0.35 + Vector((0, 0.1, -1.0))).normalized()
        L = rng.uniform(0.03, 0.05) * s
        m = head.marks(tg.back(np.array([tuple(p)])))
        mat = M["fur_card"]
        for key in ("white", "black"):
            if m[key][0] > 0.5:
                if key not in fix:
                    fix[key] = C.material("FurCardFix" + key.capitalize(), tuple(float(x) ** (1 / 2.2) for x in cols[key]), rough=0.8)
                mat = fix[key]
        FK.card(cm, [p + n * 0.002, p + d * L * 0.5 + n * 0.006, p + d * L + n * 0.004], [L * 0.7, L * 0.6, L * 0.2], n, FK.fur_uv(_R(rng)), mat)


def _extent(head, o, d):
    d = np.array(d, float)
    r = np.linspace(0.0, 0.1, 401)
    p = np.asarray(o)[None, :] + r[:, None] * d[None, :]
    dd = head.sdf_m(p)
    out = np.nonzero(dd >= 0)[0]   # the first way out from the axis (not the farthest inside point: the jaw is ahead)
    return float(r[max(out[0] - 1, 0)]) if len(out) else float(r[-1])
