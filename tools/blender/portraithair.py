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
def hairline(head, p, front=0.069, temple=0.056, side=0.0, nape=-0.07, sideburn=-0.012, soft=0.009, peak=0.0, recede=0.0,
             seed=0):
    """Scalp density in [0, 1]: above a hairline that runs round the head by azimuth (front, temples,
    sideburns in front of the ear, over the ear, down to the nape). The edge is soft (density ramps
    up over soft metres) and irregular (seeded noise), with an optional widow's peak and receding
    temples."""
    phi = np.abs(np.arctan2(p[:, 0], -(p[:, 1] - 0.012)))     # 0 front, pi/2 sides, pi back
    xs = [0.0, 0.35, 0.55, 0.8, 1.0, 1.12, 1.25, 1.36, 1.45, 1.95, 2.15, 2.5, math.pi]
    zs = [front, front - 0.005 + 0.5 * recede, temple + recede, temple - 0.012 + 0.6 * recede, 0.028 + side, 0.0 + side, sideburn,
          sideburn + 0.004, 0.021, 0.022, -0.035, nape + 0.01, nape]
    h = np.interp(phi, xs, zs) - peak * np.exp(-(phi / 0.12) ** 2)
    nz = S.Noise(seed + 101)
    h = h + 0.0035 * nz(p, 90.0) + 0.0015 * nz(p + 3.1, 300.0)
    return sstep(h - 0.002, h + soft, p[:, 2])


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


def nearest(roots, groots):
    """For each root, the index of the nearest guide root."""
    out = np.empty(len(roots), dtype=np.int64)
    for a in range(0, len(roots), 4000):
        dd = ((roots[a:a + 4000, None, :] - groots[None, :, :]) ** 2).sum(axis=2)
        out[a:a + 4000] = dd.argmin(axis=1)
    return out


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


