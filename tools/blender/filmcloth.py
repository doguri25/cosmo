"""T10c: the shapes of the clothed figure for the film-look city characters (gen_v42_film_characters.py
patches these in over the v4.2 builders of gen_v4_characters.py).

The T5 figure was a superellipse torso loft with a tube for each arm: the torso's top was a level shelf as
wide as the shoulders and each sleeve a tube whose flat top stood up at the shoulder (block shoulder pads),
the jacket a slab, the trousers straight pipes. Here:
  * the torso's sections narrow above the chest (torso_rows); a garment that reaches the neck is the smooth
    union of that core with the trapezius (a capsule sloping from the neck to the acromion) and the deltoid
    (an ellipsoid over the shoulder joint), sampled ring by ring from the section's centre (Shoulders.ring,
    loft); a sleeve starts inside the deltoid (upper_arm), so the outline falls from the neck over the
    shoulder and down the arm; the arm meets the chest in an armpit crease
  * torso_point on such a garment finds the same surface (pockets, straps, collar points sit on it)
  * the jacket has a placket down the front, its hem a turned-up lip; the trousers gather folds at the knee
    and stack them above the shoe (thigh, shin: rings dense where the folds are)
  * layered pieces per kind (filmkit.KIND_LOOK[kind]["layers"]): an open vest, a leather apron, a satchel
  * fold sculpting for the bake (fold_disp: drag folds from the armpit, the inner elbow, gathers at the
    waist, the knee and the ankle) on the high-res copy, so the normal and AO maps carry them
"""
import math

import numpy as np
from mathutils import Vector

import charkit as K
import common as C
import gen_v3_assets as V
from charkit import Q, gauss, smoothstep

TAU = math.tau
_LOFT42 = K.loft42
_TORSO_POINT = K.torso_point


# ================================================================== the torso
def torso_rows(F):
    """(z/H, half width/H, half depth/H, centre y/H): T5's below the chest, narrower above it (the arms
    hang beside the chest, the shoulders are the deltoids', not the torso's)."""
    f, sh, hp = F.fem, F.shoulders, F.hips
    return [
        (0.455, 0.060 * hp, 0.050, 0.006),
        (0.485, 0.093 * hp + 0.008 * f, 0.066, 0.010),
        (0.520, 0.100 * hp + 0.012 * f, 0.071, 0.012),
        (0.560, 0.093 * hp + 0.008 * f, 0.066, 0.006),
        (0.605, 0.081 - 0.008 * f, 0.059, 0.000),
        (0.660, 0.090 * sh - 0.004 * f, 0.064 + 0.004 * f, -0.004),
        (0.715, 0.094 * sh - 0.006 * f, 0.070 + 0.006 * f, -0.008),
        (0.760, 0.091 * sh - 0.008 * f, 0.066, -0.004),
        (0.795, 0.078 * sh - 0.008 * f, 0.055, 0.002),
        (0.822, 0.052 * sh, 0.038, 0.010),
        (0.834, 0.040 * sh, 0.031, 0.012),   # the neckline rises at the sides over the trapezius
    ]


class Secs(list):
    """Torso sections that know their figure and how far they are inflated (a garment over the body)."""

    def __init__(self, rows, F, inflate):
        super().__init__(rows)
        self.F = F
        self.inflate = inflate

    def like(self, rows):
        return Secs(rows, self.F, self.inflate)


def torso(F, inflate=0.0, top=None, bottom=None):
    H, g = F.H, F.girth
    out = []
    for z, w, d, cy in torso_rows(F):
        zz = z * H
        if top is not None and zz > top + 1e-6:
            continue
        if bottom is not None and zz < bottom - 1e-6:
            continue
        out.append((0.0, cy * H, zz, w * H * g + inflate, d * H * g + inflate))
    return Secs(out, F, inflate)


def _smin(a, b, k):
    h = np.clip(0.5 + 0.5 * (b - a) / k, 0.0, 1.0)
    return b + (a - b) * h - k * h * (1.0 - h)


