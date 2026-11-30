"""Strand hair for the v4.2 portraits (spec v4.2 §2): scalp hair grown along a style's direction field
with collision against the head's signed distance, clumped children around guide strands, and
eyebrows, eyelashes, beards and fur. Output: Blender hair-curves objects. Seeded and deterministic.
"""
import math

import bpy
import numpy as np

import sdfkit as S

F = np.float64


def nrm(v):
    return v / np.maximum(np.linalg.norm(v, axis=-1, keepdims=True), 1e-12)


def sstep(a, b, x):
    t = np.clip((x - a) / (b - a), 0.0, 1.0)
    return t * t * (3 - 2 * t)


def tangent(v, n):
    """v with its component along the unit normals n removed."""
    return v - (v * n).sum(axis=-1, keepdims=True) * n


# ------------------------------------------------------------------ roots
def hairline(head, p, front=0.069, temple=0.056, side=0.0, nape=-0.07, sideburn=-0.012):
    """Scalp density in [0, 1]: above a hairline that runs round the head by azimuth (front, temples,
    sideburns in front of the ear, over the ear, down to the nape)."""
    phi = np.abs(np.arctan2(p[:, 0], -(p[:, 1] - 0.012)))     # 0 front, pi/2 sides, pi back
    xs = [0.0, 0.35, 0.55, 0.8, 1.0, 1.12, 1.25, 1.36, 1.45, 1.95, 2.15, 2.5, math.pi]
    zs = [front, front - 0.005, temple, temple - 0.012, 0.028 + side, 0.0 + side, sideburn, sideburn + 0.004, 0.021, 0.022,
          -0.035, nape + 0.01, nape]
    h = np.interp(phi, xs, zs)
    return sstep(h - 0.002, h + 0.004, p[:, 2])


def sample_surface(fn, verts, weight, n, rng, h=0.0011):
    """n points on the zero set of fn near verts, chosen with probability ~ weight; returns points and
    unit normals."""
    w = np.clip(weight, 0, None)
    w = w / w.sum()
    idx = rng.choice(len(verts), size=n, p=w)
    p = verts[idx] + rng.uniform(-0.6, 0.6, (n, 3)) * h
    p = S.project(fn, p, iters=2, eps=2e-4, max_step=h)
    g = nrm(S.gradient(fn, p, 2e-4))
    return p, g


# ------------------------------------------------------------------ growth
def grow(fn, roots, normals, lengths, npts, field, lift=0.35, stiff=0.55, gravity=0.0, offset=(0.0008, 0.006), noise=0.0,
         rng=None, collide=True):
    """Grows strands from roots. field(p, t) gives the style direction at points p (N,3) at length
    fraction t; the strand bends toward it with stiffness stiff and sags with gravity. Strands are kept
    outside the surface by an offset growing from offset[0] at the root to offset[1] at the tip."""
    N = len(roots)
    P = np.zeros((N, npts, 3))
    P[:, 0] = roots
    seg = (np.asarray(lengths, dtype=F) / (npts - 1))[:, None]
    d = nrm(normals * lift + tangent(field(roots, 0.0), normals))
    for i in range(1, npts):
        t = i / (npts - 1)
        p = P[:, i - 1] + d * seg
        if collide:
            off = offset[0] + (offset[1] - offset[0]) * t
            dist = fn(p) - off
            bad = np.nonzero(dist < 0)[0]
            if len(bad):
                g = nrm(S.gradient(fn, p[bad], 2e-4))
                p[bad] -= g * dist[bad, None]
        nd = nrm(p - P[:, i - 1])
        tgt = nrm(field(p, t) + np.array([0, 0, -gravity * t]))
        d = nrm(nd * stiff + tgt * (1 - stiff) + (rng.normal(0, noise, (N, 3)) if noise else 0.0))
        P[:, i] = p
    return P


