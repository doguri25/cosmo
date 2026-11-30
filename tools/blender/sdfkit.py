"""Signed-distance sculpting for render-only models (v4.2 portraits): numpy SDF primitives, smooth
boolean operators, a surface-nets mesher with a projection step onto the exact surface, and a few
helpers to build Blender meshes from the result.

All functions take points as an (N, 3) float array and return (N,) distances (negative inside).
Units are metres. Deterministic: no random state is used here.
"""
import math

import numpy as np

F = np.float64


# ------------------------------------------------------------------ primitives
def v3(x):
    return np.asarray(x, dtype=F)


def sph(p, c, r):
    return np.linalg.norm(p - v3(c), axis=1) - r


def rot_matrix(rx=0.0, ry=0.0, rz=0.0):
    """Rotation (radians, applied X then Y then Z) as a 3x3 matrix."""
    cx, sx, cy, sy, cz, sz = math.cos(rx), math.sin(rx), math.cos(ry), math.sin(ry), math.cos(rz), math.sin(rz)
    Rx = np.array([[1, 0, 0], [0, cx, -sx], [0, sx, cx]])
    Ry = np.array([[cy, 0, sy], [0, 1, 0], [-sy, 0, cy]])
    Rz = np.array([[cz, -sz, 0], [sz, cz, 0], [0, 0, 1]])
    return Rz @ Ry @ Rx


def local(p, c, R=None):
    """Points in the frame of an object at c with rotation matrix R (object -> world)."""
    q = p - v3(c)
    return q if R is None else q @ R


def ell(p, c, r, R=None):
    """Ellipsoid (the usual bound-corrected approximation), radii r, optional rotation R."""
    q = local(p, c, R)
    r = v3(r)
    k0 = np.linalg.norm(q / r, axis=1)
    k1 = np.linalg.norm(q / (r * r), axis=1)
    return np.where(k1 > 1e-12, k0 * (k0 - 1.0) / np.maximum(k1, 1e-12), -r.min())


def cap(p, a, b, ra, rb=None):
    """Capsule from a to b with the radius going linearly from ra to rb."""
    rb = ra if rb is None else rb
    a, b = v3(a), v3(b)
    pa = p - a
    ba = b - a
    h = np.clip((pa @ ba) / max(ba @ ba, 1e-18), 0.0, 1.0)
    return np.linalg.norm(pa - h[:, None] * ba, axis=1) - (ra + (rb - ra) * h)


def chain(p, pts, radii, k=0.0):
    """A tube through pts with radii per point (smooth-unioned capsules)."""
    d = None
    for i in range(len(pts) - 1):
        di = cap(p, pts[i], pts[i + 1], radii[i], radii[i + 1])
        d = di if d is None else (smin(d, di, k) if k > 0 else np.minimum(d, di))
    return d


def box(p, c, half, R=None, rnd=0.0):
    q = np.abs(local(p, c, R)) - (v3(half) - rnd)
    return np.linalg.norm(np.maximum(q, 0.0), axis=1) + np.minimum(q.max(axis=1), 0.0) - rnd


def torus(p, c, R_major, r_minor, R=None):
    """Torus around the local Z axis."""
    q = local(p, c, R)
    d = np.sqrt(q[:, 0] ** 2 + q[:, 1] ** 2) - R_major
    return np.sqrt(d * d + q[:, 2] ** 2) - r_minor


def plane(p, n, d0):
    """Half-space n.p > d0 is outside."""
    return p @ v3(n) - d0


# ------------------------------------------------------------------ operators
def smin(a, b, k):
    if k <= 0:
        return np.minimum(a, b)
    h = np.maximum(k - np.abs(a - b), 0.0) / k
    return np.minimum(a, b) - h * h * k * 0.25


def smax(a, b, k):
    return -smin(-a, -b, k)


def sub(a, b, k=0.0):
    """a minus b."""
    return smax(a, -b, k)


def shell(d, t):
    return np.abs(d) - t