def curves(name, P, r_root, r_tip, mat, color=None, r_scale=None):
    """A hair-curves object from strands P (N, n, 3); radius tapers root -> tip (times r_scale per
    curve); optional per-curve colour attribute "color" (N, 3)."""
    N, n, _ = P.shape
    if N == 0:
        return None
    c = bpy.data.hair_curves.new(name)
    c.add_curves([n] * N)
    c.attributes["position"].data.foreach_set("vector", P.astype(np.float32).ravel())
    rad = np.repeat((r_root + (r_tip - r_root) * np.linspace(0, 1, n) ** 1.5)[None, :], N, axis=0)
    if r_scale is not None:
        rad = rad * np.asarray(r_scale)[:, None]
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
    """Scalp hair in a style: crop | buzz | swept | bun | pony | long | undercut. A soft, irregular
    hairline (shorter, finer hairs at the edge), frizz toward the tips and a few flyaway strands.
    Returns the curves object(s)."""
    if style == "undercut":   # longer swept hair on top, clipped short at the sides and the back
        def top(v):
            return sstep(0.047, 0.040, np.abs(v[:, 0])) * sstep(0.02, 0.05, v[:, 2])
        if kw.get("fall"):   # T11b: the longer top falls to one side (see "sidefall"), a wider top section
            tw = kw["fall"].get("top_w", 0.047)

            def top(v):  # noqa: F811
                return sstep(tw, tw - 0.007, np.abs(v[:, 0])) * sstep(0.02, 0.05, v[:, 2])
        kt = dict(kw, mask=top)
        ks = dict(kw, mask=lambda v: 1.0 - top(v), length=kw.get("side_len", 0.0035))
        return scalp(head, fn, verts, "sidefall" if kw.get("fall") else "swept", mat, rng, n=int(n * 0.55), n_guides=n_guides, **kt) + \
            scalp(head, fn, verts, "buzz", mat, rng, n=int(n * 0.9), n_guides=n_guides, **ks)
    hl = dict(front=kw.get("front", 0.069), temple=kw.get("temple", 0.056), nape=kw.get("nape", -0.07),
              sideburn=kw.get("sideburn", -0.012), soft=kw.get("soft", 0.009), peak=kw.get("peak", 0.0),
              recede=kw.get("recede", 0.0), seed=kw.get("hl_seed", 0))
    dens = hairline(head, verts, **hl)
    if "mask" in kw:
        dens = dens * kw["mask"](verts)
    roots, nrms = sample_surface(fn, verts, dens, n, rng)
    edge = 1.0 - hairline(head, roots, **hl)          # 1 at the hairline, 0 well inside
    if "mask" in kw:
        edge = np.maximum(edge, 1.0 - kw["mask"](roots))
    gi = rng.choice(n, n_guides, replace=False)
    groots, gn = roots[gi], nrms[gi]
    part = kw.get("part", 0.022)
    objs = []
    rs = (1.0 - 0.45 * edge) * rng.uniform(0.75, 1.2, n)         # finer at the edge, varied
    frz = kw.get("frizz", 1.0)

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
        C = children(fn, G, groots, roots, clump=0.45, frizz=0.00025 * frz, rng=rng, offset=0.0012)
        C = shorten(C, roots, 1.0 - 0.55 * edge)
        objs.append(curves("Hair", C, kw.get("r", 0.00005), 0.00002, mat, r_scale=rs))
    elif style == "sidefall":
        # T11b: long top hair swept from the part across the crown and forward over the forehead to one
        # side (fall["side"]: 1 the character's left), where it falls past the temple toward the
        # cheekbone in soft, separated sections; shorter toward the back, where it lies back.
        fa = kw["fall"]
        fs = fa.get("side", 1.0)
        Lf, Lb = fa.get("length", 0.13), fa.get("back", 0.06)

        def field(p, t):
            m = len(p)
            fwd = sstep(0.04, -0.03, p[:, 1])[:, None]           # 1 at the front of the top, 0 at the back
            front_d = nrm(np.column_stack([np.full(m, fs * (0.95 - 0.65 * t)), np.full(m, -0.55 + 0.40 * t),
                                           np.full(m, 0.30 - 2.6 * t)]))
            back_d = nrm(np.column_stack([np.full(m, fs * 0.35), np.full(m, 1.0), np.full(m, 0.1 - 1.6 * t)]))
            return nrm(front_d * fwd + back_d * (1 - fwd))
        fw = sstep(0.05, -0.04, roots[:, 1])
        lens = (Lb + (Lf - Lb) * fw) * rng.uniform(0.82, 1.12, n)
        gl = lens[gi]
        G = grow(fn, groots, gn, gl, 18, field, lift=0.35, stiff=0.45, gravity=0.9, offset=(0.002, 0.007), noise=0.05, rng=rng)
        C = children(fn, G, groots, roots, clump=0.68, frizz=0.0006 * frz, rng=rng, offset=0.0035)
        C = shorten(C, roots, 1.0 - 0.5 * edge)
        objs.append(curves("Hair", C, kw.get("r", 0.000045), 0.000016, mat, r_scale=rs))
        objs.append(flyaways(fn, C, rng, mat, frac=kw.get("fly", 0.02)))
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
        C = children(fn, G, groots, roots, clump=0.62, frizz=0.0007 * frz, rng=rng, offset=0.004)
        C = shorten(C, roots, 1.0 - 0.6 * edge)
        objs.append(curves("Hair", C, kw.get("r", 0.000045), 0.000016, mat, r_scale=rs))
        objs.append(flyaways(fn, C, rng, mat, frac=kw.get("fly", 0.02)))
    elif style in ("bun", "pony"):
        B = np.array(kw.get("tie", (0.0, 0.082, 0.072) if style == "bun" else (0.0, 0.098, 0.035)))
        drape = kw.get("drape", 0.0)

        def field(p, t):
            to = B - p
            if drape:   # the hair at the sides hangs a little on its way back, softly over the tops of the ears
                sw = sstep(0.030, 0.060, np.abs(p[:, 0])) * sstep(0.08, 0.02, p[:, 1])
                return nrm(nrm(to) + np.column_stack([np.zeros(len(p)), np.zeros(len(p)), -drape * sw * math.sin(math.pi * min(t * 1.4, 1.0))]))
            return nrm(to)
        dist = np.linalg.norm(roots - B, axis=1)
        lens = dist * 1.25 + 0.01
        gl = lens[gi]
        loft = kw.get("loft", (0.0012, 0.004, 0.0015))     # how far the tied-back hair stands off the scalp
        G = grow(fn, groots, gn, gl, 14, field, lift=0.25, stiff=0.45, offset=loft[:2], noise=0.02, rng=rng)
        # stop each guide where it reaches the tie: pull its tail into the tie point
        dB = np.linalg.norm(G - B, axis=2)
        w = sstep(0.025, 0.006, dB)[:, :, None]
        G = G * (1 - w) + B * w
        C = children(fn, G, groots, roots, clump=0.25, frizz=0.00025 * frz, rng=rng, offset=loft[2])
        C = shorten(C, roots, 1.0 - 0.5 * edge)
        objs.append(curves("Hair", C, kw.get("r", 0.000045), 0.00003, mat, r_scale=rs))
        objs.append(flyaways(fn, C, rng, mat, frac=kw.get("fly", 0.015), lift=0.006))
        if kw.get("tendrils"):
            objs.append(tendrils(head, fn, verts, mat, rng, n=kw["tendrils"], length=kw.get("tendril_len", 0.075)))
        lk = kw.get("locks")
        for j, lock in enumerate((lk if isinstance(lk, (list, tuple)) else [lk]) if lk else []):
            objs.append(face_locks(head, fn, verts, mat, rng, name=f"HairLocks{j}", **lock))
        if kw.get("baby"):
            objs.append(baby_hairs(head, fn, verts, mat, rng, **kw["baby"]))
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
        C = children(fn, G, groots, roots, clump=0.65, frizz=0.0006 * frz, rng=rng, offset=0.004)
        objs.append(curves("Hair", C, kw.get("r", 0.000045), 0.000018, mat, r_scale=rs))
        objs.append(flyaways(fn, C, rng, mat, frac=kw.get("fly", 0.02)))
    return objs