def children(fn, guides, groots, roots, npts_out=None, clump=0.6, frizz=0.0004, length_var=0.15, rng=None, offset=0.0008,
             collide=True):
    """Child strands following their nearest guide: the root offset fades by clump along the strand;
    lengths vary; a little frizz; pushed out of the surface."""
    N = len(roots)
    assign = np.empty(N, dtype=np.int64)
    for a in range(0, N, 4000):
        dd = ((roots[a:a + 4000, None, :] - groots[None, :, :]) ** 2).sum(axis=2)
        assign[a:a + 4000] = dd.argmin(axis=1)
    G = guides[assign]                                   # (N, n, 3)
    n = G.shape[1]
    lf = 1.0 - rng.uniform(0, length_var, N)
    # resample each guide at t * lf
    t = np.linspace(0, 1, n)[None, :] * lf[:, None] * (n - 1)
    i0 = np.clip(np.floor(t).astype(int), 0, n - 2)
    f = (t - i0)[:, :, None]
    rows = np.arange(N)[:, None]
    C = G[rows, i0] * (1 - f) + G[rows, i0 + 1] * f
    tt = np.linspace(0, 1, n)[None, :, None]
    off = (roots - groots[assign])[:, None, :]
    C = C + off * (1.0 - clump * tt ** 0.7)
    if frizz:
        C = C + rng.normal(0, frizz, C.shape) * tt
    C[:, 0] = roots
    if collide:
        flat = C.reshape(-1, 3)
        dist = fn(flat) - offset * np.repeat(np.linspace(0.3, 1.0, n)[None, :], N, axis=0).ravel()
        bad = np.nonzero(dist < 0)[0]
        if len(bad):
            g = nrm(S.gradient(fn, flat[bad], 2e-4))
            flat[bad] -= g * dist[bad, None]
        C = flat.reshape(N, n, 3)
        C[:, 0] = roots
    return C


def curves(name, P, r_root, r_tip, mat, color=None):
    """A hair-curves object from strands P (N, n, 3); radius tapers root -> tip; optional per-curve
    colour attribute "color" (N, 3)."""
    N, n, _ = P.shape
    c = bpy.data.hair_curves.new(name)
    c.add_curves([n] * N)
    c.attributes["position"].data.foreach_set("vector", P.astype(np.float32).ravel())
    rad = np.repeat((r_root + (r_tip - r_root) * np.linspace(0, 1, n) ** 1.5)[None, :], N, axis=0)
    a = c.attributes.get("radius") or c.attributes.new("radius", "FLOAT", "POINT")
    a.data.foreach_set("value", rad.astype(np.float32).ravel())
    if color is not None:
        ca = c.attributes.new("color", "FLOAT_COLOR", "CURVE")
        col = np.concatenate([np.asarray(color, dtype=np.float32), np.ones((N, 1), dtype=np.float32)], axis=1)
        ca.data.foreach_set("color", col.ravel())
    c.materials.append(mat)
    ob = bpy.data.objects.new(name, c)
    bpy.context.scene.collection.objects.link(ob)
    return ob