# ------------------------------------------------------------------ an accumulating sculpt with culling
class Sculpt:
    """Builds d(p) by smooth unions / subtractions of primitives, each evaluated only at the points its
    bounding sphere (centre c, radius r) can affect. mirror=True evaluates a feature on |x| (both sides)."""

    def __init__(self, p):
        self.p = p
        self.pm = p.copy()
        self.pm[:, 0] = np.abs(self.pm[:, 0])
        self.d = None

    def _pts(self, mirror):
        return self.pm if mirror else self.p

    def add(self, fn, c, r, k, mirror=False):
        P = self._pts(mirror)
        if self.d is None:
            self.d = fn(P)
            return
        idx = np.nonzero(np.linalg.norm(P - v3(c), axis=1) - r < self.d + k)[0]
        if len(idx):
            self.d[idx] = smin(self.d[idx], fn(P[idx]), k)

    def cut(self, fn, c, r, k, mirror=False):
        P = self._pts(mirror)
        idx = np.nonzero(np.linalg.norm(P - v3(c), axis=1) - r < -self.d + k)[0]
        if len(idx):
            self.d[idx] = smax(self.d[idx], -fn(P[idx]), k)

    # shorthands
    def ell(self, c, r, k, mirror=False, R=None, cut=False):
        f = (lambda q: ell(q, c, r, R))
        (self.cut if cut else self.add)(f, c, float(np.max(r)), k, mirror)

    def sph(self, c, r, k, mirror=False, cut=False):
        (self.cut if cut else self.add)(lambda q: sph(q, c, r), c, r, k, mirror)

    def cap(self, a, b, ra, rb=None, k=0.0, mirror=False, cut=False):
        rb = ra if rb is None else rb
        a, b = v3(a), v3(b)
        (self.cut if cut else self.add)(lambda q: cap(q, a, b, ra, rb), (a + b) * 0.5,
                                         np.linalg.norm(b - a) * 0.5 + max(ra, rb), k, mirror)

    def chain(self, pts, radii, k=0.0, kc=0.0, mirror=False, cut=False):
        P = v3(pts)
        c = (P.min(axis=0) + P.max(axis=0)) * 0.5
        r = float(np.linalg.norm(P - c, axis=1).max() + max(radii))
        (self.cut if cut else self.add)(lambda q: chain(q, pts, radii, kc), c, r, k, mirror)


# ------------------------------------------------------------------ smooth noise (numpy, seeded)
class Noise:
    """Smooth 3D value noise with a fixed lattice (seeded), plus fBm."""

    def __init__(self, seed=0, n=64):
        rng = np.random.default_rng(seed)
        self.n = n
        self.v = rng.random((n, n, n)) * 2.0 - 1.0

    def __call__(self, p, freq=1.0):
        q = p * freq
        i0 = np.floor(q).astype(np.int64)
        f = q - i0
        f = f * f * (3.0 - 2.0 * f)
        n = self.n
        out = np.zeros(len(p))
        for dx in (0, 1):
            wx = f[:, 0] if dx else 1.0 - f[:, 0]
            for dy in (0, 1):
                wy = f[:, 1] if dy else 1.0 - f[:, 1]
                for dz in (0, 1):
                    wz = f[:, 2] if dz else 1.0 - f[:, 2]
                    out += wx * wy * wz * self.v[(i0[:, 0] + dx) % n, (i0[:, 1] + dy) % n, (i0[:, 2] + dz) % n]
        return out

    def fbm(self, p, freq=1.0, octaves=3, gain=0.5):
        s, a, t = 0.0, 1.0, 0.0
        for o in range(octaves):
            s = s + a * self(p + o * 17.31, freq * (2.0 ** o))
            t += a
            a *= gain
        return s / t