class Shoulders:
    """The trapezius and deltoids of a figure as a signed distance (metres, absolute rest frame)."""

    def __init__(self, F):
        H = F.H
        k = (1.0 - 0.12 * F.fem) * F.girth
        self.H = H
        self.parts = []
        for s in (1, -1):
            sh = F.side(F.sh, s)
            # the deltoid over the joint; the trapezius from the neck's side (its top level with the
            # garment's neckline) sloping down to the acromion, a little higher than the deltoid's top
            self.parts.append(("ell", np.array([sh.x + s * 0.002 * H, sh.y, sh.z - 0.027 * H]), np.array([0.033, 0.036, 0.029]) * H * k))
            self.parts.append(("cap", np.array([s * 0.04 * H, 0.012 * H, 0.812 * H]), np.array([sh.x - s * 0.014 * H, 0.006 * H, sh.z - 0.014 * H]),
                               0.016 * H * k, 0.0155 * H * k))
        self.k = 0.012 * H

    def sdf(self, P):
        out = None
        for part in self.parts:
            if part[0] == "ell":
                c, r = part[1], part[2]
                q = (P - c) / r
                k0 = np.linalg.norm(q, axis=1)
                k1 = np.linalg.norm(q / r, axis=1)
                d = k0 * (k0 - 1.0) / np.maximum(k1, 1e-9)
            else:
                a, b, r0, r1 = part[1], part[2], part[3], part[4]
                ab = b - a
                t = np.clip(((P - a) @ ab) / (ab @ ab), 0.0, 1.0)
                d = np.linalg.norm(P - (a + t[:, None] * ab), axis=1) - (r0 + (r1 - r0) * t)
            out = d if out is None else np.minimum(out, d)
        return out


def _core(P, rows, p=2.15):
    """Signed distance (approximate) of the superellipse loft through rows (cx, cy, z, w, d) at the
    points' heights."""
    zs = np.array([r[2] for r in rows])
    z = P[:, 2]
    cx = np.interp(z, zs, [r[0] for r in rows])
    cy = np.interp(z, zs, [r[1] for r in rows])
    w = np.interp(z, zs, [r[3] for r in rows])
    d = np.interp(z, zs, [r[4] for r in rows])
    q = (np.abs((P[:, 0] - cx) / w) ** p + np.abs((P[:, 1] - cy) / d) ** p) ** (1.0 / p)
    return (q - 1.0) * np.minimum(w, d)


def _sdf(P, rows, shoulders, inflate):
    a = _core(P, rows)
    if shoulders is None:
        return a
    return _smin(a, shoulders.sdf(P) - inflate, shoulders.k)


def _with_shoulders(secs):
    return isinstance(secs, Secs) and secs[-1][2] >= secs.F.H * 0.815


_SH = {}


def shoulders_of(F):
    key = id(F)
    if key not in _SH:
        _SH.clear()
        _SH[key] = Shoulders(F)
    return _SH[key]


def _boundary(rows, sh, inflate, z, cx, cy, angles, rmax):
    """First exits from the section's centre at height z along the angles (radians, 0 = +X)."""
    m = len(angles)
    r = np.linspace(0.0, rmax, 241)
    dirs = np.stack([np.cos(angles), np.sin(angles)], -1)
    P = np.zeros((m * len(r), 3))
    P[:, 0] = cx + (dirs[:, None, 0] * r[None, :]).ravel()
    P[:, 1] = cy + (dirs[:, None, 1] * r[None, :]).ravel()
    P[:, 2] = z
    f = _sdf(P, rows, sh, inflate).reshape(m, len(r))
    out = np.empty(m)
    for i in range(m):
        k = np.nonzero(f[i] >= 0.0)[0]
        if len(k) == 0:
            out[i] = r[-1]
            continue
        k = max(int(k[0]), 1)
        f0, f1 = f[i, k - 1], f[i, k]
        out[i] = r[k - 1] + (r[k] - r[k - 1]) * (-f0) / max(f1 - f0, 1e-12)
    return out