# ------------------------------------------------------------------ styles
def scalp(head, fn, verts, style, mat, rng, n=40000, n_guides=700, **kw):
    """Scalp hair in a style: crop | swept | bun | pony | long | buzz. Returns the curves object(s)."""
    hl = dict(front=kw.get("front", 0.069), temple=kw.get("temple", 0.056), nape=kw.get("nape", -0.07),
              sideburn=kw.get("sideburn", -0.012))
    dens = hairline(head, verts, **hl)
    if "mask" in kw:
        dens = dens * kw["mask"](verts)
    roots, nrms = sample_surface(fn, verts, dens, n, rng)
    gi = rng.choice(n, n_guides, replace=False)
    groots, gn = roots[gi], nrms[gi]
    part = kw.get("part", 0.022)
    objs = []

    if style in ("crop", "buzz"):
        L0 = kw.get("length", 0.016 if style == "crop" else 0.006)

        def field(p, t):
            fwd_top = sstep(-0.03, -0.06, p[:, 1])[:, None] * sstep(0.05, 0.08, p[:, 2])[:, None]
            down_back = nrm(np.column_stack([p[:, 0] * 0.6, np.full(len(p), 0.55), np.full(len(p), -1.0)]))
            up = nrm(np.column_stack([np.zeros(len(p)), np.full(len(p), -0.25), np.ones(len(p))]))
            side = sstep(0.04, 0.065, np.abs(p[:, 0]))[:, None]
            f = down_back * (1 - fwd_top) + up * fwd_top
            return nrm(f * (1 - side) + side * nrm(np.column_stack([np.sign(p[:, 0]) * 0.2, np.full(len(p), 0.4),
                                                                      np.full(len(p), -1.0)])))
        lens = L0 * (0.7 + 0.5 * sstep(-0.02, 0.09, roots[:, 2])) * rng.uniform(0.8, 1.15, n)
        gl = lens[gi]
        G = grow(fn, groots, gn, gl, 7, field, lift=0.45, stiff=0.5, offset=(0.0006, 0.0028), noise=0.05, rng=rng)
        C = children(fn, G, groots, roots, clump=0.45, frizz=0.00025, rng=rng, offset=0.0012)
        objs.append(curves("Hair", C, kw.get("r", 0.00005), 0.00002, mat))
    elif style == "swept":
        Lt = kw.get("length", 0.075)

        def field(p, t):
            s = np.sign(p[:, 0] - part + 1e-9)
            onside = sstep(0.045, 0.07, np.abs(p[:, 0]))[:, None]
            topd = nrm(np.column_stack([s * 0.35 + 0.0, np.full(len(p), 1.0), np.full(len(p), 0.55 - 1.3 * t)]))
            sided = nrm(np.column_stack([np.sign(p[:, 0]) * 0.15, np.full(len(p), 0.55), np.full(len(p), -1.0)]))
            return nrm(topd * (1 - onside) + sided * onside)
        topw = sstep(0.03, 0.09, roots[:, 2]) * sstep(0.07, -0.02, roots[:, 1])
        lens = (0.028 + (Lt - 0.028) * topw) * rng.uniform(0.85, 1.12, n)
        gl = lens[gi]
        G = grow(fn, groots, gn, gl, 14, field, lift=0.55, stiff=0.62, gravity=0.35, offset=(0.002, 0.012), noise=0.04, rng=rng)
        C = children(fn, G, groots, roots, clump=0.7, frizz=0.0005, rng=rng, offset=0.004)
        objs.append(curves("Hair", C, kw.get("r", 0.000045), 0.000018, mat))
    elif style in ("bun", "pony"):
        B = np.array(kw.get("tie", (0.0, 0.082, 0.072) if style == "bun" else (0.0, 0.098, 0.035)))

        def field(p, t):
            to = B - p
            return nrm(to)
        dist = np.linalg.norm(roots - B, axis=1)
        lens = dist * 1.25 + 0.01
        gl = lens[gi]
        G = grow(fn, groots, gn, gl, 14, field, lift=0.25, stiff=0.45, offset=(0.0012, 0.004), noise=0.02, rng=rng)
        # stop each guide where it reaches the tie: pull its tail into the tie point
        dB = np.linalg.norm(G - B, axis=2)
        w = sstep(0.025, 0.006, dB)[:, :, None]
        G = G * (1 - w) + B * w
        C = children(fn, G, groots, roots, clump=0.25, frizz=0.0002, rng=rng, offset=0.0015)
        objs.append(curves("Hair", C, kw.get("r", 0.000045), 0.00003, mat))
        if style == "bun":
            objs.append(bun(B, kw.get("bun_r", 0.026), mat, rng, head_c=np.array([0, 0.012, 0.035])))
        else:
            objs.append(ponytail(fn, B, kw.get("tail_len", 0.24), mat, rng))
    elif style == "long":
        Lt = kw.get("length", 0.22)

        def field(p, t):
            s = np.sign(p[:, 0] - part + 1e-9)
            d0 = nrm(np.column_stack([s * 0.6, np.full(len(p), 0.4), np.full(len(p), 0.3 - 2.0 * t)]))
            return d0
        lens = Lt * rng.uniform(0.85, 1.1, n)
        G = grow(fn, groots, gn, lens[gi], 18, field, lift=0.4, stiff=0.6, gravity=0.8, offset=(0.002, 0.012), noise=0.03, rng=rng)
        C = children(fn, G, groots, roots, clump=0.65, frizz=0.0006, rng=rng, offset=0.004)
        objs.append(curves("Hair", C, kw.get("r", 0.000045), 0.000018, mat))
    return objs