# ------------------------------------------------------------------ meshing
def evaluate(fn, lo, hi, h, chunk=1_500_000):
    """Sample fn on a regular grid from lo to hi with spacing h. Returns (values, origin, shape)."""
    lo, hi = v3(lo), v3(hi)
    shape = tuple(int(math.ceil((hi[i] - lo[i]) / h)) + 1 for i in range(3))
    xs = [lo[i] + h * np.arange(shape[i]) for i in range(3)]
    vals = np.empty(shape, dtype=np.float32)
    # evaluate slab by slab along x to bound memory
    per_x = shape[1] * shape[2]
    step = max(1, chunk // per_x)
    Y, Z = np.meshgrid(xs[1], xs[2], indexing="ij")
    yz = np.stack([Y.ravel(), Z.ravel()], axis=1)
    for i0 in range(0, shape[0], step):
        i1 = min(shape[0], i0 + step)
        xx = np.repeat(xs[0][i0:i1], per_x)
        pts = np.column_stack([xx, np.tile(yz, (i1 - i0, 1))])
        vals[i0:i1] = fn(pts).reshape(i1 - i0, shape[1], shape[2])
    return vals, lo, shape


def evaluate_band(fn, lo, hi, h, coarse=4, band=None):
    """Like evaluate but only refines blocks near the surface: the coarse grid (spacing h*coarse)
    marks the blocks whose |d| is under the band; elsewhere the coarse value (sign) is reused."""
    lo, hi = v3(lo), v3(hi)
    hc = h * coarse
    band = band if band is not None else hc * 2.6
    vc, _, sc = evaluate(fn, lo, hi + hc, hc)
    shape = tuple((sc[i] - 1) * coarse + 1 for i in range(3))
    vals = np.empty(shape, dtype=np.float32)
    # fill from the coarse grid (nearest) first
    idx = [np.minimum(np.arange(shape[i]) // coarse, sc[i] - 1) for i in range(3)]
    vals[:] = vc[np.ix_(idx[0], idx[1], idx[2])]
    near = np.abs(vc) < band
    # a block (coarse cell) is refined when any of its 8 corners is near
    nb = near[:-1, :-1, :-1] | near[1:, :-1, :-1] | near[:-1, 1:, :-1] | near[:-1, :-1, 1:] | \
        near[1:, 1:, :-1] | near[1:, :-1, 1:] | near[:-1, 1:, 1:] | near[1:, 1:, 1:]
    # a block also needs refining when its corners differ in sign
    sg = vc < 0
    mixed = (sg[:-1, :-1, :-1] != sg[1:, :-1, :-1]) | (sg[:-1, :-1, :-1] != sg[:-1, 1:, :-1]) | \
        (sg[:-1, :-1, :-1] != sg[:-1, :-1, 1:]) | (sg[:-1, :-1, :-1] != sg[1:, 1:, 1:])
    blocks = np.argwhere(nb | mixed)
    if len(blocks) == 0:
        return vals, lo, shape
    o = np.arange(coarse + 1)
    OX, OY, OZ = np.meshgrid(o, o, o, indexing="ij")
    offs = np.stack([OX.ravel(), OY.ravel(), OZ.ravel()], axis=1)   # (m,3)
    per = len(offs)
    bstep = max(1, 1_200_000 // per)
    for b0 in range(0, len(blocks), bstep):
        bl = blocks[b0:b0 + bstep]
        gi = (bl[:, None, :] * coarse + offs[None, :, :]).reshape(-1, 3)
        pts = lo + gi * h
        vals[gi[:, 0], gi[:, 1], gi[:, 2]] = fn(pts).astype(np.float32)
    return vals, lo, shape


_EDGES = np.array([[0, 1], [2, 3], [4, 5], [6, 7],      # along x
                   [0, 2], [1, 3], [4, 6], [5, 7],      # along y
                   [0, 4], [1, 5], [2, 6], [3, 7]])     # along z
_CORNERS = np.array([[0, 0, 0], [1, 0, 0], [0, 1, 0], [1, 1, 0], [0, 0, 1], [1, 0, 1], [0, 1, 1], [1, 1, 1]])


def surface_nets(vals, lo, h):
    """Naive surface nets on a sampled grid. Returns (verts (V,3), quads (Q,4)), quads wound so their
    normals point to the positive (outside) side."""
    nx, ny, nz = vals.shape
    neg = vals < 0
    # active cells: corners not all of one sign
    c000 = neg[:-1, :-1, :-1]
    anyd = np.zeros_like(c000)
    for dx, dy, dz in _CORNERS[1:]:
        anyd |= neg[dx:nx - 1 + dx, dy:ny - 1 + dy, dz:nz - 1 + dz] != c000
    cells = np.argwhere(anyd)
    cid = -np.ones((nx - 1, ny - 1, nz - 1), dtype=np.int64)
    cid[cells[:, 0], cells[:, 1], cells[:, 2]] = np.arange(len(cells))
    # vertex = mean of the edge crossings of the cell
    cv = np.stack([vals[cells[:, 0] + dx, cells[:, 1] + dy, cells[:, 2] + dz] for dx, dy, dz in _CORNERS], axis=1).astype(F)
    acc = np.zeros((len(cells), 3))
    cnt = np.zeros(len(cells))
    for a, b in _EDGES:
        va, vb = cv[:, a], cv[:, b]
        m = (va < 0) != (vb < 0)
        t = np.where(m, va / np.where(m, va - vb, 1.0), 0.0)
        pa, pb = _CORNERS[a], _CORNERS[b]
        pos = pa[None, :] + t[:, None] * (pb - pa)[None, :]
        acc += pos * m[:, None]
        cnt += m
    verts = lo + (cells + acc / np.maximum(cnt, 1)[:, None]) * h
    quads = []
    # x edges: between (i,j,k) and (i+1,j,k); cells (i, j-1..j, k-1..k)
    for axis in range(3):
        sl0 = [slice(0, n) for n in vals.shape]
        sl1 = [slice(0, n) for n in vals.shape]
        sl0[axis] = slice(0, vals.shape[axis] - 1)
        sl1[axis] = slice(1, vals.shape[axis])
        e = neg[tuple(sl0)] != neg[tuple(sl1)]
        idx = np.argwhere(e)
        # the two other axes must be interior (>=1)
        u, w = [a for a in range(3) if a != axis]
        ok = (idx[:, u] >= 1) & (idx[:, w] >= 1) & (idx[:, u] < vals.shape[u] - 1) & (idx[:, w] < vals.shape[w] - 1)
        idx = idx[ok]
        inside_first = neg[idx[:, 0], idx[:, 1], idx[:, 2]]

        def cell(du, dw):
            c = idx.copy()
            c[:, u] -= du
            c[:, w] -= dw
            return cid[c[:, 0], c[:, 1], c[:, 2]]
        a_, b_, c_, d_ = cell(1, 1), cell(0, 1), cell(0, 0), cell(1, 0)
        q = np.stack([a_, b_, c_, d_], axis=1)
        # orientation: the loop (u-1,w-1)->(u,w-1)->(u,w)->(u-1,w) has a normal along +(u x w): +x for
        # axis x, -y for axis y, +z for axis z. Inside at the low end means the outside is +axis.
        keep = inside_first if axis != 1 else ~inside_first
        q = np.where(keep[:, None], q, q[:, ::-1])
        quads.append(q)
    quads = np.concatenate(quads, axis=0)
    quads = quads[(quads >= 0).all(axis=1)]
    return verts, quads


def gradient(fn, p, eps=2e-4):
    g = np.zeros_like(p)
    for i in range(3):
        d = np.zeros(3)
        d[i] = eps
        g[:, i] = (fn(p + d) - fn(p - d)) / (2 * eps)
    return g


def project(fn, p, iters=3, eps=2e-4, max_step=1e-3):
    """Moves points onto the zero set of fn along the gradient."""
    for _ in range(iters):
        d = fn(p)
        g = gradient(fn, p, eps)
        gg = np.maximum((g * g).sum(axis=1), 1e-12)
        step = (d / gg)[:, None] * g
        n = np.linalg.norm(step, axis=1)
        lim = max_step / np.maximum(n, 1e-12)
        p = p - step * np.minimum(1.0, lim)[:, None]
    return p


def relax(verts, quads, iters=2, lam=0.5):
    """Umbrella smoothing over the quad graph (keeps the overall shape; call project after)."""
    n = len(verts)
    e = np.concatenate([quads[:, [0, 1]], quads[:, [1, 2]], quads[:, [2, 3]], quads[:, [3, 0]]], axis=0)
    e = np.concatenate([e, e[:, ::-1]], axis=0)
    deg = np.bincount(e[:, 0], minlength=n).astype(F)
    for _ in range(iters):
        s = np.zeros_like(verts)
        np.add.at(s, e[:, 0], verts[e[:, 1]])
        avg = s / np.maximum(deg, 1)[:, None]
        verts = verts + lam * (avg - verts) * (deg > 0)[:, None]
    return verts


def mesh_sdf(fn, lo, hi, h, smooth=2, coarse=4):
    """Meshes the zero set of fn inside the box lo..hi at spacing h. Returns (verts, quads)."""
    vals, o, _ = evaluate_band(fn, lo, hi, h, coarse=coarse)
    verts, quads = surface_nets(vals, o, h)
    if smooth:
        verts = relax(verts, quads, smooth)
    verts = project(fn, verts, iters=2, eps=h * 0.25, max_step=h * 0.6)
    return verts, quads


def vertex_normals(verts, quads):
    n = np.zeros_like(verts)
    a, b, c, d = (verts[quads[:, i]] for i in range(4))
    fn = np.cross(c - a, d - b)
    for i in range(4):
        np.add.at(n, quads[:, i], fn)
    return n / np.maximum(np.linalg.norm(n, axis=1), 1e-12)[:, None]