def ring(rows, sh, inflate, z, n):
    """n points round the garment at height z, spaced by arc length from the front's middle, counter-
    clockwise seen from above; with the outward normals (horizontal)."""
    zs = [r[2] for r in rows]
    cx = float(np.interp(z, zs, [r[0] for r in rows]))
    cy = float(np.interp(z, zs, [r[1] for r in rows]))
    m = 160
    ang = -math.pi / 2 + np.arange(m) / m * TAU
    rr = _boundary(rows, sh, inflate, z, cx, cy, ang, 0.3 * (sh.H if sh else 1.74))
    pts = np.stack([cx + np.cos(ang) * rr, cy + np.sin(ang) * rr], -1)
    seg = np.linalg.norm(np.roll(pts, -1, 0) - pts, axis=1)
    s = np.concatenate([[0.0], np.cumsum(seg)])
    L = s[-1]
    loop = np.vstack([pts, pts[:1]])
    u = (np.arange(n) + 0.5) / n * L
    x = np.interp(u, s, loop[:, 0])
    y = np.interp(u, s, loop[:, 1])
    e = 0.0004
    Q3 = np.stack([x, y, np.full(n, z)], -1)
    gx = _sdf(Q3 + [e, 0, 0], rows, sh, inflate) - _sdf(Q3 - [e, 0, 0], rows, sh, inflate)
    gy = _sdf(Q3 + [0, e, 0], rows, sh, inflate) - _sdf(Q3 - [0, e, 0], rows, sh, inflate)
    g = np.stack([gx, gy], -1)
    g /= np.maximum(np.linalg.norm(g, axis=1, keepdims=True), 1e-9)
    return x, y, g, (cx, cy)


def loft(mb, secs, mat, n=24, p=2.1, disp=None, per=2, cap0=True, cap1=True):
    """charkit.loft42, but a garment that reaches the neck takes the shoulders (trapezius, deltoids)."""
    if not _with_shoulders(secs):
        return _LOFT42(mb, secs, mat, n=n, p=p, disp=disp, per=per, cap0=cap0, cap1=cap1)
    F = secs.F
    H = F.H
    n = Q.n(n, 8)
    rows = K._cr(secs, per)
    sh = shoulders_of(F)
    zs = sorted({round(r[2], 6) for r in rows} | {round(z, 6) for z in np.arange(H * 0.73, rows[-1][2] - 1e-4, H * (0.02 if Q.lod else 0.011))})
    rings = []
    for z in zs:
        x, y, g, (cx, cy) = ring(rows, sh, secs.inflate, z, n)
        rg = []
        for j in range(n):
            q = Vector((x[j], y[j], z))
            if disp:
                q = q + Vector((g[j, 0], g[j, 1], 0.0)) * disp(z, math.atan2(y[j] - cy, x[j] - cx))
            rg.append(q)
        rings.append(rg)
    return V.rings_mesh(mb, rings, mat, cap0, cap1)


def torso_point(secs, z, a, k=1.0):
    """charkit.torso_point on the garment's surface with the shoulders (others: the original)."""
    if not _with_shoulders(secs):
        return _TORSO_POINT(secs, z, a, k)
    rows = K._cr(secs, 2)
    z = min(max(z, rows[0][2]), rows[-1][2])
    zs = [r[2] for r in rows]
    cx = float(np.interp(z, zs, [r[0] for r in rows]))
    cy = float(np.interp(z, zs, [r[1] for r in rows]))
    sh = shoulders_of(secs.F)
    r = _boundary(rows, sh, secs.inflate, z, cx, cy, np.array([a]), 0.3 * secs.F.H)[0]
    return Vector((cx + math.cos(a) * r * k, cy + math.sin(a) * r * k, z))