def shorten(C, roots, f):
    """Cuts each strand (N, n, 3) to the fraction f (N,) of its length (resampled), keeping the root."""
    N, n, _ = C.shape
    f = np.clip(np.asarray(f, dtype=F), 0.05, 1.0)
    t = np.linspace(0, 1, n)[None, :] * f[:, None] * (n - 1)
    i0 = np.clip(np.floor(t).astype(int), 0, n - 2)
    w = (t - i0)[:, :, None]
    rows = np.arange(N)[:, None]
    out = C[rows, i0] * (1 - w) + C[rows, i0 + 1] * w
    out[:, 0] = roots
    return out


def tendrils(head, fn, verts, mat, rng, n=400, length=0.075):
    """Loose strands slipping out of tied-back hair at the temples and in front of the ears, falling
    along the sides of the face in soft waves."""
    vm = verts.copy()
    ax = np.abs(vm[:, 0])
    w = np.exp(-((ax - 0.058) / 0.008) ** 2) * np.exp(-((vm[:, 2] - 0.030) / 0.018) ** 2) * sstep(-0.02, -0.045, vm[:, 1]) \
        * sstep(-0.075, -0.06, vm[:, 1])
    roots, nr = sample_surface(fn, verts, w + 1e-9, n, rng)
    k = rng.uniform(0, 2 * np.pi, n)

    def field(p, t):
        sx = np.sign(p[:, 0])
        wave = np.sin(t * 9.0 + k[:len(p)]) * 0.35
        return nrm(np.column_stack([sx * (0.15 + wave * 0.5), np.full(len(p), -0.15 + wave), -np.ones(len(p))]))
    L = length * rng.uniform(0.6, 1.15, n)
    P = grow(fn, roots, nr, L, 16, field, lift=0.3, stiff=0.5, gravity=0.6, offset=(0.001, 0.003), noise=0.06, rng=rng)
    return curves("HairTendrils", P, 0.000040, 0.000014, mat)