def bun(B, R, mat, rng, head_c, n=5000, npts=18):
    """A coiled bun: strands wound round the bun centre on a slightly flattened sphere."""
    out = nrm(B - head_c)
    u = nrm(np.cross(out, np.array([1.0, 0, 0])))
    v = np.cross(out, u)
    P = np.zeros((n, npts, 3))
    a0 = rng.uniform(0, 2 * np.pi, n)
    lat = rng.uniform(-1.2, 1.2, n)
    span = rng.uniform(2.5, 4.5, n)
    rr = R * rng.uniform(0.75, 1.0, n)
    for i in range(npts):
        t = i / (npts - 1)
        a = a0 + span * t
        la = lat + 0.35 * np.sin(a * 0.7)
        x = np.cos(a) * np.cos(la)
        y = np.sin(a) * np.cos(la)
        z = np.sin(la)
        r = rr * (0.92 + 0.08 * np.sin(a * 3 + lat))
        P[:, i] = B + (u * x[:, None] + v * y[:, None]) * r[:, None] + out * (z[:, None] * r[:, None] * 0.7 + R * 0.95)
    return curves("Bun", P, 0.000045, 0.00003, mat)


def ponytail(fn, T, L, mat, rng, n=9000, npts=20):
    """A ponytail hanging from the tie T: a tapered bundle with waves, falling back and down."""
    P = np.zeros((n, npts, 3))
    ang = rng.uniform(0, 2 * np.pi, n)
    rad = np.sqrt(rng.uniform(0, 1, n)) * 0.011
    ph = rng.uniform(0, 2 * np.pi, n)
    lf = rng.uniform(0.75, 1.0, n)
    for i in range(npts):
        t = i / (npts - 1) * lf
        # the tail's spine: out from the tie, then down along the back of the neck
        spine = T + np.stack([np.zeros(n), 0.035 * np.sin(np.minimum(t * 3.0, 1.57)) + 0.02 * t, -L * t ** 1.1], axis=1)
        spread = 1.0 + 1.4 * np.sin(np.minimum(t, 0.6) * 2.6) * (1 - t * 0.6)
        r = rad * spread
        off = np.stack([np.cos(ang) * r, np.sin(ang) * r * 0.7, np.zeros(n)], axis=1)
        wave = np.stack([0.003 * np.sin(t * 18 + ph), 0.002 * np.cos(t * 15 + ph), np.zeros(n)], axis=1) * t[:, None]
        P[:, i] = spine + off + wave
    # keep it off the neck
    flat = P.reshape(-1, 3)
    dist = fn(flat) - 0.004
    bad = np.nonzero(dist < 0)[0]
    if len(bad):
        g = nrm(S.gradient(fn, flat[bad], 2e-4))
        flat[bad] -= g * dist[bad, None]
    return curves("Ponytail", flat.reshape(n, npts, 3), 0.00005, 0.00002, mat)


def eyebrows(head, fn, verts, mat, rng, n=900, thick=1.0, length=0.0085, arch=1.0):
    """Eyebrow hairs on the brow band, lying flat, pointing outward (up at the inner end)."""
    e = head.eye
    vm = np.abs(verts[:, 0])
    # brow band: an arc over each eye
    x = vm - e[0]
    zc = e[2] + 0.0150 + 0.0030 * arch * (1 - (x / 0.022) ** 2) - 0.001 * (x > 0.01)
    w = np.exp(-((verts[:, 2] - zc) / (0.0028 * thick)) ** 2) * (np.abs(x + 0.002) < 0.022) * (verts[:, 1] < -0.06)
    w = w * sstep(0.023, 0.016, np.abs(x + 0.002))
    roots, nr = sample_surface(fn, verts, w, n, rng)

    def field(p, t):
        s = np.sign(p[:, 0])
        xx = np.abs(p[:, 0]) - e[0]
        inner = sstep(-0.004, -0.016, xx)[:, None]
        out = np.column_stack([s, np.zeros(len(p)), np.full(len(p), 0.15)])
        up = np.column_stack([s * 0.3, np.zeros(len(p)), np.ones(len(p))])
        return nrm(out * (1 - inner) + up * inner)
    L = length * rng.uniform(0.7, 1.15, n)
    P = grow(fn, roots, nr, L, 5, field, lift=0.2, stiff=0.3, offset=(0.0002, 0.0007), noise=0.08, rng=rng)
    return curves("Brows", P, 0.00006, 0.00002, mat)