# ================================================================== garments
def garment(b, F, mat, bottom, top=None, inflate=0.009, folds=1.0, waist=0.6, hem_w=1.02, n=24, placket=True):
    """gen_v4_characters.garment on the film torso (the shoulders, a placket down a jacket's front)."""
    import gen_v4_characters as G4
    import filmkit as FK
    H = F.H
    secs = F.torso(inflate=inflate, bottom=H * 0.515, top=top)
    if bottom < H * 0.515 - 1e-6:
        s0 = secs[0]
        secs = secs.like([(s0[0], s0[1], bottom, s0[3] * hem_w * 1.015, s0[4] * hem_w * 1.015)] + list(secs))
    K.loft42(b, secs, mat, n=n, p=2.15, disp=G4.wrinkles(F, folds, waist) if folds else None, per=2)
    look = FK.KIND_LOOK.get(FK.Film.kind, {})
    if placket and top is None and bottom < H * 0.57 and look.get("placket", True) and not Q.lod:
        z0, z1 = bottom + 0.012 * H, F.neck_base - 0.035 * H
        pts = [K.torso_point(secs, z0 + (z1 - z0) * i / 8, -math.pi / 2) + Vector((0, -0.0012, 0)) for i in range(9)]
        V.tube(b, pts, 0.011 * H, mat, n=6, sx=0.1, up=(0, -1, 0), cap0=False, cap1=False)
    return secs


def hem_band(b, secs, z, mat, h=0.016, out=0.003):
    """The hem turned up: a band whose lower edge stands out a little (the cloth's double layer)."""
    if Q.lod:
        return
    z = z + h * 0.5
    w = [s for s in secs if s[2] <= z + 1e-6]
    s = w[-1] if w else secs[0]
    _LOFT42(b, [(s[0], s[1], z - h * 0.5, s[3] + out + 0.0035, s[4] + out + 0.0035), (s[0], s[1], z - h * 0.3, s[3] + out + 0.003, s[4] + out + 0.003),
                (s[0], s[1], z + h * 0.5, s[3] + out, s[4] + out)], mat, n=26, p=2.15, per=1, cap0=False, cap1=False)


def upper_arm(b, F, s, mat, girth=1.0, seam_mat=None, folds=1.0):
    """The sleeve over the upper arm, from inside the deltoid (its top never shows): the biceps, folds
    gathering at the inner elbow; the armhole seam round the deltoid's lower edge."""
    H = F.H
    sh = F.side(F.sh, s)
    el = F.side(F.el, s)
    mid = sh * 0.5 + el * 0.5 + Vector((s * 0.004 * H, -0.002 * H, 0))
    g = girth

    def disp(t, a):
        d = 0.08 * gauss(t - 0.42, 0.16) * max(0.0, -math.sin(a + 0.3))   # biceps in front
        inner = max(0.0, -math.sin(a + s * 0.5))                         # the inner elbow
        d += folds * 0.06 * inner * sum(gauss(t - tk, 0.035) for tk in (0.78, 0.86, 0.94))
        return d + folds * K.fold_ring(t, a, 0.92, amp=0.05, width=0.12)
    pts = [sh + Vector((0, 0, -0.014 * H)), sh + Vector((s * 0.002 * H, 0, -0.04 * H)), mid]
    pts += [mid.lerp(el, t) + Vector((0, 0, 0.012 * H * t)) for t in (0.4, 0.62, 0.78, 0.9)] + [el]
    radii = [0.026, 0.0325, 0.031, 0.0295, 0.028, 0.0265, 0.0258, 0.025]
    K.tube42(b, pts, [r * H * g for r in radii], mat, n=12, per=2, disp=disp)
    if seam_mat is not None and not Q.lod:   # the armhole seam round the deltoid's lower edge
        rr = 0.0335 * H * g + 0.0015
        ring_ = [sh + Vector((math.cos(k / 8 * TAU) * rr, math.sin(k / 8 * TAU) * rr * 1.05, -0.05 * H)) for k in range(9)]
        K.seam(b, ring_, seam_mat, r=0.002 * H)
    return sh, el