def face_locks(head, fn, verts, mat, rng, n=3, per=300, length=(0.10, 0.12), front=0.066, phi=(0.6, 1.2), curve=0.35,
               wave=0.30, spread=0.012, depth=0.014, clump=0.25, r=0.000042, sweep=0.0, drop=0.024, var=(0.55, 1.05),
               out_=0.15, stand=0.008, lift=0.12, hug=0.010, root_off=0.0010, name="HairLocks"):
    """Face-framing locks (T11b): n soft sections of hair on each side, left loose from tied-back
    hair at the hairline between azimuth phi[0] (rad from the front: the front of the temple) and
    phi[1] (just in front of the ear). Each section's roots fill a patch spread metres along the
    hairline and depth metres back into the hair; the strands first lie along the scalp (they hug the
    head while they are near it), then fall down the side of the face toward the cheekbone and the
    jaw, turning in toward the cheek near the tip (curve) in a loose wave. Their tips are drawn
    together a little (clump) in small sub-clumps; each strand is var[0] .. var[1] of its section's
    length (tapered ends). sweep > 0 sends the hair sideways first, along the forehead (a curtain);
    drop: how far the hairline falls (metres) from phi[0] to phi[1]; out_: how much they lean out from
    the face; stand: how far (metres) the falling hair keeps off the cheek; lift: how much the roots
    stand up; hug: within this distance of the skin the first part keeps to the surface; root_off: how
    far the hair stands off the skin at the root (volume)."""
    out_P = []
    rad = []
    for side in (1.0, -1.0):
        for i in range(n):
            u = (i + rng.uniform(0.35, 0.65)) / n
            ph = phi[0] + (phi[1] - phi[0]) * u
            phs = ph + rng.uniform(-0.5, 0.5, per) * spread / 0.075
            zs = front - 0.006 - drop * u + rng.uniform(-0.001, 1.0, per) * depth * 0.6
            d = np.column_stack([side * np.sin(phs), -np.cos(phs), np.zeros(per)])
            p0 = np.column_stack([np.zeros(per), np.full(per, 0.012), zs]) + d * 0.12
            for _ in range(30):
                v = fn(p0)
                if np.abs(v).max() < 2e-5:
                    break
                g = nrm(S.gradient(fn, p0, 2e-4))
                p0 = p0 - g * v[:, None]
            roots = p0
            nrs = nrm(S.gradient(fn, roots, 2e-4))
            L = (length[0] + (length[1] - length[0]) * u) * rng.uniform(0.92, 1.08)
            k = rng.uniform(0, 2 * math.pi)
            lean = rng.uniform(0.8, 1.2) * curve

            def field(p, t, side=side, k=k, lean=lean):
                m = len(p)
                wv = math.sin(t * 6.0 + k) * wave
                sw = sweep * max(1.0 - t * 2.5, 0.0) ** 1.5
                f = nrm(np.column_stack([np.full(m, side * (0.10 + out_ + sw - lean * t * t) + wv * 0.30 * side),
                                         np.full(m, -0.25 - 0.20 * t + wv * 0.25), np.full(m, -1.0)]))
                # hug the scalp over the first part (no component out of the surface), then fall free
                hug_ = (sstep(hug, hug * 0.3, fn(p)) * (1.0 - sstep(0.15, 0.35, t)))[:, None]
                g = nrm(S.gradient(fn, p, 2e-4))
                o = np.maximum((f * g).sum(axis=1, keepdims=True), 0.0)
                return nrm(f - hug_ * o * g)
            Ls = L * rng.uniform(var[0], var[1], per)
            P = grow(fn, roots, nrs, Ls, 18, field, lift=lift, stiff=0.55, gravity=0.45, offset=(root_off, stand), noise=0.05, rng=rng)
            # sub-clumps of ~8 strands, the section drawn together a little toward the tip
            tt = np.linspace(0, 1, P.shape[1])[None, :, None]
            grp = rng.integers(0, max(per // 8, 1), per)
            for gid in np.unique(grp):
                sel = grp == gid
                cen = P[sel].mean(axis=0, keepdims=True)
                P[sel] = P[sel] + (cen - P[sel]) * 0.5 * tt ** 1.5
            cen = P.mean(axis=0, keepdims=True)
            P = P + (cen - P) * clump * tt ** 1.5
            P = P + rng.normal(0, 0.0002, P.shape) * tt
            P[:, 0] = roots
            out_P.append(P)
            rad.append(rng.uniform(0.75, 1.15, per))
    P = np.concatenate(out_P, axis=0)
    flat = P.reshape(-1, 3)
    dist = fn(flat) - 0.0012
    bad = np.nonzero(dist < 0)[0]
    if len(bad):
        g = nrm(S.gradient(fn, flat[bad], 2e-4))
        flat[bad] -= g * dist[bad, None]
    P = flat.reshape(P.shape)
    return curves(name, P, r, r * 0.35, mat, r_scale=np.concatenate(rad))


def baby_hairs(head, fn, verts, mat, rng, n=700, length=0.009, front=0.066, temple=0.050, soft=0.006, seed=0):
    """Baby hairs (T11b): short, fine, wispy hairs along the front hairline and the temples, lying
    forward and out from the hairline in soft curls (finer and lighter than the hair behind them)."""
    hl = dict(front=front, temple=temple, soft=soft, seed=seed)
    dens = hairline(head, verts, **hl)
    edge = dens * (1.0 - dens) * 4.0 * (verts[:, 1] < 0.0)          # the thin band where the hairline fades in
    roots, nr = sample_surface(fn, verts, edge + 1e-9, n, rng)
    k = rng.uniform(0, 2 * math.pi, n)

    def field(p, t):
        m = len(p)
        sx = np.sign(p[:, 0])
        ph = np.abs(np.arctan2(p[:, 0], -(p[:, 1] - 0.012)))
        fwd = np.column_stack([sx * np.sin(ph) * 0.8, -np.cos(ph), -0.6 * np.ones(m)])
        curl = np.column_stack([np.cos(t * 6 + k[:m]), np.zeros(m), np.sin(t * 6 + k[:m])]) * 0.5
        return nrm(fwd + curl)
    L = length * rng.uniform(0.4, 1.0, n)
    P = grow(fn, roots, nr, L, 6, field, lift=0.5, stiff=0.4, offset=(0.0002, 0.0010), noise=0.15, rng=rng)
    return curves("HairBaby", P, 0.000022, 0.000008, mat)


def flyaways(fn, C, rng, mat, frac=0.02, lift=0.004):
    """Stray hairs: a fraction of the strands, copied, lengthened a little and bent off the mass with a
    slow random wander that grows toward the tip (the tips stand out against the light)."""
    N, n, _ = C.shape
    k = max(8, int(N * frac))
    idx = rng.choice(N, k, replace=False)
    P = C[idx].copy()
    t = np.linspace(0, 1, n)[None, :, None]
    seg = np.diff(P, axis=1)
    tip_dir = nrm(seg[:, -1])
    g = nrm(S.gradient(fn, P[:, 0], 2e-4))
    wander = np.cumsum(rng.normal(0, 1, (k, n, 3)), axis=1) / n ** 0.5
    P = P + (wander * 0.0035 + g[:, None, :] * lift * rng.uniform(0.3, 1.5, (k, 1, 1))) * t ** 1.6
    P = P + tip_dir[:, None, :] * 0.008 * rng.uniform(0, 1, (k, 1, 1)) * t ** 2
    return curves("Flyaways", P, 0.000032, 0.000010, mat)


def peach_fuzz(head, fn, verts, mat, rng, n=14000):
    """Vellus hair: very fine, short, pale hairs over the cheeks, jaw, upper lip and forehead (seen as a
    soft halo where the skin turns from the light)."""
    vm = verts.copy()
    vm[:, 0] = np.abs(vm[:, 0])
    face = (vm[:, 1] < -0.03) & (vm[:, 2] > -0.12) & (vm[:, 2] < 0.07)
    e = head.eye
    away = np.linalg.norm(vm - e, axis=1) > head.R_eye + 0.008
    lipz = np.abs(vm[:, 2] - head.mouth_z) > 0.010
    w = (face & away & lipz).astype(float)
    roots, nr = sample_surface(fn, verts, w, n, rng)

    def field(p, t):
        return nrm(np.column_stack([np.sign(p[:, 0]) * 0.6, np.full(len(p), 0.2), np.full(len(p), -1.0)]))
    L = 0.0016 * rng.uniform(0.5, 1.2, n)
    P = grow(fn, roots, nr, L, 3, field, lift=0.6, stiff=0.4, offset=(0.00005, 0.0002), noise=0.2, rng=rng)
    return curves("PeachFuzz", P, 0.0000045, 0.0000015, mat)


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


def eyebrows(head, fn, verts, mat, rng, n=900, thick=1.0, length=0.0085, arch=1.0, lift=0.0):
    """Eyebrow hairs on the brow band, lying flat, pointing outward (up at the inner end): a fuller
    head by the nose, the arch two thirds out, a thinning tail."""
    e = head.eye
    vm = np.abs(verts[:, 0])
    # brow band: an arc over each eye
    x = vm - e[0]
    zc = e[2] + 0.0148 + lift + 0.0032 * arch * (1 - ((x - 0.004) / 0.021) ** 2) - 0.0012 * (x > 0.012) * (x - 0.012) / 0.01
    th = 0.0030 * thick * (1.15 - 0.55 * sstep(-0.012, 0.022, x))
    w = np.exp(-((verts[:, 2] - zc) / th) ** 2) * (np.abs(x + 0.002) < 0.024) * (verts[:, 1] < -0.06)
    w = w * sstep(0.024, 0.017, np.abs(x + 0.002)) * (0.6 + 0.4 * sstep(0.02, -0.012, x))
    roots, nr = sample_surface(fn, verts, w, n, rng)

    jit = rng.normal(0.0, 0.22, n)

    def field(p, t):
        s = np.sign(p[:, 0])
        xx = np.abs(p[:, 0]) - e[0]
        inner = sstep(-0.006, -0.017, xx)[:, None]
        tail = sstep(0.008, 0.020, xx)[:, None]
        out = np.column_stack([s, np.zeros(len(p)), np.full(len(p), 0.30)])
        up = np.column_stack([s * 0.45, np.zeros(len(p)), np.ones(len(p))])
        dn = np.column_stack([s, np.zeros(len(p)), np.full(len(p), -0.35)])
        f = out * (1 - inner) + up * inner
        f = f * (1 - tail) + dn * tail
        return nrm(f + np.column_stack([np.zeros(len(p)), np.zeros(len(p)), jit[:len(p)]]) * 0.6)
    L = length * rng.uniform(0.55, 1.0, n) * (0.75 + 0.25 * sstep(0.02, -0.01, np.abs(roots[:, 0]) - e[0]))
    P = grow(fn, roots, nr, L, 5, field, lift=0.06, stiff=0.55, offset=(0.00012, 0.00035), noise=0.05, rng=rng)
    return curves("Brows", P, 0.000042, 0.000012, mat, r_scale=rng.uniform(0.7, 1.2, n))


def eyelashes(head, mat, rng, n_up=70, n_lo=30, length=0.0085, look=None, clump=0.3, r_up=0.000042, curl_up=1.7):
    """Lashes along the upper and lower lid margins in two or three loose rows: they leave the lid
    forward and curl up (the upper) or down (the lower), longest a little outside the middle; their
    tips drawn together in small clumps. The lower lashes are short, sparse and fine."""
    e, R = head.eye, head.R_eye
    out = []
    for side in (1, -1):
        for upper, cnt in ((True, n_up), (False, n_lo)):
            if cnt <= 0:
                continue
            c, r = (head.cu, head.ru) if upper else (head.cl, head.rl)
            f = head.fissure
            x0, x1 = f["inner"][0], f["outer"][0]
            xs = np.sort(rng.uniform(x0 * (0.78 if upper else 0.55), x1 * 0.97, cnt))
            zs = c[1] + (np.sqrt(np.maximum(r * r - (xs - c[0]) ** 2, 0)) * (1 if upper else -1))
            row = rng.integers(0, 3 if upper else 2, cnt)
            px = e[0] + xs
            pz = e[2] + zs + (0.00025 * row if upper else -0.0002 * row)
            dy2 = (R + 0.0019 + 0.0003 * row) ** 2 - xs ** 2 - (zs) ** 2
            py = e[1] - np.sqrt(np.maximum(dy2, 1e-8))
            roots = np.column_stack([px * side, py, pz])
            u = np.clip((xs - x0) / (x1 - x0), 0, 1)
            prof = 0.45 + 0.65 * np.sin(np.clip(u * 0.95 + 0.08, 0, 1) * np.pi) ** 0.8
            tlen = length * (1.0 if upper else 0.45) * prof * rng.uniform(0.75, 1.12, cnt)
            npts = 7
            P = np.zeros((cnt, npts, 3))
            up = 1.0 if upper else -1.0
            d0 = nrm(np.column_stack([side * (0.10 + 0.45 * u ** 2), np.full(cnt, -1.0), np.full(cnt, 0.10 * up)]))
            curl = (curl_up if upper else 1.0) * rng.uniform(0.75, 1.2, cnt)
            for i in range(1, npts):
                t = i / (npts - 1)
                d = nrm(d0 + np.array([0.0, 0.25, up])[None, :] * (curl * t)[:, None])
                P[:, i] = P[:, i - 1] + d * (tlen / (npts - 1))[:, None]
            P += roots[:, None, :]
            if clump > 0 and cnt > 8:
                grp = np.arange(cnt) // 4
                for gidx in np.unique(grp):
                    sel = grp == gidx
                    tipc = P[sel, -1].mean(axis=0)
                    for i in range(npts):
                        t = i / (npts - 1)
                        P[sel, i] += (tipc - P[sel, -1]) * clump * t ** 2
            out.append(curves(f"Lashes{'U' if upper else 'L'}{side}", P, r_up if upper else 0.000026, 0.000008, mat))
    return out


def beard(head, fn, verts, mat, rng, kind="full", n=14000, length=0.014):
    """Facial hair: full (jaw, chin, cheeks, moustache), trimmed, moustache, goatee."""
    reg = head.regions(verts)
    vm = verts.copy()
    vm[:, 0] = np.abs(vm[:, 0])
    w = reg["beard"]
    if kind == "stubble":   # a day or two of growth: dense, very short, the edge fading out
        rs, nr_ = sample_surface(fn, verts, w * (1.0 - reg["lip"]), n, rng)

        def sfield(p, t):
            return nrm(np.column_stack([np.sign(p[:, 0]) * 0.2, np.full(len(p), -0.1), np.full(len(p), -1.0)]))
        L = length * rng.uniform(0.4, 1.2, n)
        P = grow(fn, rs, nr_, L, 3, sfield, lift=0.7, stiff=0.5, offset=(0.00005, 0.0002), noise=0.25, rng=rng)
        return curves("Stubble", P, 0.000035, 0.000015, mat)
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