def eyelashes(head, mat, rng, n_up=70, n_lo=30, length=0.0085, look=None):
    """Lashes along the upper and lower lid margins, curling away from the eye."""
    e, R = head.eye, head.R_eye
    out = []
    for side in (1, -1):
        for upper, cnt in ((True, n_up), (False, n_lo)):
            c, r = (head.cu, head.ru) if upper else (head.cl, head.rl)
            f = head.fissure
            x0, x1 = f["inner"][0], f["outer"][0]
            xs = np.sort(rng.uniform(x0 * 0.85, x1 * 0.97, cnt))
            zs = c[1] + (np.sqrt(np.maximum(r * r - (xs - c[0]) ** 2, 0)) * (1 if upper else -1))
            px = e[0] + xs
            pz = e[2] + zs
            dy2 = (R + 0.0020) ** 2 - xs ** 2 - zs ** 2
            py = e[1] - np.sqrt(np.maximum(dy2, 1e-8))
            roots = np.column_stack([px * side, py, pz])
            tlen = length * (1.0 if upper else 0.55) * (0.55 + 0.6 * np.sin(np.clip((xs - x0) / (x1 - x0), 0, 1) * np.pi * 0.9 + 0.2))
            tlen *= rng.uniform(0.85, 1.1, cnt)
            npts = 6
            P = np.zeros((cnt, npts, 3))
            up = 1.0 if upper else -1.0
            outdir = np.column_stack([side * 0.25 * (xs - x0) / (x1 - x0), np.full(cnt, -1.0), np.full(cnt, 0.35 * up)])
            outdir = nrm(outdir)
            for i in range(npts):
                t = i / (npts - 1)
                curl = np.array([0, 0.25, up * 1.0]) * t * t
                P[:, i] = roots + (outdir * t + curl[None, :] * 0.8) * tlen[:, None]
            out.append(P)
    P = np.concatenate(out, axis=0)
    return curves("Lashes", P, 0.00006, 0.00002, mat)


def beard(head, fn, verts, mat, rng, kind="full", n=14000, length=0.014):
    """Facial hair: full (jaw, chin, cheeks, moustache), trimmed, moustache, goatee."""
    reg = head.regions(verts)
    vm = verts.copy()
    vm[:, 0] = np.abs(vm[:, 0])
    w = reg["beard"]
    if kind == "moustache":
        w = np.exp(-(((vm[:, 0]) / 0.026) ** 2 + ((vm[:, 2] + 0.0605) / 0.0062) ** 2)) * (verts[:, 1] < -0.09)
    w = w * (1.0 - reg["lip"]) * (verts[:, 1] < 0.03)
    roots, nr = sample_surface(fn, verts, w, n, rng)
    mous = np.exp(-(((np.abs(roots[:, 0])) / 0.024) ** 2 + ((roots[:, 2] + 0.06) / 0.008) ** 2))

    def field(p, t):
        down = np.column_stack([np.sign(p[:, 0]) * 0.15, np.full(len(p), -0.15), np.full(len(p), -1.0)])
        m = np.exp(-(((np.abs(p[:, 0])) / 0.024) ** 2 + ((p[:, 2] + 0.06) / 0.008) ** 2))[:, None]
        md = np.column_stack([np.sign(p[:, 0]) * 1.0, np.full(len(p), -0.2), np.full(len(p), -0.8)])
        return nrm(down * (1 - m) + md * m)
    L = length * rng.uniform(0.6, 1.15, n) * (1.0 - 0.35 * mous)
    P = grow(fn, roots, nr, L, 6, field, lift=0.45, stiff=0.45, gravity=0.2, offset=(0.0004, 0.0035), noise=0.12, rng=rng)
    return curves("Beard", P, 0.00006, 0.00002, mat)


def fur(fn, verts, weight, mat, rng, n, length, field, color=None, npts=6, lift=0.5, offset=(0.0004, 0.004), r=0.00006):
    """Body / face fur for animal folk: short strands over the surface, an optional per-curve colour."""
    roots, nr = sample_surface(fn, verts, weight, n, rng)
    L = length(roots) if callable(length) else np.full(n, length)
    L = L * rng.uniform(0.75, 1.15, n)
    P = grow(fn, roots, nr, L, npts, field, lift=lift, stiff=0.5, gravity=0.1, offset=offset, noise=0.1, rng=rng)
    col = color(roots) if callable(color) else None
    return curves("Fur", P, r, r * 0.3, mat, color=col)