def _dense_tube(b, ctrl, radii, mat, zones, n=12, disp=None, step=0.04, fine=0.0075):
    """A tube through a smooth curve with rings every `step` metres, every `fine` metres inside the
    zones (t0, t1 along the length): folds need rings close together. disp(t, a) -> radius factor - 1."""
    path = V.smooth([Vector(p) for p in ctrl], 8)
    L = [0.0]
    for i in range(1, len(path)):
        L.append(L[-1] + (path[i] - path[i - 1]).length)
    total = L[-1]
    us, u = [], 0.0
    while u < total:
        us.append(u)
        t = u / total
        inz = any(z0 <= t <= z1 for z0, z1 in zones)
        u += (fine if (inz and not Q.lod) else step * (1.6 if Q.lod else 1.0))
    us.append(total)
    pts, rs = [], []
    rad = V.interp(list(radii), len(path))
    for u in us:
        k = int(np.searchsorted(L, u))
        k = min(max(k, 1), len(path) - 1)
        f = (u - L[k - 1]) / max(L[k] - L[k - 1], 1e-9)
        pts.append(path[k - 1].lerp(path[k], f))
        rs.append(rad[k - 1] + (rad[k] - rad[k - 1]) * f)
    m = len(pts)
    nn = Q.n(n, 4)
    prof = None
    if disp:
        def prof(j, i):
            return 1.0 + disp(us[i] / total, j / nn * TAU)
    return V.tube(b, pts, rs, mat, n=nn, prof=prof)


def _gathers(t, a, at, amp, k=3, gap=0.045, phase=0.0):
    """Stacked folds near t = at: k rings `gap` apart, each a little twisted round the leg."""
    d = 0.0
    for i in range(k):
        tk = at + (i - (k - 1) * 0.5) * gap
        d += gauss(t - tk, gap * 0.32) * (0.65 + 0.35 * math.sin(a * 2.0 + phase + i * 1.7))
    return amp * d


def thigh(b, F, s, mat, girth=1.0, folds=1.0):
    H = F.H
    h = F.side(F.hip, s)
    k = F.side(F.knee, s)
    mid = h * 0.45 + k * 0.55 + Vector((0, -0.008 * H, 0))
    g = girth

    def disp(t, a):
        quad = 0.05 * gauss(t - 0.4, 0.2) * max(0.0, -math.sin(a))
        drag = 0.025 * gauss(t - 0.08, 0.08) * math.sin(a * 3.0 + s)          # pulled from the crotch
        back = 0.55 + 0.45 * max(0.0, math.sin(a))   # deeper behind the knee
        return quad + folds * (drag + _gathers(t, a, 0.9, 0.07, k=3, gap=0.045, phase=s) * back)
    _dense_tube(b, [h + Vector((-s * 0.004 * H, 0, 0.035 * H)), h, mid, k + Vector((0, 0, 0.004 * H))],
                [0.05 * H * g, 0.054 * H * g, 0.043 * H * g, 0.0345 * H * g], mat, [(0.84, 1.0)], n=12, disp=disp)
    return h, k


def shin(b, F, s, mat, girth=1.0, stop=None, folds=1.0, kneecap=True, n=12, boot_top=None):
    """The trouser leg over the shin: folds behind the knee, cloth stacking above the shoe (or above a
    boot's shaft, boot_top: the trousers are tucked in)."""
    H = F.H
    k = F.side(F.knee, s)
    a = F.side(F.ank, s)
    stop = a.z + 0.06 * H if stop is None else stop
    t_end = (k.z - stop) / max(1e-6, k.z - a.z)
    end = k + (a - k) * t_end
    calf = k + (a - k) * 0.32 + Vector((0, 0.01 * H, 0))
    g = girth
    at = 0.84
    if boot_top is not None:
        at = min(0.84, (k.z - boot_top) / max(1e-6, k.z - end.z) - 0.1)

    def disp(t, ang):
        c = 0.07 * gauss(t - 0.32, 0.15) * max(0.0, math.sin(ang))
        knee = _gathers(t, ang, 0.075, 0.068, k=3, gap=0.05, phase=0.4 * s) * (0.55 + 0.45 * max(0.0, math.sin(ang)))
        ankle = _gathers(t, ang, at, 0.075, k=3, gap=0.06, phase=1.1 * s)
        return c + folds * (knee + ankle)
    _dense_tube(b, [k + Vector((0, 0, 0.02 * H)), k, calf, end], [0.0335 * H * g, 0.033 * H * g, 0.035 * H * g, 0.028 * H * g], mat,
                [(0.0, 0.16), (at - 0.14, min(1.0, at + 0.14))], n=n, disp=disp)
    if kneecap:
        K.ell(b, k + Vector((0, -0.021 * H * g, 0.002 * H)), (0.019 * H, 0.012 * H, 0.021 * H), mat, seg=6, rings=4)
    return k, end


def legs(P, F, cloth, shoe_mats, style="boot", girth=1.0, shoe_scale=1.0, seam_mat=None):
    """gen_v4_characters.legs42 with the film legs: the trousers know a boot's shaft (they bunch above it)."""
    H = F.H
    for s, nm in ((1, "L"), (-1, "R")):
        thigh(P["Thigh_" + nm], F, s, cloth, girth=girth)
        top = F.side(F.ank, s).z + 0.1 * H * shoe_scale if style == "boot" else None
        shin(P["Shin_" + nm], F, s, cloth, girth=girth, boot_top=top)
        K.shoe42(P["Shin_" + nm], F, s, shoe_mats, style=style, scale=shoe_scale)
        if seam_mat is not None:   # the outer trouser seam
            h, k = F.side(F.hip, s), F.side(F.knee, s)
            K.seam(P["Thigh_" + nm], [h + Vector((s * 0.05 * H, 0, 0.02 * H)), h.lerp(k, 0.5) + Vector((s * 0.044 * H, 0, 0)),
                                       k + Vector((s * 0.033 * H, 0, 0.004 * H))], seam_mat, r=0.002 * H)


# ================================================================== layered pieces
def _mat(name, col, rough):
    return C.material(name, col, rough=rough)


VEST = {"colonist": (0.40, 0.33, 0.2), "fox": (0.2, 0.24, 0.17)}   # waxed canvas, dark loden


def vest(b, F, M, inflate=0.0125):
    """An open work vest over the jacket: front panels with a gap, armholes inside the deltoids, the
    back whole, over the shoulders to the collar. Its own colour (it stands out from the jacket)."""
    import filmkit as FK
    H = F.H
    mat = _mat("Vest", VEST.get(FK.Film.kind, (0.36, 0.3, 0.2)), 0.85)
    secs = F.torso(inflate=inflate)
    rows = K._cr(secs, 2)
    sh = shoulders_of(F)
    n = Q.n(24, 12)
    zs = list(np.arange(H * 0.585, H * 0.836, H * (0.025 if Q.lod else 0.014)))
    grid, ok = [], []
    for z in zs:
        x, y, g, (cx, cy) = ring(rows, sh, inflate, z, n)
        open_w = (0.016 + 0.05 * smoothstep(H * 0.66, H * 0.8, z) / 1.0) * H
        hole = 0.084 * H * F.shoulders if z > H * 0.742 else 9.0
        row, rok = [], []
        for j in range(n):
            front = y[j] < cy
            keep = not (front and abs(x[j]) < open_w) and abs(x[j]) < hole
            if z > H * 0.815:
                keep = keep and 0.04 * H < abs(x[j]) < 0.09 * H
            row.append(Vector((x[j], y[j], z)))
            rok.append(keep)
        grid.append(row)
        ok.append(rok)
    verts, faces = [], []
    for i in range(len(zs)):
        verts.extend(grid[i])
    for i in range(len(zs) - 1):
        for j in range(n):
            j1 = (j + 1) % n
            if ok[i][j] and ok[i][j1] and ok[i + 1][j] and ok[i + 1][j1]:
                faces.append((i * n + j, i * n + j1, (i + 1) * n + j1, (i + 1) * n + j))
    b.add(verts, faces, mat)
    return mat


def apron(b, F, M, inflate=0.016):
    """A leather work apron: a bib on the chest, the skirt hanging in front of the thighs to the knee, a
    strap round the neck and ties round the waist."""
    H = F.H
    mat = _mat("Apron", (0.36, 0.22, 0.12), 0.6)
    secs = F.torso(inflate=inflate, top=H * 0.79)
    half = 0.62
    m = Q.n(10, 5)
    rows = []
    for z in np.arange(H * 0.34, H * 0.765, H * (0.03 if Q.lod else 0.015)):
        row = []
        for j in range(m + 1):
            a = -math.pi / 2 + (j / m - 0.5) * 2 * half * (0.72 if z > H * 0.62 else 1.0)
            if z >= H * 0.56:
                p = K.torso_point(secs, z, a)
            else:   # below the waist the apron hangs straight, a little forward of the thighs
                w = K.torso_point(secs, H * 0.56, a)
                t = (H * 0.56 - z) / (H * 0.22)
                p = Vector((w.x * (1.0 + 0.15 * t), w.y - 0.012 * H * t - 0.006 * H * math.sin(t * 2.4), z))
            row.append(p)
        rows.append(row)
    verts, faces = [], []
    for row in rows:
        verts.extend(row)
    for i in range(len(rows) - 1):
        for j in range(m):
            a0, a1 = i * (m + 1) + j, (i + 1) * (m + 1) + j
            faces.append((a0, a0 + 1, a1 + 1, a1))   # facing out (front)
    b.add(verts, faces, mat)
    top = rows[-1]
    strap = _mat("Strap", (0.24, 0.15, 0.09), 0.6)
    nk = F.neck_base + 0.006 * H
    for s, p in ((-1, top[0]), (1, top[-1])):   # the neck strap from the bib's corners
        V.tube(b, [p, Vector((s * 0.05 * H, -0.02 * H, nk)), Vector((s * 0.04 * H, 0.03 * H, nk + 0.004 * H))], 0.006 * H, strap, n=4, sx=0.3,
               up=(0, 0, 1), cap0=False, cap1=False)
    V.tube(b, [Vector((-0.04 * H, 0.03 * H, nk + 0.004 * H)), Vector((0, 0.045 * H, nk + 0.006 * H)), Vector((0.04 * H, 0.03 * H, nk + 0.004 * H))],
           0.006 * H, strap, n=4, sx=0.3, up=(0, 0, 1), cap0=False, cap1=False)
    ties = [K.torso_point(secs, H * 0.575, a) for a in np.linspace(-math.pi / 2 + half, -math.pi / 2 + TAU - half, 12)]
    V.tube(b, ties, 0.005 * H, strap, n=4, sx=0.35, cap0=False, cap1=False)
    bk = K.torso_point(secs, H * 0.575, math.pi / 2)
    for s in (-1, 1):   # the bow at the back and its ends
        K.ell(b, bk + Vector((s * 0.018 * H, 0.004 * H, 0)), (0.016 * H, 0.006 * H, 0.008 * H), strap, seg=6, rings=4)
        V.tube(b, [bk + Vector((s * 0.006 * H, 0.004 * H, -0.004 * H)), bk + Vector((s * 0.02 * H, 0.008 * H, -0.06 * H))], 0.004 * H, strap, n=4,
               sx=0.35, cap0=False, cap1=False)
    return mat


def satchel(b, F, M, inflate=0.014, side=1):
    """A satchel's strap from one shoulder across the chest to the other hip (and down the back), the bag
    at the hip."""
    H = F.H
    strap = _mat("SatchelStrap", (0.3, 0.19, 0.1), 0.55)
    bag = _mat("SatchelBag", (0.42, 0.36, 0.24), 0.85)
    secs = F.torso(inflate=inflate)
    s = side
    hip = Vector((-s * 0.105 * H, -0.01 * H, H * 0.53))
    sh_top = K.torso_point(secs, H * 0.815, -math.pi / 2 + s * 1.15)
    for face in (-1, 1):   # front (-1) and back (+1)
        pts = [sh_top]
        for t in (0.2, 0.4, 0.6, 0.8):
            z = H * 0.815 + (H * 0.56 - H * 0.815) * t
            a = -face * math.pi / 2 + face * (s * (1.15 - 1.15 * t) - s * 0.85 * t) * (-1 if face > 0 else 1)
            pts.append(K.torso_point(secs, z, a))
        pts.append(hip + Vector((0, face * 0.02 * H, 0.02 * H)))
        V.tube(b, V.smooth(pts, 2), 0.011 * H, strap, n=Q.n(6, 4), sx=0.2, cap0=False, cap1=False,
               up=None)
    K.sq(b, hip + Vector((-s * 0.012 * H, 0, -0.03 * H)), (0.035 * H, 0.1 * H, 0.08 * H), bag, e=0.3, seg=10, rings=6)
    K.sq(b, hip + Vector((-s * 0.031 * H, 0, -0.005 * H)), (0.006 * H, 0.1 * H, 0.045 * H), strap, e=0.3, seg=8, rings=4)
    return strap


LAYERS = {"vest": vest, "apron": apron, "satchel": satchel}


def layers(P, F, kind):
    import filmkit as FK
    for name in FK.KIND_LOOK.get(kind, {}).get("layers", ()):
        LAYERS[name](P["Body"], F, None)


# ================================================================== fold sculpting (the bake)
CLOTH = ("Cloth", "Trousers", "Leggings")


def fold_disp(part, p, n, mat, F):
    """Folds of the cloth on the high-res copy (metres along the normal)."""
    if not mat.startswith(CLOTH):
        return 0.0
    H = F.H
    d = 0.0
    if part == "Body":
        for s in (-1, 1):   # drag folds fanning from the armpit over the chest and the back
            ap = Vector((s * 0.085 * H, 0.0, 0.745 * H))
            q = p - ap
            r = q.length
            if r < 0.12 * H:
                ang = math.atan2(q.z, abs(q.y) + 0.3 * abs(q.x))
                d += 0.0011 * math.sin(ang * 7.0 + r * 140.0) * gauss(r / H - 0.05, 0.035)
        w = 0.575 * H   # gathers above and below the belt line
        d += 0.0008 * math.sin(math.atan2(p.y, p.x) * 22.0) * gauss((p.z - w) / H, 0.02)
    elif part.startswith("UpperArm") or part.startswith("Forearm"):
        s = 1 if part.endswith("L") else -1
        el = F.side(F.el, s)
        q = p - el
        d += 0.0012 * math.sin(q.z * 260.0 + q.x * 90.0 * s) * gauss(q.length / H, 0.035) * max(0.0, -n.y + 0.2)
    elif part.startswith("Thigh") or part.startswith("Shin"):
        s = 1 if part.endswith("L") else -1
        k = F.side(F.knee, s)
        q = p - k
        d += 0.001 * math.sin(q.z * 220.0 + q.x * 60.0) * gauss(q.length / H, 0.04) * (0.4 + 0.6 * max(0.0, n.y))   # behind the knee
        a = F.side(F.ank, s)
        d += 0.0012 * math.sin(p.z * 330.0 + math.atan2(p.y - a.y, p.x - a.x) * 2.0) * gauss((p.z - a.z - 0.075 * H) / H, 0.03)
    return d
